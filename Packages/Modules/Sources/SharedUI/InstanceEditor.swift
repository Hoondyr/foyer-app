import Core
import SwiftUI

/// Adds or edits one server: name, address, API key, with a live connection test.
public struct InstanceEditor: View {
    public enum Mode: Identifiable {
        case add(ServiceKind)
        case edit(ServiceInstance, ServiceKind)

        public var id: String {
            switch self {
            case let .add(kind): "add-\(kind.id)"
            case let .edit(instance, _): instance.id.uuidString
            }
        }

        var kind: ServiceKind {
            switch self {
            case let .add(kind), let .edit(_, kind): kind
            }
        }

        var existing: ServiceInstance? {
            if case let .edit(instance, _) = self { instance } else { nil }
        }
    }

    private enum TestState: Equatable {
        case idle, testing, success(String), failure(String)
    }

    private let mode: Mode
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var name: String
    @State private var address: String
    @State private var apiKey = ""
    @State private var isEnabled: Bool
    @State private var revealKey = false
    @State private var fallbackAddress: String
    @State private var test: TestState = .idle
    @State private var fallbackTest: TestState = .idle
    /// What the automatic address check saw for each URL, so a failing switch can be explained.
    @State private var switchCheck: [String] = []
    /// Servers whose certificate wasn't trusted in the last test, as "host:port".
    @State private var untrustedHosts: [String] = []
    @State private var pinRevision = 0
    @State private var saveError: String?
    /// For an add-on kind (Bazarr): which server of each linked kind it serves.
    @State private var links: [String: UUID] = [:]
    @State private var linksReady = false
    /// For an `.emailPassword` kind (Beszel): sign in with a password, or paste an API key.
    @State private var usesPassword = true
    @State private var email = ""
    @State private var password = ""
    /// The password saved for this server, kept when the field is left empty.
    @State private var savedLogin: (email: String, password: String)?
    /// For an `.emailPassword` kind: whether the saved secret is a login (true) or an API key
    /// (false); nil when nothing was read.
    @State private var savedIsLogin: Bool?
    /// For an `.sshKey` kind (SSH): the username, and the card the host joins.
    @State private var username: String
    @State private var machinePick: MachinePick
    @State private var knownMachines: [MachineSummary] = []

    public init(mode: Mode) {
        self.mode = mode
        _name = State(initialValue: mode.existing?.name ?? mode.kind.displayName)
        let defaults = DefaultAddresses.load(from: .standard)
        let ssh = mode.kind.signIn == .sshKey
        let port = mode.kind.defaultPort ?? 22
        _address = State(initialValue: mode.existing.map { ssh ? SSHAddress.formAddress($0.baseURL, defaultPort: port) : $0.baseURL.absoluteString }
            ?? (ssh ? "" : DefaultAddresses.prefill(defaults.main, port: mode.kind.defaultPort)))
        _fallbackAddress = State(initialValue: mode.existing.map { existing in
            existing.fallbackURL.map { ssh ? SSHAddress.formAddress($0, defaultPort: port) : $0.absoluteString } ?? ""
        } ?? (ssh ? "" : DefaultAddresses.prefill(defaults.fallback, port: mode.kind.defaultPort)))
        _username = State(initialValue: mode.existing.flatMap { SSHAddress.parts(of: $0.baseURL)?.username } ?? "")
        _machinePick = State(initialValue: MachinePick(saved: mode.existing?.machine))
        _isEnabled = State(initialValue: mode.existing?.isEnabled ?? true)
    }

    private var isSSH: Bool { mode.kind.signIn == .sshKey }
    /// SSH hosts and kinds with `joinsMachine` (Tracearr) pick the machine card they join.
    private var picksMachine: Bool { isSSH || mode.kind.joinsMachine }

    private var normalizedURL: URL? {
        isSSH ? SSHAddress.url(address: address, username: username, defaultPort: mode.kind.defaultPort ?? 22)
            : try? ServerURL.normalize(address)
    }
    private var isEditing: Bool { mode.existing != nil }
    private var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Leaving the field empty keeps the saved secret only when it's the same kind of sign-in.
    private var keepsSavedSecret: Bool {
        isEditing && SavedSecret.canKeep(savedIsLogin: savedIsLogin, usesPassword: usesPassword)
    }

