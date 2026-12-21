import Foundation

extension JSONDecoder {
    /// Decoder for Sonarr/Radarr style JSON: ISO 8601 dates with or without fractional
    /// seconds (up to 7 digits), and plain `yyyy-MM-dd` dates read as UTC midnight.
    public static var server: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = ServerDate.parse(string) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized date: \(string)")
            }
            return date
        }
        return decoder
    }
}

extension JSONEncoder {
    /// Encoder that writes dates as ISO 8601 in UTC.
    public static var server: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(.iso8601))
        }
        return encoder
    }
}

enum ServerDate {
    private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSeconds = Date.ISO8601FormatStyle()
    private static let dateOnly = Date.ISO8601FormatStyle().year().month().day()

    static func parse(_ raw: String) -> Date? {
        let string = truncatingFraction(raw)
        if let date = try? withFraction.parse(string) { return date }
        if let date = try? wholeSeconds.parse(string) { return date }
        if string.count == 10, let date = try? dateOnly.parse(string) { return date }
        return nil
    }

    /// "…:00.1234567Z" → "…:00.123Z" (the parser accepts at most millisecond precision reliably).
    static func truncatingFraction(_ string: String) -> String {
        guard let dot = string.firstIndex(of: ".") else { return string }
        let digitsStart = string.index(after: dot)
        let digitsEnd = string[digitsStart...].firstIndex { !$0.isNumber } ?? string.endIndex
        let digits = string[digitsStart..<digitsEnd]
        guard digits.count > 3 else { return string }
        return String(string[..<digitsStart]) + digits.prefix(3) + string[digitsEnd...]
    }
}
