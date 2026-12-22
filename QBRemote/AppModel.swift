import Foundation
import Observation
import QBKit

@MainActor @Observable
final class AppModel {
    let servers = ServerList(secrets: KeychainStore())
    private(set) var store: TorrentStore?
    /// Set when a magnet link or .torrent file is waiting to be reviewed and added.
    var pendingAdd: AddRequest?
    var openError: String?

    @ObservationIgnored private var transport: URLSessionTransport?

    init() { connect() }

    /// Builds a fresh connection to the selected server, replacing any current one.
    func connect() {
        if let old = store {
            old.stop()
            Task { await old.client.logout() }
        }
        guard let config = servers.selected else {
            store = nil
            transport = nil
            return
        }
        let transport = URLSessionTransport(config: config)
        let client = QBClient(config: config, secret: servers.secret(for: config), transport: transport)
        let store = TorrentStore(config: config, client: client)
        self.transport = transport
        self.store = store
        store.start()
    }

    func select(_ id: UUID) {
        guard id != servers.selectedID else { return }
        servers.select(id)
        connect()
    }

    func remove(_ id: UUID) {
        let wasSelected = id == servers.selectedID
        servers.remove(id)
        if wasSelected { connect() }
    }

    func save(_ config: ServerConfig, secret: String) throws {
        try servers.save(config, secret: secret)
        servers.select(config.id)
        connect()
    }

    /// Remembers a self-signed certificate the first time it is accepted.
    func rememberCertificate() {
        guard var config = servers.selected, config.pinnedFingerprint == nil,
              let fingerprint = transport?.acceptedFingerprint else { return }
        config.pinnedFingerprint = fingerprint
        servers.update(config)
    }

    func open(_ url: URL) {
        if url.scheme?.lowercased() == "magnet" {
            pendingAdd = AddRequest(links: url.absoluteString)
        } else if url.isFileURL {
            do { pendingAdd = AddRequest(files: [try TorrentUpload(contentsOf: url)]) } catch {
                openError = error.localizedDescription
            }
        }
    }
}

struct AddRequest: Identifiable {
    let id = UUID()
    var links = ""
    var files: [TorrentUpload] = []
}

struct TorrentUpload: Identifiable, Hashable, Sendable {
    let id = UUID()
    let name: String
    let data: Data

    init(contentsOf url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        name = url.lastPathComponent
        data = try Data(contentsOf: url)
    }
}