    /// What to save and test with: the API key, or a `LoginSecret` for an email sign-in.
    /// Empty when nothing new was typed (editing keeps the saved secret).
    private var enteredSecret: String {
        guard mode.kind.signIn == .emailPassword, usesPassword else { return trimmedKey }
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mail.isEmpty else { return "" }
        if !password.isEmpty { return LoginSecret.password(email: mail, password: password).encoded() }
        // A changed email with the saved password.
        if let savedLogin, savedLogin.email != mail {
            return LoginSecret.password(email: mail, password: savedLogin.password).encoded()
        }
        return ""
    }

    private var fallback: ServerURL.OptionalAddress {
        guard isSSH else { return ServerURL.optional(fallbackAddress) }
        guard !fallbackAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .none }
        // A missing username is the main address's problem, not the fallback's.
        return SSHAddress.url(address: fallbackAddress, username: username.isEmpty ? "-" : username, defaultPort: mode.kind.defaultPort ?? 22)
            .map { .valid($0) } ?? .invalid
    }

    private var canSave: Bool {
        normalizedURL != nil && fallback != .invalid && !name.trimmingCharacters(in: .whitespaces).isEmpty && (keepsSavedSecret || !enteredSecret.isEmpty)
    }

    private var addressPrompt: String {
        if isSSH { return "192.168.1.10" }
        return if let port = mode.kind.defaultPort { "http://192.168.1.10:\(port)" } else { "https://example.com" }
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Address", text: $address, prompt: Text(addressPrompt))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    if !address.isEmpty, normalizedURL == nil, !(isSSH && username.trimmingCharacters(in: .whitespaces).isEmpty) {
                        Text("That doesn't look like a valid address.").foregroundStyle(.red)
                    } else if isSSH, !address.isEmpty, username.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("Enter a username below.")
                    } else if isSSH {
                        Text("A host name or IP address, with :port when it isn't \(mode.kind.defaultPort ?? 22).")
                    } else if let normalizedURL, ServerURL.isExposed(normalizedURL) {
                        exposedWarning
                    } else {
                        Text("A LAN address like \(addressPrompt) or an HTTPS address with a path both work.")
                    }
                }

                Section {
                    TextField("Fallback Address (optional)", text: $fallbackAddress, prompt: Text(isSSH ? "nas.example.com" : "https://sonarr.example.com"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    if fallback == .invalid {
                        Text("That doesn't look like a valid address.").foregroundStyle(.red)
                    } else if let fallbackURLValue, ServerURL.isExposed(fallbackURLValue) {
                        exposedWarning
                    } else {
                        Text("Used when the address above doesn't answer, for example a VPN or reverse-proxy address.")
                    }
                }

                if mode.kind.signIn == .emailPassword {
                    signInSection
                }
                if isSSH {
                    sshSections
                }
                if mode.kind.signIn == .apiKey || !usesPassword {
                    apiKeySection
                }
                if picksMachine {
                    machineSection
                }

                if !mode.kind.links.isEmpty {
                    linkSection
                }

                if let extra = environment.registry.module(for: mode.kind.id)?.serverSettings() {
                    extra
                }

                Section {
                    Button {
                        Task { await runTest() }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Test Connection")
                                Spacer()
                                if case .valid = fallback { EmptyView() } else { statusView(test) }
                            }
                            if case .valid = fallback {
                                HStack { Text("Address").foregroundStyle(.secondary); Spacer(); statusView(test) }
                                    .font(.callout)
                                HStack { Text("Fallback").foregroundStyle(.secondary); Spacer(); statusView(fallbackTest) }
                                    .font(.callout)
                            }
                        }
                    }
                    .disabled(normalizedURL == nil || test == .testing || (enteredSecret.isEmpty && !keepsSavedSecret))
                    if isEditing {
                        Toggle("Enabled", isOn: $isEnabled)
                    }
                } footer: {
                    if !switchCheck.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatic switching check")
                            ForEach(switchCheck, id: \.self) { Text($0) }
                        }
                        .textSelection(.enabled)
                    }
                }

                certificateSections

                if let existing = mode.existing {
                    webSections(existing)
                }
            }
            .navigationTitle(isEditing ? name : "Add \(mode.kind.displayName)")
            .feedbackBanner()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .onChange(of: address) { test = .idle }
            .onChange(of: username) { test = .idle; fallbackTest = .idle }
            .onChange(of: fallbackAddress) { fallbackTest = .idle; switchCheck = [] }
            .onChange(of: apiKey) { test = .idle; fallbackTest = .idle }
            .onChange(of: email) { test = .idle; fallbackTest = .idle }
            .onChange(of: password) { test = .idle; fallbackTest = .idle }
            .onChange(of: usesPassword) { test = .idle; fallbackTest = .idle }
            .onAppear {
                guard !linksReady else { return }
                linksReady = true
                if mode.kind.signIn == .emailPassword, let existing = mode.existing,
                   let saved = try? environment.instances.apiKey(for: existing.id) {
                    switch LoginSecret.decode(saved) {
                    case let .password(mail, pass):
                        usesPassword = true
                        email = mail
                        savedLogin = (mail, pass)
                        savedIsLogin = true
                    case .token:
                        usesPassword = false
                        savedIsLogin = false
                    }
                }
                if isSSH, let existing = mode.existing, let saved = try? environment.instances.apiKey(for: existing.id) {
                    apiKey = saved
                }
                links = mode.existing.map { $0.links ?? [:] }
                    ?? InstanceLinks.defaults(for: mode.kind, among: environment.instances.instances)
            }
        }
    }

    /// Under a plain http address that isn't a home or VPN one.
    private var exposedWarning: some View {
        Label("This address isn't encrypted, so others on the way can read your \(mode.kind.signIn == .emailPassword && usesPassword ? "password" : "API key"). Use https or a VPN address. You can ignore this if the name only works at home.",
              systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
    }

    /// Username, the key (from the SSH module) and the Machine picker.
    @ViewBuilder private var sshSections: some View {
        Section {
            TextField("Username", text: $username, prompt: Text("root"))
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        if let keySection = environment.registry.module(for: mode.kind.id)?.signInSection(secret: $apiKey) {
            keySection
        }
    }

    /// The Machine picker: the card on Home this server's tiles join.
    @ViewBuilder private var machineSection: some View {
        Section {
            Picker("Machine", selection: $machinePick) {
                Text(automaticMachineName.map { "Automatic (\($0))" } ?? "Automatic").tag(MachinePick.automatic)
                Text("None").tag(MachinePick.none)
                if case let .machine(id) = machinePick, !knownMachines.contains(where: { $0.id == id }) {
                    Text("Saved Machine").tag(machinePick)
                }
                ForEach(knownMachines) { machine in
                    Text(knownMachines.count(where: { $0.name == machine.name }) > 1 ? "\(machine.name) (\(machine.serverName))" : machine.name)
                        .tag(MachinePick.machine(machine.id))
                }
            }
        } footer: {
            Text(isSSH
                ? "The machine card on Home that gets this host's Terminal. Automatic picks the machine with the same address."
                : "The machine card on Home that shows this server's tiles. Automatic picks the machine with the same address.")
        }
        .task { await loadMachines() }
    }

    /// The machine Automatic would pick now: the first with this address's host.
    private var automaticMachineName: String? {
        let role: MachineRole = isSSH ? .ssh : .media
        guard let host = normalizedURL.flatMap({ isSSH ? SSHAddress.parts(of: $0)?.host : $0.host() }) else { return nil }
        let match = MachineMerge.merge(knownMachines + [MachineSummary(
            id: MachineID(server: UUID(), key: "picked"), name: "", host: host, status: .unknown, kindID: mode.kind.id, serverName: "", role: role
        )], links: MachineLinks())
        return match.first { $0.joined.contains { $0.role == role } }?.name
    }

    /// Machines from the other machine servers (Beszel, Portainer), for the Machine picker.
    private func loadMachines() async {
        let sources = environment.machineSources().filter { $0.instance.kindID != mode.kind.id }
        var found: [MachineSummary] = []
        for (_, source) in sources {
            if let machines = try? await source.machines() { found += machines }
        }
        knownMachines = found.filter { $0.role != .ssh && $0.role != .media }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @ViewBuilder private var apiKeySection: some View {
        Section {
            HStack {
                Group {
                    if revealKey {
                        TextField("API Key", text: $apiKey)
                    } else {
                        SecureField("API Key", text: $apiKey)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .fontDesign(.monospaced)
                Button(revealKey ? "Hide" : "Show", systemImage: revealKey ? "eye.slash" : "eye") {
                    revealKey.toggle()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        } footer: {
            if keepsSavedSecret {
                Text("Leave empty to keep the saved key. Keys are stored in the Keychain.")
            } else if mode.kind.signIn == .emailPassword {
                Text("Create one in \(mode.kind.displayName) under Settings → API Keys, on versions that have them. Keys are stored in the Keychain.")
            } else {
                Text("Find it in \(mode.kind.displayName) under Settings → General. Keys are stored in the Keychain.")
            }
        }
    }

    /// Email and password, or a switch to an API key (Beszel).
    @ViewBuilder private var signInSection: some View {
        Section {
            Picker("Sign In With", selection: $usesPassword) {
                Text("Password").tag(true)
                Text("API Key").tag(false)
            }
            .pickerStyle(.segmented)
            if usesPassword {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.password)
            }
        } footer: {
            if usesPassword {
                Text(savedLogin != nil && keepsSavedSecret
                     ? "Leave the password empty to keep the saved one. It's stored in the Keychain and only sent to sign in."
                     : "Your \(mode.kind.displayName) login. The password is stored in the Keychain and only sent to sign in.")
            }
        }
    }

    /// One picker per linked kind: "Sonarr Server", "Radarr Server", each with None.
    @ViewBuilder private var linkSection: some View {
        Section {
            ForEach(mode.kind.links, id: \.self) { kindID in
                let kindName = environment.registry.module(for: kindID)?.kind.displayName ?? kindID.capitalized
                Picker("\(kindName) Server", selection: Binding(get: { links[kindID] }, set: { links[kindID] = $0 })) {
                    Text("None").tag(UUID?.none)
                    ForEach(environment.instances.instances(ofKind: kindID)) { server in
                        Text(server.name).tag(UUID?.some(server.id))
                    }
                }
            }
        } header: {
            Text("Linked Servers")
        } footer: {
            Text("\(mode.kind.displayName) shows its parts on these servers' screens.")
        }
    }

    /// The web UI sections the app leaves to it, at the address that works right now.
    @ViewBuilder private func webSections(_ instance: ServiceInstance) -> some View {
        let base = environment.activeRoutes[instance.id] ?? instance.baseURL
        if !mode.kind.webLinks.isEmpty {
            Section("More in the Web UI") {
                ForEach(mode.kind.webLinks, id: \.self) { link in
                    Button(link.title, systemImage: link.systemImage) { openURL(link.url(base: base)) }
                }
            }
        }
    }

    @ViewBuilder private func statusView(_ test: TestState) -> some View {
        switch test {
        case .idle:
            EmptyView()
        case .testing:
            ProgressView()
        case let .success(version):
            Label("Connected · v\(version)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
        case let .failure(message):
            Label(message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .font(.callout)
                .lineLimit(2)
        }
    }

    /// Hosts from the last test whose certificate wasn't trusted, plus this server's pinned ones.
    private var certificateHosts: [String] {
        _ = pinRevision
        let addresses = [normalizedURL, fallbackURLValue].compactMap { $0.flatMap(CertificatePins.hostKey(for:)) }
        let pinned = addresses.filter { CertificateTrustStore.shared.pin(for: $0) != nil }
        return Array(Set(untrustedHosts + pinned)).sorted()
    }

    private var fallbackURLValue: URL? {
        if case let .valid(value) = fallback { value } else { nil }
    }

    @ViewBuilder private var certificateSections: some View {
        ForEach(certificateHosts, id: \.self) { host in
            let store = CertificateTrustStore.shared
            let pinned = store.pin(for: host)
            let seen = store.seen(for: host)
            Section {
                if let seen, seen != pinned {
                    fingerprintRow(seen)
                    Button("Trust This Certificate", systemImage: "checkmark.shield") {
                        store.trust(seen, for: host)
                        pinRevision += 1
                        Task { await runTest() }
                    }
                } else if let pinned {
                    fingerprintRow(pinned)
                    Button("Forget This Certificate", systemImage: "xmark.shield", role: .destructive) {
                        store.forget(host)
                        untrustedHosts.removeAll { $0 == host }
                        pinRevision += 1
                    }
                } else {
                    Text("The server didn't show a certificate. Test again.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Certificate for \(host)")
            } footer: {
                if let pinned, let seen, seen != pinned {
                    Label("This server's certificate changed since you trusted it. Only trust the new one if you changed it yourself.", systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                } else if pinned == nil {
                    Text("This server uses a certificate your iPhone doesn't know, such as the one Portainer makes for itself. Trust it only if this is your own server.")
                } else {
                    Text("Foyer trusts this certificate for this address. A different certificate will be refused.")
                }
            }
        }
    }

    private func fingerprintRow(_ fingerprint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SHA-256 Fingerprint").font(.subheadline)
            Text(fingerprint)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func runTest() async {
        guard let url = normalizedURL, let module = environment.registry.module(for: mode.kind.id) else { return }
        let key: String
        if !enteredSecret.isEmpty {
            key = enteredSecret
        } else if keepsSavedSecret, let existing = mode.existing, let saved = try? environment.instances.apiKey(for: existing.id) {
            key = saved
        } else {
            test = .failure(APIError.missingAPIKey.userMessage)
            return
        }
        test = .testing
        if case let .valid(fallbackURL) = fallback {
            fallbackTest = .testing
            switchCheck = []
            // First, the same /ping check with the same time limits the app uses to pick an
            // address, before the full test warms up the connection.
            let prober = HTTPProber()
            let rule = mode.kind.probe
            async let home = prober.check(url, rule: rule, timeout: .seconds(2))
            async let away = prober.check(fallbackURL, rule: rule, timeout: .seconds(8))
            let (homeResult, awayResult) = await (home, away)
            switchCheck = ["Address: \(homeResult.detail)", "Fallback: \(awayResult.detail)"]
            let (homeTest, homeHost) = await Self.check(url, key: key, module: module, context: environment.context)
            let (awayTest, awayHost) = await Self.check(fallbackURL, key: key, module: module, context: environment.context)
            test = homeTest
            fallbackTest = awayTest
            untrustedHosts = [homeHost, awayHost].compactMap(\.self)
        } else {
            switchCheck = []
            fallbackTest = .idle
            let (homeTest, homeHost) = await Self.check(url, key: key, module: module, context: environment.context)
            test = homeTest
            untrustedHosts = [homeHost].compactMap(\.self)
        }
    }

    /// The result, plus the "host:port" when the server's certificate wasn't trusted.
    private static func check(_ url: URL, key: String, module: any ServiceModule, context: ServiceContext) async -> (TestState, String?) {
        do {
            return (.success(try await module.testConnection(baseURL: url, apiKey: key, context: context)), nil)
        } catch {
            if case let .untrustedCertificate(host) = error, !host.isEmpty { return (.failure(error.detailedMessage), host) }
            return (.failure(error.detailedMessage), nil)
        }
    }

    private func save() {
        guard let url = normalizedURL else { return }
        let fallbackURL: URL? = if case let .valid(value) = fallback { value } else { nil }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        do {
            if var instance = mode.existing {
                instance.name = trimmedName
                instance.baseURL = url
                instance.fallbackURL = fallbackURL
                instance.isEnabled = isEnabled
                if !mode.kind.links.isEmpty { instance.links = links }
                if picksMachine { instance.machine = machinePick.saved }
                try environment.instances.update(instance, apiKey: enteredSecret.isEmpty ? nil : enteredSecret)
            } else {
                let instance = ServiceInstance(
                    kindID: mode.kind.id, name: trimmedName, baseURL: url, fallbackURL: fallbackURL,
                    links: mode.kind.links.isEmpty ? nil : links, machine: picksMachine ? machinePick.saved : nil
                )
                try environment.instances.add(instance, apiKey: enteredSecret)
            }
            dismiss()
        } catch {
            saveError = mode.kind.signIn == .emailPassword && usesPassword
                ? "The login couldn't be saved to the Keychain."
                : isSSH ? "The server couldn't be saved." : "The API key couldn't be saved to the Keychain."
        }
    }
}

/// Whether an edited server may keep its saved secret when nothing new is typed. A server that
/// switches between a login and an API key (Beszel) must get the new one, or the old secret would
/// quietly stay.
enum SavedSecret {
    static func canKeep(savedIsLogin: Bool?, usesPassword: Bool) -> Bool {
        guard let savedIsLogin else { return true }
        return savedIsLogin == usesPassword
    }
}
