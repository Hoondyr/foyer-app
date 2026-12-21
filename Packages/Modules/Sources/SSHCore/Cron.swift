import Foundation

/// A cron schedule: five fields or a macro such as `@daily`.
public struct CronSchedule: Hashable, Sendable {
    /// As written.
    public let text: String
    public let isReboot: Bool
    /// The five fields after expanding a macro.
    let fields: [String]
    let minutes: Set<Int>
    let hours: Set<Int>
    let days: Set<Int>
    let months: Set<Int>
    let weekdays: Set<Int>

    static let macros = [
        "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *", "@monthly": "0 0 1 * *",
        "@weekly": "0 0 * * 0", "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@hourly": "0 * * * *",
    ]
    static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    static let weekdayWords = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        self.text = trimmed
        let lower = trimmed.lowercased()
        if lower == "@reboot" {
            isReboot = true
            fields = []
            minutes = []; hours = []; days = []; months = []; weekdays = []
            return
        }
        isReboot = false
        let expanded = Self.macros[lower] ?? trimmed
        let parts = expanded.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5,
              let minutes = Self.values(parts[0], 0...59, names: []),
              let hours = Self.values(parts[1], 0...23, names: []),
              let days = Self.values(parts[2], 1...31, names: []),
              let months = Self.values(parts[3], 1...12, names: Self.monthNames, firstName: 1),
              let weekdays = Self.values(parts[4], 0...7, names: Self.dayNames, firstName: 0)
        else { return nil }
        fields = parts
        self.minutes = minutes
        self.hours = hours
        self.days = days
        self.months = months
        self.weekdays = Set(weekdays.map { $0 == 7 ? 0 : $0 })
    }

    /// `*`, `n`, `a-b`, `*/s`, `a-b/s` and lists, with names where the field has them.
    static func values(_ field: String, _ range: ClosedRange<Int>, names: [String], firstName: Int = 0) -> Set<Int>? {
        var result = Set<Int>()
        for part in field.lowercased().split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard pieces.count <= 2 else { return nil }
            var step = 1
            if pieces.count == 2 {
                guard let parsed = Int(pieces[1]), parsed > 0 else { return nil }
                step = parsed
            }
            let base = String(pieces[0])
            var low: Int
            var high: Int
            if base == "*" {
                low = range.lowerBound
                high = range.upperBound
            } else if let dash = base.firstIndex(of: "-") {
                guard let a = number(String(base[..<dash]), names, firstName), let b = number(String(base[base.index(after: dash)...]), names, firstName),
                      a <= b else { return nil }
                low = a
                high = b
            } else {
                guard let n = number(base, names, firstName) else { return nil }
                low = n
                high = pieces.count == 2 ? range.upperBound : n
            }
            guard range.contains(low), range.contains(high) else { return nil }
            result.formUnion(stride(from: low, through: high, by: step))
        }
        return result.isEmpty ? nil : result
    }

    private static func number(_ text: String, _ names: [String], _ firstName: Int) -> Int? {
        if let value = Int(text) { return value }
        return names.firstIndex(of: text).map { $0 + firstName }
    }

    /// Vixie cron: when both day fields are restricted, a day matching either runs.
    var dayOfMonthRestricted: Bool { !(fields.count == 5 && fields[2].hasPrefix("*")) }
    var dayOfWeekRestricted: Bool { !(fields.count == 5 && fields[4].hasPrefix("*")) }

    public var description: String {
        if isReboot { return "At startup" }
        let f = fields
        let single = { (text: String) -> Int? in Int(text) }
        if f.allSatisfy({ $0 == "*" }) { return "Every minute" }
        if f[0].hasPrefix("*/"), f[1...].allSatisfy({ $0 == "*" }), let n = Int(f[0].dropFirst(2)) {
            return n == 1 ? "Every minute" : "Every \(n) minutes"
        }
        guard let minute = single(f[0]) else { return f.joined(separator: " ") }
        if f[1...].allSatisfy({ $0 == "*" }) { return "Every hour at :" + Self.two(minute) }
        guard let hour = single(f[1]) else { return f.joined(separator: " ") }
        let time = Self.two(hour) + ":" + Self.two(minute)
        if f[2] == "*", f[3] == "*", f[4] == "*" { return "Every day at \(time)" }
        if f[2] == "*", f[3] == "*", weekdays.count == 1, let day = weekdays.first, !f[4].contains(where: { ",-/*".contains($0) }) {
            return "Every \(Self.weekdayWords[day]) at \(time)"
        }
        if let day = single(f[2]), f[3] == "*", f[4] == "*" { return "Monthly on day \(day) at \(time)" }
        return f.joined(separator: " ")
    }

    private static func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }

    /// The next run strictly after `date`, or nil for `@reboot` (or nothing within a year).
    public func nextRun(after date: Date, calendar: Calendar) -> Date? {
        guard !isReboot else { return nil }
        let start = date.addingTimeInterval(60)
        let firstDay = calendar.startOfDay(for: start)
        let sortedHours = hours.sorted()
        let sortedMinutes = minutes.sorted()
        for offset in 0...366 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: firstDay) else { continue }
            let parts = calendar.dateComponents([.month, .day, .weekday], from: day)
            guard let month = parts.month, let dayOfMonth = parts.day, let weekday = parts.weekday, months.contains(month) else { continue }
            let domMatch = days.contains(dayOfMonth)
            let dowMatch = weekdays.contains(weekday - 1)
            let dayMatches: Bool
            switch (dayOfMonthRestricted, dayOfWeekRestricted) {
            case (true, true): dayMatches = domMatch || dowMatch
            case (true, false): dayMatches = domMatch
            case (false, true): dayMatches = dowMatch
            case (false, false): dayMatches = true
            }
            guard dayMatches else { continue }
            for hour in sortedHours {
                for minute in sortedMinutes {
                    guard let candidate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { continue }
                    if candidate > date { return candidate }
                }
            }
        }
        return nil
    }
}

