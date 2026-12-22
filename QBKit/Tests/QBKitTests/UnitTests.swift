import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import QBKit

func json(_ text: String) throws -> JSONObject { try JSONDecoder().decode(JSONObject.self, from: Data(text.utf8)) }

/// A scripted server: the handler sees each request and picks the reply.
final class FakeServer: HTTPTransport, @unchecked Sendable {
    typealias Reply = (status: Int, body: String)
    var loginCookie: String?
    private let lock = NSLock()
    private var log: [URLRequest] = []
    private let handler: @Sendable (URLRequest, _ timesSeen: Int) -> Reply

    init(_ handler: @escaping @Sendable (URLRequest, Int) -> Reply) { self.handler = handler }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let seen = lock.withLock {
            log.append(request)
            return log.count { $0.url?.path == request.url?.path }
        }
        let reply = handler(request, seen)
        var headers = ["Content-Type": "text/plain"]
        if request.url!.path.hasSuffix("login") { headers["Set-Cookie"] = loginCookie }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: headers)!
        return (Data(reply.body.utf8), response)
    }

    var requests: [URLRequest] { lock.withLock { log } }
    var paths: [String] { requests.map { $0.url!.path.replacingOccurrences(of: "/api/v2/", with: "") } }
    func body(_ path: String) -> String? {
        requests.last { $0.url!.path.hasSuffix(path) }?.httpBody.map { String(decoding: $0, as: UTF8.self) }
    }
}

func client(_ server: FakeServer, auth: AuthMethod = .password) -> QBClient {
    var config = ServerConfig(url: URL(string: "http://nas:8080")!)
    config.username = "admin"
    config.auth = auth
    return QBClient(config: config, secret: "s3cret", transport: server)
}

