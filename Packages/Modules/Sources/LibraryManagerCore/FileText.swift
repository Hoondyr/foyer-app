import Foundation

public struct FileDetailRow: Hashable, Sendable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// The text file cards and File Details show. Missing values are skipped, never shown as blanks.
public enum FileText {
    public static func quality(_ file: MediaFile) -> String {
        // A revision on a quality the server couldn't tell says nothing useful.
        if file.qualityName == "Unknown" { return file.qualityName }
        if file.revision.isRepack { return "\(file.qualityName) · Repack" }
        if file.revision.version > 1 { return "\(file.qualityName) · Proper" }
        return file.qualityName
    }

    public static func score(_ value: Int) -> String {
        if value > 0 { return "+\(value)" }
        if value < 0 { return "\u{2212}\(-value)" }
        return "0"
    }

    /// Whether a card or details should show the score at all.
    public static func showsScore(_ file: MediaFile) -> Bool {
        !file.customFormats.isEmpty || file.customFormatScore != 0
    }

    /// "E5", "E5–E6", or "E1, E3" for numbers that aren't consecutive.
    public static func episodes(_ numbers: [Int]) -> String? {
        let sorted = Array(Set(numbers)).sorted()
        guard let first = sorted.first, let last = sorted.last else { return nil }
        if sorted.count == 1 { return "E\(first)" }
        if last - first == sorted.count - 1 { return "E\(first)–E\(last)" }
        return sorted.map { "E\($0)" }.joined(separator: ", ")
    }

