import Foundation

/// Runs Foyer's shell scripts under `sh`, whatever the login shell is. A server's login shell
/// may be fish, which refuses POSIX syntax such as `( … )` groups, `$?` and `if … fi`.
public enum POSIXShell {
    /// `sh -c '<script>'`, quoted so bash, zsh, dash and fish all pass the same script to `sh`.
    public static func command(_ script: String) -> String {
        "sh -c " + quoted(script)
    }

    /// Single quotes that mean the same in POSIX shells and in fish. A quote becomes `'\''`,
    /// and a backslash `'\\'` (fish reads `\\` inside single quotes as one backslash, POSIX
    /// shells as two, so backslashes are kept outside the quotes).
    public static func quoted(_ text: String) -> String {
        var result = "'"
        for character in text {
            switch character {
            case "'": result += #"'\''"#
            case "\\": result += #"'\\'"#
            default: result.append(character)
            }
        }
        return result + "'"
    }
}
