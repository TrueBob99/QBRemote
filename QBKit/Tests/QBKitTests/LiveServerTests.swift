import Foundation
import Testing
@testable import QBKit

/// End-to-end checks against a real, disposable qBittorrent. Skipped unless QBT_URL is set:
///
///     QBT_URL=http://localhost:8080 QBT_USER=admin QBT_PASS=… swift test --filter LiveServer
///
/// It adds and deletes torrents and changes preferences, so never aim it at a server you use.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["QBT_URL"] != nil), .serialized)
@MainActor struct LiveServerTests {
    let env = ProcessInfo.processInfo.environment

    func makeStore(password: String? = nil) throws -> TorrentStore {
        var config = ServerConfig(url: try #require(ServerConfig.parseURL(env["QBT_URL"]!)))
        config.username = env["QBT_USER"] ?? "admin"
        let client = QBClient(
            config: config, secret: password ?? env["QBT_PASS"] ?? "", transport: URLSessionTransport(config: config))
        return TorrentStore(config: config, client: client)
    }

    /// A tiny two-file torrent.
    static let torrentFile: Data = {
        let pieces = String(repeating: "A", count: 20)
        return Data(("d8:announce34:http://tracker.invalid/a%20b?k=1&x4:infod5:filesld6:lengthi600e4:pathl3:sub5:a.txteed6:lengthi400e4:pathl5:b.txteee"
            + "4:name8:QBKit up12:piece lengthi16384e6:pieces20:\(pieces)7:privatei1eee").utf8)
    }()

    func eventually(_ what: String, _ store: TorrentStore, _ check: () async throws -> Bool) async throws {
        for _ in 0..<40 {
            try await store.refresh()
            if try await check() { return }
            try await Task.sleep(for: .milliseconds(150))
        }
        Issue.record("Timed out waiting for: \(what)")
    }

    @Test func wrongPasswordIsReported() async throws {
        await #expect(throws: QBError.wrongCredentials) { try await makeStore(password: "nope").refresh() }
    }

    @Test func torrentLifecycle() async throws {
        let store = try makeStore()
        let c = store.client
        try await store.refresh()
        #expect(store.phase == .online && store.serverVersion.hasPrefix("v"))
        for hash in store.data.torrents.keys { try await c.delete([hash], deleteFiles: true) }
        try await eventually("empty list", store) { store.data.torrents.isEmpty }

        try? await c.removeCategory("Tëst & Co")  // Left behind if an earlier run was interrupted.
        try await c.createCategory("Tëst & Co", savePath: "")
        try await c.createTag("one")
        var options = AddTorrentOptions()
        options.startImmediately = false
        options.category = "Tëst & Co"
        options.tags = ["one", "two words"]
        try await c.add(file: Self.torrentFile, named: "wëird \"name\".torrent", options: options)
        try await eventually("added", store) { store.data.torrents.count == 1 }
        let hash = try #require(store.data.torrents.keys.first)
        try await eventually("stopped", store) { store.torrent(hash)?.state == .stoppedDL }
        let t = try #require(store.torrent(hash))
        #expect(t.name == "QBKit up" && t.category == "Tëst & Co" && t.size == 1000)
        #expect(Set(t.tags) == ["one", "two words"])
        #expect(store.data.categories["Tëst & Co"] != nil && store.data.tags.isSuperset(of: ["one", "two words"]))

        await #expect(throws: QBError.self) { try await c.add(file: Data("junk".utf8), named: "x.torrent", options: options) }

        let files = try await c.files(hash)
        #expect(files.map(\.name) == ["a.txt", "b.txt"] && files[0].folder == "QBKit up/sub")
        try await c.setFilePriority(hash, files: [1], .skip)
        try await eventually("file skipped", store) { try await c.files(hash)[1].priority == .skip }
        #expect(try await c.properties(hash).pieceCount == 1)
        #expect(try await c.peers(hash).isEmpty)

        let original = "http://tracker.invalid/a%20b?k=1&x"
        #expect(try await c.trackers(hash).contains { $0.url == original })
        try await c.addTrackers(hash, urls: ["http://second.invalid/announce"])
        try await eventually("tracker added", store) { try await c.trackers(hash).contains { $0.url.contains("second") } }
        try await c.removeTracker(hash, url: original)
        try await eventually("tracker removed", store) { try await !c.trackers(hash).contains { $0.url == original } }

        try await c.rename(hash, to: "Näme + 100% & more")
        try await c.setLimits([hash], download: 51200, upload: 10240)
        try await c.setShareLimits([hash], ShareLimits(ratio: 1.5, seedingMinutes: 90, inactiveSeedingMinutes: -1))
        try await c.removeTags([hash], ["one"])
        try await c.setCategory([hash], "")
        try await c.toggleSequential([hash])
        try await c.setAutoManaged([hash], true)
        try await c.setSuperSeeding([hash], false)
        try await eventually("edits applied", store) {
            guard let t = store.torrent(hash) else { return false }
            return t.name == "Näme + 100% & more" && t.downloadLimit == 51200 && t.uploadLimit == 10240 && t.ratioLimit == 1.5
                && t.seedingTimeLimit == 90 && t.tags == ["two words"] && t.category == "" && t.isSequential && t.isAutoManaged
        }

        try await c.setPreferences(["queueing_enabled": .bool(true)])
        try await c.moveInQueue([hash], .top)
        try await c.start([hash])
        try await eventually("started", store) { store.torrent(hash)?.state.isStopped == false }
        try await c.setForceStart([hash], true)
        try await eventually("forced", store) { store.torrent(hash)?.isForceStart == true }
        try await c.stop([hash])
        try await eventually("stopped again", store) { store.torrent(hash)?.state.isStopped == true }
        try await c.recheck([hash])
        try await c.reannounce([hash])

        try await c.delete([hash], deleteFiles: true)
        try await c.removeCategory("Tëst & Co")
        try await c.deleteTag("two words")
        try await eventually("cleaned up", store) {
            store.data.torrents.isEmpty && store.data.categories["Tëst & Co"] == nil && !store.data.tags.contains("two words")
        }
    }

    @Test func limitsAndPreferences() async throws {
        let store = try makeStore()
        let c = store.client
        try await store.refresh()
        if store.data.server.usesAlternativeLimits { try await c.toggleAlternativeLimits() }
        try await c.setGlobalLimits(download: 2_097_152, upload: 1_048_576)
        try await eventually("limits set", store) { store.data.server.downloadLimit == 2_097_152 && store.data.server.uploadLimit == 1_048_576 }

        // With alternative limits on, the same calls must change those and leave the normal ones alone.
        try await c.toggleAlternativeLimits()
        try await c.setGlobalLimits(download: 512_000, upload: 256_000)
        try await eventually("alternative on", store) { store.data.server.usesAlternativeLimits && store.data.server.downloadLimit == 512_000 }
        let prefs = try await c.preferences()
        #expect(prefs["alt_dl_limit"]?.int == 512_000 && prefs["dl_limit"]?.int == 2_097_152)
        try await c.toggleAlternativeLimits()

        try await c.setPreferences(["max_active_downloads": .int(7), "save_path": .string("/tmp/qbkit & test")])
        let after = try await c.preferences()
        #expect(after["max_active_downloads"]?.int == 7 && after["save_path"]?.string == "/tmp/qbkit & test")
        try await c.setPreferences(["save_path": try #require(prefs["save_path"])])
    }

    @Test func sessionSurvivesLogout() async throws {
        let store = try makeStore()
        try await store.refresh()
        await store.client.logout()
        try await store.refresh()
        #expect(store.phase == .online)
    }

    @Test func searchRuns() async throws {
        let c = try makeStore().client
        _ = try await c.searchPlugins()
        let id = try await c.startSearch("ubuntu")
        _ = try await c.searchResults(id, offset: 0)
        try await c.deleteSearch(id)
    }
}