@Suite struct MainDataTests {
    @Test func mergesDeltas() throws {
        var data = MainData()
        data.apply(try json("""
        {"rid":1,"full_update":true,"torrents":{"aa":{"name":"One","state":"pausedDL","progress":0.5,"tags":"x, y","ratio":1,"completion_on":4294967295},
        "bb":{"name":"Two"}},"categories":{"tv":{"name":"tv","savePath":"/tv"}},"tags":["x","y"],
        "server_state":{"dl_info_speed":5,"global_ratio":"1.50","queueing":true}}
        """))
        #expect(data.torrents["aa"]?.state == .stoppedDL)
        #expect(data.torrents["aa"]?.tags == ["x", "y"])
        #expect(data.torrents["aa"]?.ratio == 1)
        #expect(data.torrents["aa"]?.completedOn == nil)

        data.apply(try json("""
        {"rid":2,"torrents":{"aa":{"progress":1}},"torrents_removed":["bb"],"categories_removed":["tv"],"tags_removed":["y"],
        "server_state":{"up_info_speed":7}}
        """))
        #expect(data.rid == 2)
        #expect(data.torrents.keys.sorted() == ["aa"])
        #expect(data.torrents["aa"]?.name == "One")
        #expect(data.torrents["aa"]?.progress == 1)
        #expect(data.categories.isEmpty)
        #expect(data.tags == ["x"])
        #expect(data.server.downloadSpeed == 5 && data.server.uploadSpeed == 7)

        data.apply(try json(#"{"rid":1,"full_update":true,"torrents":{"cc":{"name":"Three"}}}"#))
        #expect(data.torrents.keys.sorted() == ["cc"])
        #expect(data.server.downloadSpeed == 0)
    }

    @Test func toleratesUnexpectedTypes() throws {
        let t = Torrent(hash: "a", json: try json(#"{"name":null,"progress":"0.25","size":12.0,"state":"brandNew","extra":[{}]}"#))
        #expect(t.progress == 0.25 && t.size == 12 && t.state == .unknown && t.name == "")
    }
}

@Suite struct ClientTests {
    @Test func logsInOnceForConcurrentRequests() async throws {
        let server = FakeServer { r, _ in
            r.url!.path.hasSuffix("login") ? (200, "Ok.") : (200, "{}")
        }
        let c = client(server)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { _ = try await c.mainData(since: 0) } }
            try await group.waitForAll()
        }
        #expect(server.paths.count { $0 == "auth/login" } == 1)
        #expect(server.body("login") == "password=s3cret&username=admin")
    }

    @Test(arguments: ["SID=abc/+1; HttpOnly; path=/; SameSite=Strict", "QBT_SID_8080=abc/+1; expires=Fri, 01-Jan-2099 00:00:00 GMT; path=/"])
    func returnsSessionCookie(cookie: String) async throws {
        let server = FakeServer { _, _ in (200, "") }
        server.loginCookie = cookie
        try await client(server).createTag("x")
        #expect(server.requests.last?.value(forHTTPHeaderField: "Cookie") == String(cookie.prefix { $0 != ";" }))
    }

    @Test func renewsExpiredSession() async throws {
        let server = FakeServer { r, seen in
            if r.url!.path.hasSuffix("login") { return (204, "") }
            return seen == 1 ? (403, "Forbidden") : (200, "{}")
        }
        _ = try await client(server).mainData(since: 0)
        #expect(server.paths == ["auth/login", "sync/maindata", "auth/login", "sync/maindata"])
    }

    @Test(arguments: [(200, "Fails.", QBError.wrongCredentials), (401, "", .wrongCredentials), (403, "", .banned),
                      (200, "<html>", .notQBittorrent), (404, "", .notQBittorrent)])
    func reportsLoginFailures(status: Int, body: String, expected: QBError) async throws {
        let server = FakeServer { _, _ in (status, body) }
        await #expect(throws: expected) { try await client(server).connect() }
        #expect(server.paths == ["auth/login"])
    }

    @Test func apiKeyUsesBearerAndNeverLogsIn() async throws {
        let ok = FakeServer { _, _ in (200, "{}") }
        _ = try await client(ok, auth: .apiKey).mainData(since: 0)
        #expect(ok.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer s3cret")
        for status in [401, 403] {
            let bad = FakeServer { _, _ in (status, "") }
            await #expect(throws: QBError.unauthorized) { try await client(bad, auth: .apiKey).connect() }
            #expect(!bad.paths.contains("auth/login"))
        }
    }

    @Test(arguments: [("2.8.3", "torrents/pause", "paused", "skip_checking"),
                      ("2.11.4", "torrents/stop", "stopped", "skip_checking"),
                      ("2.17.0", "torrents/stop", "stopped", "seedMode")])
    func adaptsToServerVersion(version: String, stopPath: String, stoppedField: String, skipField: String) async throws {
        let server = FakeServer { r, _ in r.url!.path.hasSuffix("webapiVersion") ? (200, version) : (200, "") }
        let c = client(server, auth: .none)
        try await c.stop(["aa"])
        #expect(server.paths.last == stopPath)
        var options = AddTorrentOptions()
        options.startImmediately = false
        options.skipHashCheck = true
        try await c.add(links: ["magnet:?xt=1&dn=a"], options: options)
        let body = try #require(server.body("torrents/add"))
        #expect(body.contains("name=\"\(stoppedField)\"\r\n\r\ntrue"))
        #expect(body.contains("name=\"\(skipField)\""))
        #expect(body.contains("\r\n\r\nmagnet:?xt=1&dn=a\r\n"))
    }

    @Test(arguments: [(200, "Fails."), (409, "")])
    func reportsAddFailure(status: Int, body: String) async throws {
        let server = FakeServer { r, _ in r.url!.path.hasSuffix("add") ? (status, body) : (200, "2.11.0") }
        await #expect(throws: QBError.addFailed) {
            try await client(server, auth: .none).add(links: ["x"], options: AddTorrentOptions())
        }
    }

    @Test func emptySelectionsSendNothing() async throws {
        let server = FakeServer { _, _ in (200, "2.11.0") }
        let c = client(server, auth: .none)
        try await c.delete([], deleteFiles: true)
        try await c.removeTags(["aa"], [])
        #expect(server.requests.isEmpty)
    }

    @Test func escapesFormValuesAndFilenames() {
        #expect(QBClient.formEncode(["a": "p&s+w%d é"]) == "a=p%26s%2Bw%25d%20%C3%A9")
        let form = MultipartForm(fields: [:], file: ("a\"\r\nX: y.torrent", Data()))
        #expect(String(decoding: form.body, as: UTF8.self).contains("filename=\"a__X: y.torrent\""))
    }

    @Test func rejectsUnsafeSearchLinks() throws {
        #expect(SearchResult(id: 0, try json(#"{"descrLink":"tel:123"}"#)).descriptionURL == nil)
        #expect(SearchResult(id: 0, try json(#"{"descrLink":"https://x.org/1"}"#)).descriptionURL != nil)
    }
}

@Suite struct ConfigTests {
    @Test(arguments: [
        ("192.168.1.5:8080", "http://192.168.1.5:8080"), (" https://nas.example.com/qbt/ ", "https://nas.example.com/qbt"),
        ("nas.local", "http://nas.local"), ("HTTP://nas/?a#b", "http://nas"), ("http://u:p@nas:1", "http://nas:1"),
        ("[fd00::1]:8080", "http://[fd00::1]:8080"),
    ])
    func parsesAddresses(input: String, expected: String) {
        #expect(ServerConfig.parseURL(input)?.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "ftp://nas", "http://", "file:///etc"])
    func refusesBadAddresses(input: String) { #expect(ServerConfig.parseURL(input) == nil) }

    @Test func warnsOnlyForUnencryptedPublicAddresses() {
        func insecure(_ s: String) -> Bool { ServerConfig(url: ServerConfig.parseURL(s)!).isInsecureOverInternet }
        for s in ["nas", "nas.local", "10.0.0.2", "172.20.1.1", "100.100.1.1", "[fd00::1]", "https://a.com"] { #expect(!insecure(s), "\(s)") }
        for s in ["a.com", "8.8.8.8", "172.32.0.1", "10.evil.com", "192.168.1.evil.com"] { #expect(insecure(s), "\(s)") }
    }

    @Test @MainActor func listPersistsWithoutSecrets() throws {
        final class Secrets: SecretStore, @unchecked Sendable {
            var values: [UUID: String] = [:]
            func secret(for id: UUID) -> String? { values[id] }
            func setSecret(_ secret: String?, for id: UUID) { values[id] = secret }
        }
        let suite = "QBKitTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let secrets = Secrets()
        let list = ServerList(defaults: defaults, secrets: secrets)
        let a = ServerConfig(url: URL(string: "http://a")!), b = ServerConfig(url: URL(string: "http://b")!)
        try list.save(a, secret: "hunter2")
        try list.save(b, secret: "other")
        #expect(list.selectedID == a.id)
        #expect(!String(decoding: defaults.data(forKey: "servers")!, as: UTF8.self).contains("hunter2"))
        list.select(b.id)
        let reloaded = ServerList(defaults: defaults, secrets: secrets)
        #expect(reloaded.servers == [a, b] && reloaded.selectedID == b.id && reloaded.secret(for: b) == "other")
        reloaded.remove(b.id)
        #expect(reloaded.selectedID == a.id && secrets.values[b.id] == nil)
    }
}

@Suite struct QueryAndFormatTests {
    @Test func filtersAndSorts() throws {
        let all = [
            Torrent(hash: "1", json: try json(#"{"name":"Café 10","state":"stalledUP","progress":1,"category":"tv","priority":0,"tags":"hd"}"#)),
            Torrent(hash: "2", json: try json(#"{"name":"cafe 9","state":"downloading","progress":0.2,"dlspeed":5,"priority":2}"#)),
            Torrent(hash: "3", json: try json(#"{"name":"Other","state":"missingFiles","progress":0.9,"priority":1}"#)),
        ]
        func run(_ edit: (inout TorrentQuery) -> Void) -> [String] {
            var q = TorrentQuery()
            q.ascending = true
            edit(&q)
            return q.run(on: all).map(\.hash)
        }
        #expect(run { $0.sort = .name; $0.text = "CAFE" } == ["2", "1"])
        #expect(run { $0.sort = .queue } == ["3", "2", "1"])
        #expect(run { $0.sort = .progress; $0.ascending = false } == ["1", "3", "2"])
        #expect(run { $0.status = .errored } == ["3"])
        #expect(run { $0.status = .active } == ["2"])
        #expect(run { $0.category = "" } == ["2", "3"])
        #expect(run { $0.tag = "hd" } == ["1"])
        // Equal keys keep a stable order.
        #expect(run { $0.sort = .size } == ["1", "2", "3"])
    }

    @Test func formats() {
        #expect(Format.bytes(0) == "0 B" && Format.bytes(1023) == "1023 B" && Format.bytes(-1) == "Unknown")
        #expect(Format.bytes(1_048_575) == "1.0 MiB")
        #expect(Format.bytes(5_368_709_120) == "5.00 GiB")
        #expect(Format.duration(8_640_000) == "∞" && Format.duration(3661) == "1h 1m" && Format.duration(59) == "59s")
        #expect(Format.percent(0.9999) == "99.9%" && Format.percent(1) == "100%" && Format.percent(0.29) == "29.0%")
        #expect(Format.ratio(-1) == "∞")
    }
}

@Suite @MainActor struct StoreTests {
    @Test func stopsPollingOnBadCredentials() async throws {
        let server = FakeServer { _, _ in (401, "") }
        let config = ServerConfig(url: URL(string: "http://nas")!)
        let store = TorrentStore(config: config, client: client(server))
        store.refreshInterval = .milliseconds(5)
        store.start()
        try await Task.sleep(for: .milliseconds(200))
        guard case .failed = store.phase else { Issue.record("phase is \(store.phase)"); return }
        store.start()  // Returning to the app must not try the bad password again.
        try await Task.sleep(for: .milliseconds(50))
        #expect(!store.isRunning && server.paths.count == 1)
    }

    @Test func pollsAndRunsActions() async throws {
        let server = FakeServer { r, seen in
            switch r.url!.lastPathComponent {
            case "webapiVersion": (200, "2.11.4")
            case "version": (200, "v5.1.0")
            case "maindata": (200, #"{"rid":\#(seen),"torrents":{"aa":{"name":"One","progress":0.\#(seen % 10)}}}"#)
            case "recheck": (409, "Busy")
            default: (200, "")
            }
        }
        let store = TorrentStore(config: ServerConfig(url: URL(string: "http://nas")!), client: client(server, auth: .none))
        store.refreshInterval = .milliseconds(10)
        store.start()
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.phase == .online && store.serverVersion == "v5.1.0" && store.data.rid > 2)
        store.stop()
        // Each delta request must quote the previous response's ID.
        let rids = server.requests.compactMap { $0.url!.query }.map { Int($0.dropFirst(4))! }
        #expect(rids == Array(0..<rids.count))
        #expect(await store.run { try await $0.start(["aa"]) })
        #expect(store.actionError == nil)
        #expect(await store.run { try await $0.recheck(["aa"]) } == false)
        #expect(store.actionError == "Busy")
    }
}
