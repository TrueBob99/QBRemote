import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import CryptoKit
import Security
#endif

/// The network seam; tests substitute their own.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public final class URLSessionTransport: HTTPTransport {
    private let session: URLSession
    private let trust: TrustDelegate

    public init(config: ServerConfig) {
        trust = TrustDelegate(config: config)
        let c = URLSessionConfiguration.ephemeral
        // QBClient manages the session cookie itself.
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 4
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: c, delegate: trust, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// Fingerprint of a self-signed certificate accepted during this session, if any.
    public var acceptedFingerprint: String? { trust.accepted }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw QBError.notQBittorrent }
            return (data, http)
        } catch let error as URLError {
            if trust.sawMismatch { throw QBError.certificateChanged }
            if error.code == .cancelled { throw CancellationError() }
            throw QBError.network(error)
        }
    }
}

/// Trust-on-first-use for self-signed certificates, and only when the person opted in.
private final class TrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let host: String?
    private let allowsSelfSigned: Bool
    private let lock = NSLock()
    private var pin: String?
    private var _accepted: String?
    private var _sawMismatch = false

    init(config: ServerConfig) {
        host = config.url.host()
        allowsSelfSigned = config.trustsSelfSigned
        pin = config.pinnedFingerprint
    }

    var accepted: String? { lock.withLock { _accepted } }
    var sawMismatch: Bool { lock.withLock { _sawMismatch } }

    #if canImport(Security)
    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard allowsSelfSigned,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host == host,
              let trust = challenge.protectionSpace.serverTrust,
              !SecTrustEvaluateWithError(trust, nil),
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first
        else {
            // Properly signed certificates take the normal path, so they can renew freely.
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02X", $0) }.joined(separator: ":")
        let matches = lock.withLock {
            if pin == nil { pin = fingerprint }
            if pin == fingerprint { _accepted = fingerprint } else { _sawMismatch = true }
            return pin == fingerprint
        }
        if matches {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
    #endif
}
