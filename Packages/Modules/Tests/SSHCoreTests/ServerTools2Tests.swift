import Foundation
import Testing
@testable import SSHCore

@Suite struct ServerTools2Tests {
    @Test func tmuxParsesAndQuotes() {
        // Printable fields, name last (tmux turns tabs into _ without a UTF-8 locale).
        #expect(Tmux.listCommand.contains("-F '#{session_windows} #{session_attached} #{session_name}'"))
        let sessions = Tmux.parse("2 1 main\n1 0 foyer 1\n")
        #expect(sessions == [TmuxSession(name: "main", windows: 2, attached: 1), TmuxSession(name: "foyer 1", windows: 1, attached: 0)])
        #expect(Tmux.attachCommand("foyer 1") == "tmux new-session -A -s 'foyer 1'")
        #expect(Tmux.nextName(existing: ["foyer-1", "main"]) == "foyer-2")
        // Closing a session that already ended is not an error.
        #expect(Tmux.closeCommand("foyer 1") == "tmux kill-session -t '=foyer 1' 2>/dev/null; true")
        #expect(!Tmux.isValidName("a.b"))
        #expect(!Tmux.isValidName("  "))
        #expect(Tmux.isValidName("work"))
    }

    static let testKey = "AAAAC3NzaC1lZDI1NTE5AAAAIAOhB7/zzhC+HXDdGOdLwJln5NYwm6UNXx3chmQSVTG4"

    @Test func authorizedKeysParse() throws {
        let file = "# managed by hand\nno-pty ssh-ed25519 \(Self.testKey) laptop\nssh-ed25519 \(Self.testKey) phone key\n"
        let keys = AuthorizedKeys.parse(file)
        try #require(keys.count == 2)
        #expect(keys[0].line == 2)
        #expect(keys[0].options == "no-pty")
        #expect(keys[0].comment == "laptop")
        #expect(keys[1].comment == "phone key")
        // The same value `ssh-keygen -l` prints for this key.
        #expect(keys[0].fingerprint == "SHA256:lbmsoA0yIEcEiVDRnMWuzm+nV+3ZEEpVIURqFoeSspg")
        #expect(AuthorizedKeys.blob(ofPublicKey: "ssh-ed25519 \(Self.testKey) foyer") == Self.testKey)
    }

    @Test func removeKeyCommandQuotesBlob() {
        let command = AuthorizedKeys.removeCommand(blob: "AAAA'x")
        #expect(command.contains("'AAAA'\\''x'"))
        // A grep error (exit 2) must never empty the file.
        // Nor may a temp file that couldn't be made: a fresh mktemp file, and never an empty
        // result (the sign-in key always stays).
        #expect(command.hasPrefix("T=$(mktemp ~/.ssh/.authorized_keys.XXXXXX) || T=; s=1; if [ -n \"$T\" ]; then grep -vF"))
        #expect(command.contains("if [ $s -le 1 ] && [ -s \"$T\" ]; then cat \"$T\" > ~/.ssh/authorized_keys"))
        #expect(command.hasSuffix("echo \"@@exit $s\""))
    }

    @Test func cronDescriptions() {
        #expect(CronSchedule("0 3 * * *")?.description == "Every day at 03:00")
        #expect(CronSchedule("*/15 * * * *")?.description == "Every 15 minutes")
        #expect(CronSchedule("30 * * * *")?.description == "Every hour at :30")
        #expect(CronSchedule("0 9 * * 1")?.description == "Every Monday at 09:00")
        #expect(CronSchedule("@reboot")?.description == "At startup")
        #expect(CronSchedule("0 0 1 * *")?.description == "Monthly on day 1 at 00:00")
    }