/// A line of a crontab: a job, or anything else (comments, variables, blank lines) kept as is.
public enum CrontabLine: Hashable, Sendable {
    case job(schedule: String, command: String, raw: String)
    case other(String)

    var raw: String {
        switch self {
        case let .job(_, _, raw), let .other(raw): raw
        }
    }

    static func parse(_ raw: String) -> CrontabLine {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, !line.hasPrefix("#") else { return .other(raw) }
        let fields = line.split(maxSplits: 5, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace).map(String.init)
        if line.hasPrefix("@") {
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace).map(String.init)
            if parts.count == 2, CronSchedule(parts[0]) != nil { return .job(schedule: parts[0], command: parts[1].trimmingCharacters(in: .whitespaces), raw: raw) }
            return .other(raw)
        }
        guard fields.count == 6 else { return .other(raw) }
        let schedule = fields[0..<5].joined(separator: " ")
        guard CronSchedule(schedule) != nil else { return .other(raw) }
        return .job(schedule: schedule, command: fields[5].trimmingCharacters(in: .whitespaces), raw: raw)
    }
}

public struct CrontabJob: Hashable, Sendable, Identifiable {
    /// The line's index in the crontab.
    public let index: Int
    public let schedule: CronSchedule
    public let command: String
    public var id: Int { index }
}

public struct Crontab: Hashable, Sendable {
    public var lines: [CrontabLine]

    public init(parsing text: String) {
        var raw = text.components(separatedBy: "\n")
        if raw.last == "" { raw.removeLast() }
        lines = raw.map(CrontabLine.parse)
    }

    /// Always ends with a newline (cron ignores a last line without one).
    public var text: String {
        lines.isEmpty ? "" : lines.map(\.raw).joined(separator: "\n") + "\n"
    }

    public var jobs: [CrontabJob] {
        lines.enumerated().compactMap { index, line in
            guard case let .job(schedule, command, _) = line, let parsed = CronSchedule(schedule) else { return nil }
            return CrontabJob(index: index, schedule: parsed, command: command)
        }
    }

    /// Whether `job` is still on its line, unchanged: the check before writing an edit or a
    /// delete made from an older copy.
    public func holds(_ job: CrontabJob) -> Bool {
        jobs.contains(job)
    }

    public func replacing(index: Int, schedule: String, command: String) -> Crontab {
        var copy = self
        copy.lines[index] = Self.job(schedule, command)
        return copy
    }

    public func appending(schedule: String, command: String) -> Crontab {
        var copy = self
        copy.lines.append(Self.job(schedule, command))
        return copy
    }

    public func removing(index: Int) -> Crontab {
        var copy = self
        copy.lines.remove(at: index)
        return copy
    }

    private static func job(_ schedule: String, _ command: String) -> CrontabLine {
        let schedule = schedule.trimmingCharacters(in: .whitespaces)
        let command = command.trimmingCharacters(in: .whitespaces)
        return .job(schedule: schedule, command: command, raw: "\(schedule) \(command)")
    }
}

/// A job from `/etc/crontab` or `/etc/cron.d`, which name the user to run as.
public struct SystemCronJob: Hashable, Sendable, Identifiable {
    public let file: String
    public let schedule: CronSchedule
    public let user: String
    public let command: String
    public let id: String
}

public enum CronCommands {
    public static let userList = "crontab -l 2>/dev/null; true"
    public static let systemList = "for f in /etc/crontab /etc/cron.d/*; do [ -f \"$f\" ] && { echo \"@@file $f\"; cat \"$f\"; }; done 2>/dev/null; true"

    /// Replaces the whole crontab with `crontab`.
    public static func write(_ crontab: Crontab) -> String {
        "crontab - <<'FOYER_CRONTAB'\n" + crontab.text + "FOYER_CRONTAB\n"
    }

    public static func parseSystem(_ output: String) -> [SystemCronJob] {
        var file = ""
        var jobs: [SystemCronJob] = []
        for (index, raw) in output.split(separator: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("@@file ") {
                file = String(line.dropFirst(7))
                continue
            }
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let id = "\(file):\(index)"
            if line.hasPrefix("@") {
                let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace).map(String.init)
                if parts.count == 3, let schedule = CronSchedule(parts[0]) {
                    jobs.append(SystemCronJob(file: file, schedule: schedule, user: parts[1], command: parts[2].trimmingCharacters(in: .whitespaces), id: id))
                }
                continue
            }
            let parts = line.split(maxSplits: 6, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count == 7, let schedule = CronSchedule(parts[0..<5].joined(separator: " ")) else { continue }
            jobs.append(SystemCronJob(file: file, schedule: schedule, user: parts[5], command: parts[6].trimmingCharacters(in: .whitespaces), id: id))
        }
        return jobs
    }
}
