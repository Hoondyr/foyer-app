import Foundation

/// How a kind's servers sign in. The server form shows the matching fields.
public enum SignIn: Sendable, Hashable {
    /// An API key, sent by the service's client (the arr kinds, Bazarr, Portainer).
    case apiKey
    /// Email and password, or a pasted API key instead (Beszel).
    case emailPassword
    /// A username and a key from the SSH Keys list (SSH). The key's id is the server's saved
    /// secret; the private key has its own Keychain item.
    case sshKey
}

/// What an `.emailPassword` server keeps in the Keychain under its id: a login, or a pasted
/// token. Saved as JSON for a login; a token is saved as itself, like an API key.
public enum LoginSecret: Codable, Sendable, Hashable {
    case password(email: String, password: String)
    case token(String)

    private struct Login: Codable { let email: String; let password: String }

    public func encoded() -> String {
        switch self {
        case let .token(token):
            return token
        case let .password(email, password):
            let data = (try? JSONEncoder().encode(Login(email: email, password: password))) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// A saved login, or anything else as a pasted token.
    public static func decode(_ secret: String) -> LoginSecret {
        if let login = try? JSONDecoder().decode(Login.self, from: Data(secret.utf8)) {
            return .password(email: login.email, password: login.password)
        }
        return .token(secret)
    }
}
