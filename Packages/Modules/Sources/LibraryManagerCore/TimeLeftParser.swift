import Foundation

/// Parses the servers' .NET TimeSpan strings: "hh:mm:ss", "d.hh:mm:ss", optional fraction.
public enum TimeLeftParser {
    public static func parse(_ string: String?) -> Duration? {
        guard let string, !string.isEmpty else { return nil }
        var days = 0
        var clock = Substring(string)
        if let dot = clock.firstIndex(of: "."), let colon = clock.firstIndex(of: ":"), dot < colon {
            guard let parsed = Int(clock[..<dot]) else { return nil }
            days = parsed
            clock = clock[clock.index(after: dot)...]
        }
        let parts = clock.split(separator: ":")
        guard parts.count == 3,
              let hours = Int(parts[0]), let minutes = Int(parts[1]),
              let seconds = Double(parts[2])
        else { return nil }
        let total = days * 86_400 + hours * 3_600 + minutes * 60 + Int(seconds)
        return .seconds(total)
    }
}

/// Fraction downloaded, 0...1. A zero size means nothing is known yet.
public func downloadProgress(size: Double, sizeLeft: Double) -> Double {
    guard size > 0 else { return 0 }
    return min(max(1 - sizeLeft / size, 0), 1)
}
