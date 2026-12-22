import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum QBError: LocalizedError, Sendable, Equatable {
    case wrongCredentials
    case banned
    case unauthorized
    case rejected
    case notQBittorrent
    case certificateChanged
    case addFailed
    case http(Int, String)
    case network(URLError)

    /// Retrying these automatically cannot help, and repeated bad logins get the device banned.
    public var needsAttention: Bool {
        switch self {
        case .wrongCredentials, .banned, .unauthorized, .rejected, .notQBittorrent, .certificateChanged: true
        case .addFailed, .http, .network: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .wrongCredentials:
            "The username or password is incorrect."
        case .banned:
            "qBittorrent has temporarily banned this device after too many failed logins. Wait, or restart qBittorrent, then try again."
        case .unauthorized:
            "The server needs a sign-in. Check the authentication method and credentials."
        case .rejected:
            "qBittorrent refused the request. If you use a reverse proxy or custom hostname, check “Server domains” and host header validation in its Web UI options."
        case .notQBittorrent:
            "This address responded, but not like a qBittorrent Web UI. Check the port and path."
        case .certificateChanged:
            "The server's certificate has changed since you first trusted it. If you replaced it, edit the server and reset the trusted certificate."
        case .addFailed:
            "qBittorrent didn't add the torrent. It may be invalid or already in the list."
        case .http(let code, let message):
            message.isEmpty ? "The server returned an error (HTTP \(code))." : message
        case .network(let error):
            switch error.code {
            case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                "Can't reach the server. Check the address, and that this device is on the right network or VPN."
            case .timedOut: "The server took too long to respond."
            case .notConnectedToInternet:
                "No connection. If the server is on your local network, also check Local Network access in Settings."
            case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .secureConnectionFailed:
                "Couldn't make a secure connection. If the server uses a self-signed certificate, turn on “Trust self-signed certificate”."
            default: error.localizedDescription
            }
        }
    }
}
