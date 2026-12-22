import Foundation

public enum AuthMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case password, apiKey, none
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .password: "Password"
        case .apiKey: "API key"
        case .none: "None"
        }
    }
}

/// Everything about a saved server except its secret, which lives in the keychain.
public struct ServerConfig: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name = ""
    public var url: URL
    public var auth = AuthMethod.password
    public var username = ""
    public var trustsSelfSigned = false
    /// SHA-256 of the self-signed certificate seen on first connection. Later connections must match.
    public var pinnedFingerprint: String?

    public init(url: URL) { self.url = url }

    public var displayName: String { name.isEmpty ? (url.host() ?? url.absoluteString) : name }

    /// Accepts what people actually type ("192.168.1.5:8080", "nas.local/qbt/") and returns a base URL.
    public static func parseURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var c = URLComponents(string: text),
              let scheme = c.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = c.host, !host.isEmpty else { return nil }
        c.scheme = scheme
        c.query = nil
        c.fragment = nil
        c.user = nil
        c.password = nil
        while c.path.hasSuffix("/") { c.path.removeLast() }
        return c.url
    }

    /// True when credentials would cross the public internet unencrypted.
    public var isInsecureOverInternet: Bool {
        url.scheme == "http" && !Self.isPrivateHost(url.host() ?? "")
    }

    static func isPrivateHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if host.contains(":") {
            return host == "::1" || ["fc", "fd", "fe8", "fe9", "fea", "feb"].contains { host.hasPrefix($0) }
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        if parts.count == 4, octets.count == 4 {
            switch (octets[0], octets[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            case (100, 64...127): return true  // Tailscale and other carrier-grade NAT ranges
            default: return false
            }
        }
        return parts.count == 1 || [".local", ".lan", ".home.arpa", ".internal", ".ts.net"].contains { host.hasSuffix($0) }
    }
}
