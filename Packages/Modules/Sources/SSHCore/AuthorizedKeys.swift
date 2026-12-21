import CryptoKit
import Foundation

/// One line of the server's `~/.ssh/authorized_keys`.
public struct AuthorizedKey: Hashable, Sendable, Identifiable {
    /// The file's own line number, from 1.
    public let line: Int
    public let options: String?
    public let type: String
    public let blob: String
    public let comment: String
    /// As `ssh-keygen -l` prints it: `SHA256:` and unpadded base64.
    public let fingerprint: String
    public var id: Int { line }
}

public enum AuthorizedKeys {
    public static let listCommand = "cat ~/.ssh/authorized_keys 2>/dev/null; true"

    static let types: Set<String> = [
        "ssh-ed25519", "ssh-rsa", "ssh-dss", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521",
        "sk-ssh-ed25519@openssh.com", "sk-ecdsa-sha2-nistp256@openssh.com",
    ]

    public static func parse(_ text: String) -> [AuthorizedKey] {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { index, raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            var fields = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            var options: String?
            if let first = fields.first, !types.contains(first) {
                options = first
                fields.removeFirst()
            }
            guard fields.count >= 2, types.contains(fields[0]), let fingerprint = fingerprint(ofBlob: fields[1]) else { return nil }
            return AuthorizedKey(line: index + 1, options: options, type: fields[0], blob: fields[1],
                                 comment: fields.dropFirst(2).joined(separator: " "), fingerprint: fingerprint)
        }
    }

    public static func fingerprint(ofBlob blob: String) -> String? {
        guard let data = Data(base64Encoded: blob) else { return nil }
        let digest = Data(SHA256.hash(data: data)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }

    /// The base64 part of an OpenSSH public key line.
    public static func blob(ofPublicKey publicKey: String) -> String? {
        let fields = publicKey.split(separator: " ").map(String.init)
        guard let index = fields.firstIndex(where: { types.contains($0) }), index + 1 < fields.count else { return nil }
        return fields[index + 1]
    }

    /// A pasted public key as one authorized_keys line: `type blob`, then `name` when given, else
    /// the pasted comment. Nil when it isn't a key Foyer can read.
    public static func line(fromPasted text: String, name: String) -> String? {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let fields = first.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count >= 2, types.contains(fields[0]), blobType(fields[1]) == fields[0] else { return nil }
        // One line only: control characters (a pasted newline) become spaces.
        let trimmedName = String(name.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = trimmedName.isEmpty ? fields.dropFirst(2).joined(separator: " ") : trimmedName
        return ([fields[0], fields[1]] + (comment.isEmpty ? [] : [comment])).joined(separator: " ")
    }

    /// The key type written inside a blob (its first length-prefixed string), or nil when the
    /// blob isn't base64 or is cut short.
    static func blobType(_ blob: String) -> String? {
        guard let data = Data(base64Encoded: blob), data.count >= 4 else { return nil }
        let bytes = [UInt8](data)
        let length = bytes[0..<4].reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= bytes.count - 4 else { return nil }
        return String(bytes: bytes[4..<(4 + length)], encoding: .utf8)
    }

    /// Every line without that key, via a fresh `mktemp` file; written back with `cat >` so the
    /// file keeps its permissions. Only when grep ran (exit 0 or 1) and the result isn't empty:
    /// a grep error or a temp file that couldn't be made must never empty the file (the sign-in
    /// key always stays, so a right result is never empty). Ends with `@@exit <status>`.
    public static func removeCommand(blob: String) -> String {
        "T=$(mktemp ~/.ssh/.authorized_keys.XXXXXX) || T=; s=1; if [ -n \"$T\" ]; then "
            + "grep -vF -- \(InstallCommand.quoted(blob)) ~/.ssh/authorized_keys > \"$T\"; s=$?; "
            + "if [ $s -le 1 ] && [ -s \"$T\" ]; then cat \"$T\" > ~/.ssh/authorized_keys; s=$?; else s=1; fi; "
            + "rm -f \"$T\"; fi; echo \"@@exit $s\""
    }
}
