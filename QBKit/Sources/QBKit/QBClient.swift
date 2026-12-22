import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Talks to the qBittorrent Web API (v2). Supports qBittorrent 4.1 and later.
public actor QBClient {
    private let config: ServerConfig
    private let secret: String
    private let transport: any HTTPTransport

    private var apiVersion: APIVersion?
    private var loginTask: Task<Void, Error>?
    /// Counts successful logins, so a request that failed under an old session knows not to log in again.
    private var loginCount = 0
    /// Session cookies by name. Kept here, not in a system cookie store, so each server's sign-in is isolated.
    private var cookies: [String: String] = [:]

    public init(config: ServerConfig, secret: String, transport: any HTTPTransport) {
        self.config = config
        self.secret = secret
        self.transport = transport
    }

    struct APIVersion: Comparable, Sendable {
        var major: Int, minor: Int
        init(_ major: Int, _ minor: Int) { (self.major, self.minor) = (major, minor) }
        init?(_ text: String) {
            let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").map { Int($0) }
            guard parts.count >= 2, let major = parts[0], let minor = parts[1] else { return nil }
            self.init(major, minor)
        }
        static func < (a: Self, b: Self) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
    }

    // MARK: Session

    /// Signs in if needed and confirms this is qBittorrent. Returns its version, such as "v5.1.0".
    @discardableResult
    public func connect() async throws -> String {
        _ = try await version()
        return try await text("app/version").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func logout() async {
        guard config.auth == .password, loginCount > 0 else { return }
        _ = try? await perform(Self.formRequest(url("auth/logout"), [:]))
    }

    private func version() async throws -> APIVersion {
        if let apiVersion { return apiVersion }
        guard let parsed = APIVersion(try await text("app/webapiVersion")) else { throw QBError.notQBittorrent }
        apiVersion = parsed
        return parsed
    }

    private func logIn() async throws {
        if let loginTask { return try await loginTask.value }
        let task = Task { try await performLogin() }
        loginTask = task
        defer { loginTask = nil }
        try await task.value
    }

    private func performLogin() async throws {
        cookies = [:]
        let request = Self.formRequest(url("auth/login"), ["username": config.username, "password": secret])
        let (data, response) = try await perform(request)
        switch response.statusCode {
        case 200, 204:
            // Before 5.2, a wrong password was reported as HTTP 200 with the body "Fails."
            let body = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if body == "Fails." { throw QBError.wrongCredentials }
            guard body.isEmpty || body == "Ok." else { throw QBError.notQBittorrent }
            loginCount += 1
        case 401: throw QBError.wrongCredentials
        case 403: throw QBError.banned
        case 404, 405: throw QBError.notQBittorrent
        default: throw QBError.http(response.statusCode, "")
        }
    }

    // MARK: Requests

    private func url(_ endpoint: String) -> URL {
        config.url.appending(path: "api/v2/" + endpoint)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        if !cookies.isEmpty {
            let header = cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
        let (data, response) = try await transport.send(request)
        if let header = response.value(forHTTPHeaderField: "Set-Cookie") {
            for cookie in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: request.url!) {
                let isExpired = cookie.value.isEmpty || cookie.expiresDate.map { $0 < .now } == true
                cookies[cookie.name] = isExpired ? nil : cookie.value
            }
        }
        return (data, response)
    }

    @discardableResult
    private func send(_ original: URLRequest) async throws -> Data {
        var request = original
        if config.auth == .apiKey { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        if config.auth == .password, loginCount == 0 { try await logIn() }

        let loginsBefore = loginCount
        var (data, response) = try await perform(request)
        if response.statusCode == 403, config.auth == .password {
            // The session expired or the server restarted.
            if loginCount == loginsBefore { try await logIn() }
            (data, response) = try await perform(request)
        }

        switch response.statusCode {
        case 200..<300: return data
        case 403: throw QBError.unauthorized
        case 401: throw config.auth == .apiKey ? QBError.unauthorized : QBError.rejected
        default:
            let isText = response.mimeType == "text/plain"
            throw QBError.http(response.statusCode, isText ? String(decoding: data.prefix(300), as: UTF8.self) : "")
        }
    }

    private func get(_ endpoint: String, _ query: [String: String] = [:]) async throws -> Data {
        var components = URLComponents(url: url(endpoint), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.percentEncodedQuery = Self.formEncode(query) }
        return try await send(URLRequest(url: components.url!))
    }

    private func text(_ endpoint: String) async throws -> String {
        String(decoding: try await get(endpoint), as: UTF8.self)
    }

    private func json<T: Decodable>(_ type: T.Type, _ endpoint: String, _ query: [String: String] = [:]) async throws -> T {
        try Self.decode(type, try await get(endpoint, query))
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw QBError.notQBittorrent }
    }

    @discardableResult
    private func post(_ endpoint: String, _ form: [String: String] = [:]) async throws -> Data {
        try await send(Self.formRequest(url(endpoint), form))
    }

    private func post(_ endpoint: String, hashes: some Collection<String>, _ form: [String: String] = [:]) async throws {
        // Never send an empty list; the API treats some hash values, such as "all", specially.
        guard !hashes.isEmpty else { return }
        try await post(endpoint, form.merging(["hashes": hashes.joined(separator: "|")]) { $1 })
    }

    static func formRequest(_ url: URL, _ form: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncode(form).utf8)
        return request
    }

    static func formEncode(_ form: [String: String]) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }
        return form.sorted { $0.key < $1.key }.map { "\(escape($0))=\(escape($1))" }.joined(separator: "&")
    }

    // MARK: Reading

    public func mainData(since rid: Int64) async throws -> JSONObject {
        try await json(JSONObject.self, "sync/maindata", ["rid": String(rid)])
    }

    public func properties(_ hash: String) async throws -> TorrentProperties {
        TorrentProperties(try await json(JSONObject.self, "torrents/properties", ["hash": hash]))
    }

    public func files(_ hash: String) async throws -> [TorrentFile] {
        try await json([JSONObject].self, "torrents/files", ["hash": hash])
            .enumerated().map { TorrentFile($0.element, position: $0.offset) }
    }

    public func trackers(_ hash: String) async throws -> [Tracker] {
        try await json([JSONObject].self, "torrents/trackers", ["hash": hash]).map(Tracker.init)
    }

    public func peers(_ hash: String) async throws -> [Peer] {
        let response = try await json(JSONObject.self, "sync/torrentPeers", ["hash": hash, "rid": "0"])
        return (response["peers"]?.object ?? [:])
            .compactMap { id, value in value.object.map { Peer(id: id, $0) } }
            .sorted { ($0.downloadSpeed + $0.uploadSpeed, $1.id) > ($1.downloadSpeed + $1.uploadSpeed, $0.id) }
    }

    // MARK: Torrent actions

    public func start(_ hashes: Set<String>) async throws {
        try await post(try await usesStartStop() ? "torrents/start" : "torrents/resume", hashes: hashes)
    }

    public func stop(_ hashes: Set<String>) async throws {
        try await post(try await usesStartStop() ? "torrents/stop" : "torrents/pause", hashes: hashes)
    }

    /// qBittorrent 5.0 (Web API 2.11) renamed pause/resume to stop/start and dropped the old names.
    private func usesStartStop() async throws -> Bool { try await version() >= APIVersion(2, 11) }

    public func delete(_ hashes: Set<String>, deleteFiles: Bool) async throws {
        try await post("torrents/delete", hashes: hashes, ["deleteFiles": String(deleteFiles)])
    }

    public func recheck(_ hashes: Set<String>) async throws { try await post("torrents/recheck", hashes: hashes) }
    public func reannounce(_ hashes: Set<String>) async throws { try await post("torrents/reannounce", hashes: hashes) }
    public func moveInQueue(_ hashes: Set<String>, _ move: QueueMove) async throws {
        try await post("torrents/\(move.rawValue)", hashes: hashes)
    }
    public func setForceStart(_ hashes: Set<String>, _ on: Bool) async throws {
        try await post("torrents/setForceStart", hashes: hashes, ["value": String(on)])
    }
    public func setSuperSeeding(_ hashes: Set<String>, _ on: Bool) async throws {
        try await post("torrents/setSuperSeeding", hashes: hashes, ["value": String(on)])
    }
    public func setAutoManaged(_ hashes: Set<String>, _ on: Bool) async throws {
        try await post("torrents/setAutoManagement", hashes: hashes, ["enable": String(on)])
    }
    public func toggleSequential(_ hashes: Set<String>) async throws {
        try await post("torrents/toggleSequentialDownload", hashes: hashes)
    }
    public func toggleFirstLastPiecePriority(_ hashes: Set<String>) async throws {
        try await post("torrents/toggleFirstLastPiecePrio", hashes: hashes)
    }
    public func setCategory(_ hashes: Set<String>, _ category: String) async throws {
        try await post("torrents/setCategory", hashes: hashes, ["category": category])
    }
    public func addTags(_ hashes: Set<String>, _ tags: [String]) async throws {
        try await post("torrents/addTags", hashes: hashes, ["tags": tags.joined(separator: ",")])
    }
    public func removeTags(_ hashes: Set<String>, _ tags: [String]) async throws {
        // An empty tag list means "remove every tag" to the server.
        guard !tags.isEmpty else { return }
        try await post("torrents/removeTags", hashes: hashes, ["tags": tags.joined(separator: ",")])
    }
    public func setLocation(_ hashes: Set<String>, _ path: String) async throws {
        try await post("torrents/setLocation", hashes: hashes, ["location": path])
    }
    /// Limits are in bytes per second; 0 is unlimited.
    public func setLimits(_ hashes: Set<String>, download: Int64, upload: Int64) async throws {
        try await post("torrents/setDownloadLimit", hashes: hashes, ["limit": String(download)])
        try await post("torrents/setUploadLimit", hashes: hashes, ["limit": String(upload)])
    }
    public func setShareLimits(_ hashes: Set<String>, _ limits: ShareLimits) async throws {
        try await post("torrents/setShareLimits", hashes: hashes, [
            "ratioLimit": String(limits.ratio),
            "seedingTimeLimit": String(limits.seedingMinutes),
            "inactiveSeedingTimeLimit": String(limits.inactiveSeedingMinutes),
            // Required by 5.2 and later, ignored before that.
            "shareLimitAction": "Default",
            "shareLimitsMode": "Default",
        ])
    }
    public func rename(_ hash: String, to name: String) async throws {
        try await post("torrents/rename", ["hash": hash, "name": name])
    }
    public func setFilePriority(_ hash: String, files: [Int], _ priority: FilePriority) async throws {
        guard !files.isEmpty else { return }
        try await post("torrents/filePrio", [
            "hash": hash, "id": files.map(String.init).joined(separator: "|"), "priority": String(priority.rawValue),
        ])
    }
    public func addTrackers(_ hash: String, urls: [String]) async throws {
        try await post("torrents/addTrackers", ["hash": hash, "urls": urls.joined(separator: "\n")])
    }
    public func removeTracker(_ hash: String, url: String) async throws {
        // 5.x decodes each URL a second time on the server, so a literal "|" or "%" must be escaped.
        let escape = try await version() >= APIVersion(2, 11)
        let value = escape ? url.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "|", with: "%7C") : url
        try await post("torrents/removeTrackers", ["hash": hash, "urls": value])
    }

    // MARK: Categories and tags

    public func createCategory(_ name: String, savePath: String) async throws {
        try await post("torrents/createCategory", ["category": name, "savePath": savePath])
    }
    public func editCategory(_ name: String, savePath: String) async throws {
        try await post("torrents/editCategory", ["category": name, "savePath": savePath])
    }
    public func removeCategory(_ name: String) async throws {
        try await post("torrents/removeCategories", ["categories": name])
    }
    public func createTag(_ name: String) async throws { try await post("torrents/createTags", ["tags": name]) }
    public func deleteTag(_ name: String) async throws { try await post("torrents/deleteTags", ["tags": name]) }

    // MARK: Adding

    public func add(links: [String], options: AddTorrentOptions) async throws {
        var form = try await fields(for: options)
        form["urls"] = links.joined(separator: "\n")
        try await add(MultipartForm(fields: form))
    }

    public func add(file: Data, named name: String, options: AddTorrentOptions) async throws {
        try await add(MultipartForm(fields: try await fields(for: options), file: (name, file)))
    }

    private func fields(for o: AddTorrentOptions) async throws -> [String: String] {
        let version = try await version()
        var f: [String: String] = [
            version >= APIVersion(2, 11) ? "stopped" : "paused": String(!o.startImmediately),
            "sequentialDownload": String(o.sequential),
            "firstLastPiecePrio": String(o.firstLastPiecePriority),
        ]
        if o.skipHashCheck { f[version >= APIVersion(2, 16) ? "seedMode" : "skip_checking"] = "true" }
        if !o.category.isEmpty { f["category"] = o.category }
        if !o.tags.isEmpty { f["tags"] = o.tags.joined(separator: ",") }
        if !o.savePath.isEmpty {
            f["savepath"] = o.savePath
            // Otherwise automatic management would override the chosen folder.
            f["autoTMM"] = "false"
        }
        return f
    }

    private func add(_ form: MultipartForm) async throws {
        var request = URLRequest(url: url("torrents/add"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.body
        do {
            let data = try await send(request)
            // Before 5.2, failure was reported as HTTP 200 with the body "Fails."
            if String(decoding: data, as: UTF8.self).hasPrefix("Fails") { throw QBError.addFailed }
        } catch QBError.http(409, _) {
            throw QBError.addFailed
        }
    }

    // MARK: Transfer and preferences

    public func toggleAlternativeLimits() async throws { try await post("transfer/toggleSpeedLimitsMode") }

    /// Sets the global limits currently in force, in bytes per second; 0 is unlimited.
    public func setGlobalLimits(download: Int64, upload: Int64) async throws {
        try await post("transfer/setDownloadLimit", ["limit": String(download)])
        try await post("transfer/setUploadLimit", ["limit": String(upload)])
    }

    public func preferences() async throws -> JSONObject { try await json(JSONObject.self, "app/preferences") }

    /// Sends only the given keys; everything else on the server is left alone.
    public func setPreferences(_ changes: JSONObject) async throws {
        guard !changes.isEmpty else { return }
        let data = try JSONEncoder().encode(changes)
        try await post("app/setPreferences", ["json": String(decoding: data, as: UTF8.self)])
    }

    // MARK: Search

    public func searchPlugins() async throws -> [SearchPlugin] {
        try await json([JSONObject].self, "search/plugins").map(SearchPlugin.init)
    }

    public func startSearch(_ pattern: String) async throws -> Int64 {
        let data = try await post("search/start", ["pattern": pattern, "plugins": "enabled", "category": "all"])
        guard let id = try Self.decode(JSONObject.self, data)["id"]?.int else { throw QBError.notQBittorrent }
        return id
    }

    public func searchResults(_ id: Int64, offset: Int) async throws -> SearchPage {
        let page = try await json(JSONObject.self, "search/results", ["id": String(id), "offset": String(offset), "limit": "500"])
        let results = (page["results"]?.array ?? []).enumerated().compactMap { i, v in
            v.object.map { SearchResult(id: offset + i, $0) }
        }
        return SearchPage(results: results, isRunning: page["status"]?.string == "Running", total: Int(page["total"]?.int ?? 0))
    }

    /// Stops the search if it is still running and frees its results on the server.
    public func deleteSearch(_ id: Int64) async throws { try await post("search/delete", ["id": String(id)]) }
}

struct MultipartForm {
    let contentType: String
    let body: Data

    init(fields: [String: String], file: (name: String, data: Data)? = nil) {
        let boundary = "QBKit-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        if let file {
            // The filename sits inside a quoted header value, so anything that could end it is replaced.
            let safe = String(file.name.map { "\"\\\r\n".contains($0) || $0.isNewline ? "_" : $0 })
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"torrents\"; filename=\"\(safe)\"\r\nContent-Type: application/x-bittorrent\r\n\r\n".utf8))
            body.append(file.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        self.body = body
        contentType = "multipart/form-data; boundary=\(boundary)"
    }
}
