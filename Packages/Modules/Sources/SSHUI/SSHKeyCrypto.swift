import Citadel
import CryptoKit
import Foundation
import NIOSSH
import SSHCore

/// Making and reading SSH keys with Citadel: the only place that parses private keys.
enum SSHKeyCrypto {
    enum KeyError: Error, Equatable {
        case needsPassphrase, wrongPassphrase, unsupported, unsupportedEncryption, invalid

        var message: String {
            switch self {
            case .needsPassphrase: "This key needs its passphrase"
            case .wrongPassphrase: "Wrong passphrase"
            case .unsupported: "Only Ed25519 and RSA keys are supported"
            case .unsupportedEncryption: "This key's encryption isn't supported. Remove its passphrase or use aes256-ctr."
            case .invalid: "That isn't an OpenSSH private key"
            }
        }
    }

    /// A new Ed25519 key. Saved without a passphrase: the Keychain protects it.
    static func generateEd25519(comment: String) -> (pem: String, publicKey: String) {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey)
        // Not Citadel's makeSSHRepresentation: it can write padding its own reader refuses.
        let pem = OpenSSHKeyFormat.ed25519(privateKey: Array(key.rawRepresentation),
                                           publicKey: Array(key.publicKey.rawRepresentation), comment: comment)
        return (pem, comment.isEmpty ? publicKey : "\(publicKey) \(comment)")
    }

    /// Checks a pasted or imported key and gives its kind and public key line.
    static func read(pem: String, passphrase: String?, comment: String) throws(KeyError) -> (kind: SSHKeyKind, publicKey: String) {
        let text = pem.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        let key = try privateKey(pem: text, passphrase: passphrase)
        let line = String(openSSHPublicKey: key.key.publicKey)
        return (key.kind, comment.isEmpty ? line : "\(line) \(comment)")
    }

    /// The key, ready for NIOSSH.
    static func privateKey(pem: String, passphrase: String?) throws(KeyError) -> (kind: SSHKeyKind, key: NIOSSHPrivateKey) {
        let text = readable(pem)
        let decryptionKey = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
        let type: SSHKeyType
        do {
            type = try SSHKeyDetection.detectPrivateKeyType(from: text)
        } catch {
            throw .invalid
        }
        do {
            switch type {
            case .ed25519:
                return (.ed25519, NIOSSHPrivateKey(ed25519Key: try Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: decryptionKey)))
            case .rsa:
                return (.rsa, NIOSSHPrivateKey(custom: try Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: decryptionKey)))
            default:
                throw KeyError.unsupported
            }
        } catch let error as KeyError {
            throw error
        } catch {
            throw map(error, hadPassphrase: decryptionKey != nil)
        }
    }

    /// A key with a block of padding Citadel refuses is fixed on read.
    static func readable(_ pem: String) -> String {
        OpenSSHKeyFormat.repairingPadding(pem) ?? pem
    }

    /// Citadel's key errors only say what went wrong in their description.
    static func map(_ error: any Error, hadPassphrase: Bool) -> KeyError {
        let text = String(describing: error)
        if text.contains("missingDecryptionKey") { return .needsPassphrase }
        if text.contains("invalidCheck") || text.contains("cryptoError") { return hadPassphrase ? .wrongPassphrase : .needsPassphrase }
        if text.contains("unsupportedCipher") || text.contains("unsupportedKDF") { return .unsupportedEncryption }
        if text.contains("UnsupportedFeature") || text.contains("unsupported") { return .unsupported }
        return .invalid
    }
}
