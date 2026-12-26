import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security) && canImport(CryptoKit)
import CryptoKit
import Security
#endif

extension URLSession {
    /// The app's session for servers: the system's certificate check, plus certificates the
    /// user pinned in a server's form (self-signed ones such as Portainer's).
    public static let foyer: URLSession = {
        #if canImport(Security) && canImport(CryptoKit)
        URLSession(configuration: .default, delegate: PinningDelegate(store: .shared), delegateQueue: nil)
        #else
        URLSession.shared
        #endif
    }()
}

#if canImport(Security) && canImport(CryptoKit)
/// Lets a pinned certificate through and remembers what an untrusted server showed. Redirects
/// follow `RedirectRule`.
final class PinningDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let store: CertificateTrustStore

    init(store: CertificateTrustStore) {
        self.store = store
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust else {
            return (.performDefaultHandling, nil)
        }
        let systemTrusts = SecTrustEvaluateWithError(trust, nil)
        if systemTrusts { return (.performDefaultHandling, nil) }
        let hostKey = CertificatePins.hostKey(host: space.host, port: space.port)
        let fingerprint = Self.fingerprint(of: trust)
        if let fingerprint { store.noteSeen(fingerprint, for: hostKey) }
        switch TrustDecision.decide(systemTrusts: systemTrusts, fingerprint: fingerprint, pinned: store.pin(for: hostKey)) {
        case .trust: return (.useCredential, URLCredential(trust: trust))
        case .useDefault: return (.performDefaultHandling, nil)
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        RedirectRule.follow(request, from: task.originalRequest ?? request)
    }

    /// SHA-256 of the server's own (leaf) certificate.
    static func fingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
        let der = SecCertificateCopyData(leaf) as Data
        return CertificateFingerprint.format(SHA256.hash(data: der))
    }
}
#endif
