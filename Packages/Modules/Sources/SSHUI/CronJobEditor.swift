import SSHCore
import SharedUI
import SwiftUI

/// Add or edit a cron job: a schedule from presets or five custom fields, with
/// its description and next run shown live, and the command.
struct CronJobEditor: View {
    enum Mode: String, CaseIterable, Identifiable {
        case minutes = "Every N Minutes", hourly = "Hourly", daily = "Daily", weekly = "Weekly"
        case monthly = "Monthly", custom = "Custom"
        var id: String { rawValue }
    }

    let title: String
    /// Saves, and returns an error to show, or nil when it worked.
    let save: @MainActor (_ schedule: String, _ command: String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode
    @State private var every: Int
    @State private var minute: Int
    @State private var hour: Int
    @State private var weekday: Int
    @State private var day: Int
    @State private var custom: String
    @State private var command: String
    @State private var saving = false
    @State private var failure: String?
    @State private var confirmCancel = false
    private let original: (schedule: String, command: String)

    init(title: String, schedule: String = "0 3 * * *", command: String = "",
         save: @escaping @MainActor (_ schedule: String, _ command: String) async -> String?) {
        self.title = title
        self.save = save
        original = (schedule, command)
        let preset = Self.preset(for: schedule)
        _mode = State(initialValue: preset.mode)
        _every = State(initialValue: preset.every)
        _minute = State(initialValue: preset.minute)
        _hour = State(initialValue: preset.hour)
        _weekday = State(initialValue: preset.weekday)
        _day = State(initialValue: preset.day)
        _custom = State(initialValue: schedule)
        _command = State(initialValue: command)
    }

    var schedule: String {
        switch mode {
        case .minutes: "*/\(every) * * * *"
        case .hourly: "\(minute) * * * *"
        case .daily: "\(minute) \(hour) * * *"
        case .weekly: "\(minute) \(hour) * * \(weekday)"
        case .monthly: "\(minute) \(hour) \(day) * *"
        case .custom: custom.trimmingCharacters(in: .whitespaces)
        }
    }

    private var parsed: CronSchedule? { CronSchedule(schedule) }
    private var trimmedCommand: String { command.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { parsed != nil && !trimmedCommand.isEmpty && !trimmedCommand.contains("\n") }
    private var isDirty: Bool { schedule != original.schedule || trimmedCommand != original.command }

    var body: some View {
        NavigationStack {
            Form {
                Section("Schedule") {
                    Picker("Repeat", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    fields
                }
                Section {
                    if let parsed {
                        LabeledContent("Runs", value: parsed.description)
                        if let next = parsed.nextRun(after: .now, calendar: .current) {
                            LabeledContent("Next", value: next.formatted(date: .abbreviated, time: .shortened))
                        }
                    } else {
                        Text("Five fields: minute, hour, day of month, month and day of week, such as 0 3 * * *.")
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Command") {
                    TextField("/path/to/script.sh", text: $command, axis: .vertical)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isDirty || saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton {
                        if isDirty { confirmCancel = true } else { dismiss() }
                    }
                    .disabled(saving)
                    .confirmationDialog("Discard your changes?", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await run() } }
                            .disabled(!canSave)
                    }
                }
            }
        }
    }

    @ViewBuilder private var fields: some View {
        switch mode {
        case .minutes:
            Stepper("Every \(every) minutes", value: $every, in: 1...59)
        case .hourly:
            Stepper("At minute \(minute)", value: $minute, in: 0...59)
        case .daily, .weekly, .monthly:
            if mode == .weekly {
                Picker("Day", selection: $weekday) {
                    ForEach(0..<7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0]).tag($0) }
                }
            }
            if mode == .monthly {
                Stepper("On day \(day)", value: $day, in: 1...31)
            }
            DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
        case .custom:
            TextField("0 3 * * *", text: $custom)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }

    /// The hour and minute as a date for the time picker.
    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            hour = parts.hour ?? 0
            minute = parts.minute ?? 0
        }
    }

    private func run() async {
        saving = true
        failure = nil
        if let message = await save(schedule, trimmedCommand) {
            failure = message
            saving = false
        } else {
            dismiss()
        }
    }

    struct Preset {
        var mode: Mode = .custom
        var every = 15, minute = 0, hour = 3, weekday = 1, day = 1
    }

    /// The preset a schedule fits, so editing a job opens on the right picker.
    static func preset(for schedule: String) -> Preset {
        let f = schedule.split(whereSeparator: \.isWhitespace).map(String.init)
        var preset = Preset()
        guard f.count == 5, f[3] == "*" else { return preset }
        if f[0].hasPrefix("*/"), let n = Int(f[0].dropFirst(2)), (1...59).contains(n), f[1] == "*", f[2] == "*", f[4] == "*" {
            preset.mode = .minutes
            preset.every = n
            return preset
        }
        guard let minute = Int(f[0]), (0...59).contains(minute) else { return preset }
        preset.minute = minute
        if f[1] == "*", f[2] == "*", f[4] == "*" {
            preset.mode = .hourly
            return preset
        }
        guard let hour = Int(f[1]), (0...23).contains(hour) else { return preset }
        preset.hour = hour
        switch (Int(f[2]), Int(f[4])) {
        case (nil, nil) where f[2] == "*" && f[4] == "*": preset.mode = .daily
        case let (nil, weekday?) where f[2] == "*" && (0...7).contains(weekday):
            preset.mode = .weekly
            preset.weekday = weekday % 7
        case let (day?, nil) where f[4] == "*" && (1...31).contains(day):
            preset.mode = .monthly
            preset.day = day
        default: break
        }
        return preset
    }
}
