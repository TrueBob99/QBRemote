import Foundation
import Observation
#if canImport(Security)
import Security
#endif

public protocol SecretStore: Sendable {
    func secret(for id: UUID) -> String?
    func setSecret(_ secret: String?, for id: UUID) throws
}

/// The saved servers and which one is selected.
@MainActor @Observable
public final class ServerList {
    public private(set) var servers: [ServerConfig]
    public private(set) var selectedID: UUID?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let secrets: any SecretStore

    public init(defaults: UserDefaults = .standard, secrets: any SecretStore) {
        self.defaults = defaults
        self.secrets = secrets
        let saved = defaults.data(forKey: "servers").flatMap { try? JSONDecoder().decode([ServerConfig].self, from: $0) } ?? []
        let selected = defaults.string(forKey: "selectedServer").flatMap(UUID.init(uuidString:))
        servers = saved
        selectedID = saved.contains { $0.id == selected } ? selected : saved.first?.id
    }

    public var selected: ServerConfig? { servers.first { $0.id == selectedID } }
    public func secret(for config: ServerConfig) -> String { secrets.secret(for: config.id) ?? "" }

    public func save(_ config: ServerConfig, secret: String) throws {
        try secrets.setSecret(config.auth == .none ? nil : secret, for: config.id)
        update(config)
        if selectedID == nil { select(config.id) }
    }

    /// Saves changes that don't involve the secret.
    public func update(_ config: ServerConfig) {
        if let i = servers.firstIndex(where: { $0.id == config.id }) { servers[i] = config } else { servers.append(config) }
        persist()
    }

    public func remove(_ id: UUID) {
        try? secrets.setSecret(nil, for: id)
        servers.removeAll { $0.id == id }
        if selectedID == id { selectedID = servers.first?.id }
        persist()
    }

    public func select(_ id: UUID) {
        selectedID = id
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(servers), forKey: "servers")
        defaults.set(selectedID?.uuidString, forKey: "selectedServer")
    }
}

#if canImport(Security)
public struct KeychainStore: SecretStore {
    public struct KeychainError: LocalizedError {
        let status: OSStatus
        public var errorDescription: String? { "Couldn't save to the keychain (error \(status))." }
    }

    public init() {}

    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "QBRemote.server",
         kSecAttrAccount as String: id.uuidString]
    }

    public func secret(for id: UUID) -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public func setSecret(_ secret: String?, for id: UUID) throws {
        SecItemDelete(query(id) as CFDictionary)
        guard let secret else { return }
        var q = query(id)
        q[kSecValueData as String] = Data(secret.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}
#endif