    public static func channels(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    public static func bitrate(_ bitsPerSecond: Int) -> String {
        if bitsPerSecond >= 1_000_000 { return String(format: "%.1f Mbps", Double(bitsPerSecond) / 1_000_000) }
        return "\(Int((Double(bitsPerSecond) / 1000).rounded())) kbps"
    }

    public static func mediaLine(_ info: MediaInfo?) -> String? {
        guard let info else { return nil }
        let audio = [info.audioCodec, info.audioChannels.flatMap { $0 > 0 ? channels($0) : nil }].compactMap { $0 }.joined(separator: " ")
        let parts: [String?] = [
            info.videoCodec,
            known(resolution: info.resolution),
            info.videoDynamicRangeType ?? info.videoDynamicRange,
            audio.isEmpty ? nil : audio,
            info.audioBitrateText,
            info.audioBits,
            info.audioSampleRate,
            languages(info.audioLanguages, limit: 3),
            languages(info.subtitles, limit: 3).map { "Subs: \($0)" },
            known(runTime: info.runTime),
        ]
        let present = parts.compactMap { $0 }
        return present.isEmpty ? nil : present.joined(separator: " · ")
    }

    public static func detailRows(_ file: MediaFile) -> [FileDetailRow] {
        let info = file.mediaInfo
        let pairs: [(String, String?)] = [
            ("Path", file.path),
            ("Relative Path", file.relativePath),
            ("Size", file.size > 0 ? file.size.formatted(.byteCount(style: .file)) : nil),
            ("Added", file.dateAdded.map { $0.formatted(date: .abbreviated, time: .shortened) }),
            ("Quality", quality(file)),
            ("Release Type", file.releaseType?.title),
            ("Languages", file.languages.isEmpty ? nil : file.languages.joined(separator: ", ")),
            ("Release Group", file.releaseGroup),
            ("Scene Name", file.sceneName),
            ("Edition", file.edition),
            ("Video Codec", info?.videoCodec),
            ("Resolution", known(resolution: info?.resolution)),
            ("Dynamic Range", info?.videoDynamicRangeType ?? info?.videoDynamicRange),
            ("Bit Depth", info?.videoBitDepth.flatMap { $0 > 0 ? "\($0)-bit" : nil }),
            ("Video Bitrate", info?.videoBitrate.flatMap { $0 > 0 ? bitrate($0) : nil }),
            ("FPS", info?.videoFps.flatMap { $0 > 0 ? $0.formatted(.number.precision(.fractionLength(0...3))) : nil }),
            ("Scan Type", info?.scanType),
            ("Audio Codec", info?.audioCodec),
            ("Channels", info?.audioChannels.flatMap { $0 > 0 ? channels($0) : nil }),
            ("Audio Bitrate", info?.audioBitrate.flatMap { $0 > 0 ? bitrate($0) : nil } ?? info?.audioBitrateText),
            ("Audio Bit Depth", info?.audioBits),
            ("Sample Rate", info?.audioSampleRate),
            ("Audio Streams", info?.audioStreamCount.flatMap { $0 > 0 ? "\($0)" : nil }),
            ("Audio Languages", languages(info?.audioLanguages)),
            ("Subtitles", languages(info?.subtitles)),
            ("Runtime", known(runTime: info?.runTime)),
        ]
        return pairs.compactMap { label, value in
            guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return FileDetailRow(label: label, value: value)
        }
    }

    /// "0x0" means the server couldn't read the picture size.
    static func known(resolution: String?) -> String? {
        guard let resolution, resolution != "0x0" else { return nil }
        return resolution
    }

    /// A runtime of all zeros ("0:00", "00:00:00") means the server couldn't read it.
    static func known(runTime: String?) -> String? {
        guard let runTime, runTime.contains(where: { $0.isNumber && $0 != "0" }) else { return nil }
        return runTime
    }

    /// "eng/spa/spa" → "English, Spanish": one name per language, in the server's order.
    /// With a limit, the rest are counted: "English, Arabic, Catalan +5".
    public static func languages(_ raw: String?, limit: Int? = nil) -> String? {
        guard let raw else { return nil }
        var seen = Set<String>()
        let names = raw.split(separator: "/")
            .map { LanguageNames.name(for: $0.trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !names.isEmpty else { return nil }
        guard let limit, names.count > limit else { return names.joined(separator: ", ") }
        return names.prefix(limit).joined(separator: ", ") + " +\(names.count - limit)"
    }
}

/// English names for the ISO 639-2 codes the servers' media info uses.
enum LanguageNames {
    static func name(for code: String) -> String {
        guard code.count == 3, code.allSatisfy(\.isLetter) else { return code }
        return table[code.lowercased()] ?? code.uppercased()
    }

    static let table: [String: String] = [
        "eng": "English", "spa": "Spanish", "fre": "French", "fra": "French", "ger": "German", "deu": "German",
        "ita": "Italian", "por": "Portuguese", "dut": "Dutch", "nld": "Dutch", "jpn": "Japanese", "kor": "Korean",
        "chi": "Chinese", "zho": "Chinese", "rus": "Russian", "ara": "Arabic", "hin": "Hindi", "tam": "Tamil",
        "tel": "Telugu", "tha": "Thai", "vie": "Vietnamese", "ind": "Indonesian", "may": "Malay", "msa": "Malay",
        "fil": "Filipino", "tgl": "Tagalog", "heb": "Hebrew", "tur": "Turkish", "gre": "Greek", "ell": "Greek",
        "pol": "Polish", "cze": "Czech", "ces": "Czech", "slo": "Slovak", "slk": "Slovak", "slv": "Slovenian",
        "hun": "Hungarian", "rum": "Romanian", "ron": "Romanian", "bul": "Bulgarian", "hrv": "Croatian",
        "srp": "Serbian", "bos": "Bosnian", "ukr": "Ukrainian", "swe": "Swedish", "nor": "Norwegian",
        "nob": "Norwegian Bokmål", "nno": "Norwegian Nynorsk", "dan": "Danish", "fin": "Finnish", "ice": "Icelandic",
        "isl": "Icelandic", "est": "Estonian", "lav": "Latvian", "lit": "Lithuanian", "cat": "Catalan",
        "baq": "Basque", "eus": "Basque", "glg": "Galician", "alb": "Albanian", "sqi": "Albanian", "mac": "Macedonian",
        "mkd": "Macedonian", "per": "Persian", "fas": "Persian", "urd": "Urdu", "ben": "Bengali", "mal": "Malayalam",
        "kan": "Kannada", "mar": "Marathi", "pan": "Punjabi", "guj": "Gujarati", "geo": "Georgian", "kat": "Georgian",
        "arm": "Armenian", "hye": "Armenian", "aze": "Azerbaijani", "kaz": "Kazakh", "uzb": "Uzbek", "mon": "Mongolian",
        "khm": "Khmer", "lao": "Lao", "bur": "Burmese", "mya": "Burmese", "wel": "Welsh", "cym": "Welsh",
        "gle": "Irish", "lat": "Latin", "afr": "Afrikaans", "swa": "Swahili", "zul": "Zulu", "amh": "Amharic",
        "som": "Somali", "yor": "Yoruba", "epo": "Esperanto", "bel": "Belarusian", "und": "",
    ]
}