    @Test func cronNextRun() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 22, minute: 30)))
        func at(_ day: Int, _ hour: Int) -> Date? {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: 0))
        }
        #expect(CronSchedule("0 3 * * *")?.nextRun(after: now, calendar: calendar) == at(19, 3))
        #expect(CronSchedule("0 9 * * 1")?.nextRun(after: now, calendar: calendar) == at(21, 9))
        // Both day fields restricted: the 13th or any Friday (cron's OR rule).
        #expect(CronSchedule("0 0 13 * 5")?.nextRun(after: now, calendar: calendar) == at(25, 0))
        #expect(CronSchedule("0 0 * * 7")?.nextRun(after: now, calendar: calendar) == at(20, 0))
        #expect(CronSchedule("@reboot")?.nextRun(after: now, calendar: calendar) == nil)
    }

    @Test func cronRejectsBad() {
        #expect(CronSchedule("61 * * * *") == nil)
        #expect(CronSchedule("* * *") == nil)
        #expect(CronSchedule("0 0 * * mon-fri") != nil)
    }

    @Test func crontabRoundTrips() {
        let text = "MAILTO=me\n# backup\n0 3 * * * /backup.sh\n\n@reboot /start.sh\n"
        let crontab = Crontab(parsing: text)
        #expect(crontab.text == text)
        #expect(crontab.jobs.map(\.command) == ["/backup.sh", "/start.sh"])
        let edited = crontab.replacing(index: 2, schedule: "0 4 * * *", command: "/backup.sh --full")
        #expect(edited.text == "MAILTO=me\n# backup\n0 4 * * * /backup.sh --full\n\n@reboot /start.sh\n")
        #expect(crontab.removing(index: 2).jobs.count == 1)
        #expect(Crontab(parsing: "").appending(schedule: "* * * * *", command: "date").text == "* * * * * date\n")
    }

    @Test func crontabHoldsOnlyTheSameJobOnTheSameLine() throws {
        let old = Crontab(parsing: "# backups\n0 3 * * * /backup.sh\n*/5 * * * * /ping.sh\n")
        let job = try #require(old.jobs.first)
        #expect(old.holds(job))
        // Edited on the server since: same line, different command.
        #expect(!Crontab(parsing: "# backups\n0 3 * * * /other.sh\n*/5 * * * * /ping.sh\n").holds(job))
        // A line added above moves the job down: the index no longer points at it.
        #expect(!Crontab(parsing: "MAILTO=me\n# backups\n0 3 * * * /backup.sh\n").holds(job))
    }

    @Test func cronCommandsHaveNoLeadingSpace() {
        #expect(Crontab(parsing: "0 3 * * *   /x.sh\n@daily  /y.sh\n").jobs.map(\.command) == ["/x.sh", "/y.sh"])
        let system = CronCommands.parseSystem("@@file /etc/crontab\n0 3 * * * root   /z.sh\n@daily  root  /w.sh\n")
        #expect(system.map(\.command) == ["/z.sh", "/w.sh"])
        // The line itself is kept as written.
        #expect(Crontab(parsing: "0 3 * * *   /x.sh\n").text == "0 3 * * *   /x.sh\n")
    }

    @Test func cronWriteUsesHeredoc() {
        let command = CronCommands.write(Crontab(parsing: "0 3 * * * /backup.sh\n"))
        #expect(command.hasPrefix("crontab - <<'FOYER_CRONTAB'\n0 3 * * * /backup.sh\n"))
        #expect(command.hasSuffix("FOYER_CRONTAB\n"))
    }

    @Test func systemCronParses() throws {
        let jobs = CronCommands.parseSystem("@@file /etc/crontab\nSHELL=/bin/sh\n17 * * * * root cd / && run-parts --report /etc/cron.hourly\n")
        try #require(jobs.count == 1)
        #expect(jobs[0].user == "root")
        #expect(jobs[0].file == "/etc/crontab")
        #expect(jobs[0].command == "cd / && run-parts --report /etc/cron.hourly")
    }

    @Test @MainActor func terminalPickerNumbersTerminals() {
        let list = SessionList()
        let a = list.open(title: "web", host: "h", key: "ssh.1")
        list.open(title: "tmux", host: "h", key: "ssh.1.tmux.main")
        let b = list.open(title: "web", host: "h", key: "ssh.1")
        list.open(title: "other", host: "h", key: "ssh.2")
        let rows = TerminalPicker.terminals(in: list.sessions, key: "ssh.1")
        #expect(rows.map(\.id) == [a, b])
        #expect(rows.map(\.title) == ["Terminal 1", "Terminal 2"])
    }

    @Test func terminalPickerNeeded() {
        #expect(!TerminalPicker.isNeeded(openTerminals: 0, tmuxSessions: 0))
        #expect(TerminalPicker.isNeeded(openTerminals: 1, tmuxSessions: 0))
        #expect(TerminalPicker.isNeeded(openTerminals: 0, tmuxSessions: 2))
    }

    @Test func pastedKeyLine() {
        let key = "ssh-ed25519 \(Self.testKey) me@laptop"
        #expect(AuthorizedKeys.line(fromPasted: key + "\n", name: "") == key)
        #expect(AuthorizedKeys.line(fromPasted: "  " + key, name: " Work Mac ") == "ssh-ed25519 \(Self.testKey) Work Mac")
        #expect(AuthorizedKeys.line(fromPasted: "ssh-ed25519 \(Self.testKey)", name: "") == "ssh-ed25519 \(Self.testKey)")
        #expect(AuthorizedKeys.line(fromPasted: "no-pty " + key, name: "") == nil)
        #expect(AuthorizedKeys.line(fromPasted: "ssh-ed25519 not*base64", name: "") == nil)
        #expect(AuthorizedKeys.line(fromPasted: "hello", name: "") == nil)
        // A name can't add a second line.
        #expect(AuthorizedKeys.line(fromPasted: key, name: "a\nb") == "ssh-ed25519 \(Self.testKey) a b")
        // The blob must hold a key of the type it's labelled with.
        #expect(AuthorizedKeys.line(fromPasted: "ssh-rsa \(Self.testKey)", name: "") == nil)
        #expect(AuthorizedKeys.line(fromPasted: "ssh-ed25519 AAAA", name: "") == nil)
    }
}
