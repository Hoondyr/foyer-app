import Foundation

/// The one-line command that adds a public key to `~/.ssh/authorized_keys` on a host: creates the
/// folder and file with the right permissions, ends the file with a newline if it doesn't
/// (so the key can't run onto the last line), and adds the key only if it isn't there yet.
public enum InstallCommand {
    public static func make(publicKey: String) -> String {
        let key = quoted(publicKey.trimmingCharacters(in: .whitespacesAndNewlines))
        return "mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
            + " && { [ -z \"$(tail -c1 ~/.ssh/authorized_keys)\" ] || echo >> ~/.ssh/authorized_keys; }"
            + " && (grep -qxF \(key) ~/.ssh/authorized_keys || echo \(key) >> ~/.ssh/authorized_keys)"
    }

    /// `make` for pasting into a terminal: run by `sh`, so it works when the login shell is fish.
    public static func pasteable(publicKey: String) -> String {
        POSIXShell.command(make(publicKey: publicKey))
    }

    /// Single quotes for the shell; a quote inside becomes `'\''`.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
