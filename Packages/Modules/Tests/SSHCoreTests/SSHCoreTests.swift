import Core
import Foundation
import Testing
@testable import SSHCore

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "SSHCoreTests.\(UUID().uuidString)")!
}

@Suite struct SSHKeyStoreTests {
    @Test func addKeepsPrivateKeyInSecrets() throws {
        let defaults = freshDefaults()
        let secrets = InMemorySecretStore()
        let store = SSHKeyStore(defaults: defaults, secrets: secrets)
        let record = SSHKeyRecord(name: "Laptop", kind: .ed25519, publicKey: "ssh-ed25519 AAAA foyer")
        try store.add(record, privateKey: "-----BEGIN OPENSSH PRIVATE KEY-----\nabc", passphrase: "pw")
        #expect(store.keys() == [record])
        #expect(store.privateKey(for: record.id) == SSHPrivateKey(pem: "-----BEGIN OPENSSH PRIVATE KEY-----\nabc", passphrase: "pw"))
        #expect(try secrets.secret(for: "ssh.key.\(record.id.uuidString)") != nil)
        let saved = String(decoding: defaults.data(forKey: "ssh.keys") ?? Data(), as: UTF8.self)
        #expect(!saved.contains("BEGIN OPENSSH"))
        #expect(!saved.contains("pw"))
    }

    @Test func unreadableKeyKeepsTheRestAndSurvivesSaving() throws {
        let defaults = freshDefaults()
        let good = SSHKeyRecord(name: "Good", kind: .ed25519, publicKey: "ssh-ed25519 AAAA foyer", created: Date(timeIntervalSinceReferenceDate: 1000))
        let entry = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        defaults.set(Data("[{\"id\":\"odd\"},\(entry)]".utf8), forKey: "ssh.keys")
        let store = SSHKeyStore(defaults: defaults, secrets: InMemorySecretStore())
        #expect(store.keys() == [good])
        try store.rename(good.id, to: "Renamed")
        #expect(store.keys().map(\.name) == ["Renamed"])
        let raw = String(decoding: try #require(defaults.data(forKey: "ssh.keys")), as: UTF8.self)
        #expect(raw.contains("\"odd\""))
    }

    @Test func removeDeletesSecrets() throws {
        let secrets = InMemorySecretStore()
        let store = SSHKeyStore(defaults: freshDefaults(), secrets: secrets)
        let record = SSHKeyRecord(name: "Laptop", kind: .rsa, publicKey: "ssh-rsa AAAA foyer")
        try store.add(record, privateKey: "pem", passphrase: "pw")
        try store.remove(record.id)
        #expect(store.keys().isEmpty)
        #expect(store.privateKey(for: record.id) == nil)
        #expect(try secrets.secret(for: "ssh.passphrase.\(record.id.uuidString)") == nil)
    }
}

@Suite struct HostKeyTrustTests {
    @Test func firstConnectIsUnknown() {
        #expect(HostKeyTrust(defaults: freshDefaults()).check(host: "nas", port: 22, fingerprint: "SHA256:a") == .unknown)
    }

    @Test func acceptedIsTrusted() {
        let trust = HostKeyTrust(defaults: freshDefaults())
        trust.accept(host: "nas", port: 22, fingerprint: "SHA256:a")
        #expect(trust.check(host: "NAS", port: 22, fingerprint: "SHA256:a") == .trusted)
        #expect(trust.check(host: "nas", port: 2222, fingerprint: "SHA256:a") == .unknown)
    }

    @Test func changedKeyIsRefused() {
        let trust = HostKeyTrust(defaults: freshDefaults())
        trust.accept(host: "nas", port: 22, fingerprint: "SHA256:a")
        #expect(trust.check(host: "nas", port: 22, fingerprint: "SHA256:b") == .changed(old: "SHA256:a"))
        trust.accept(host: "nas", port: 22, fingerprint: "SHA256:b")
        #expect(trust.check(host: "nas", port: 22, fingerprint: "SHA256:b") == .trusted)
    }
}

@Suite struct InstallCommandTests {
    @Test func idempotentAndCreatesFolder() {
        let command = InstallCommand.make(publicKey: "ssh-ed25519 AAAA foyer\n")
        #expect(command.hasPrefix("mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"))
        #expect(command.contains("grep -qxF 'ssh-ed25519 AAAA foyer' ~/.ssh/authorized_keys || echo 'ssh-ed25519 AAAA foyer' >> ~/.ssh/authorized_keys"))
    }

    @Test func addsAMissingNewlineFirst() throws {
        let command = InstallCommand.make(publicKey: "ssh-ed25519 AAAA foyer")
        let guardRange = try #require(command.range(of: #"[ -z "$(tail -c1 ~/.ssh/authorized_keys)" ] || echo >> ~/.ssh/authorized_keys"#))
        let grepRange = try #require(command.range(of: "grep -qxF"))
        #expect(guardRange.lowerBound < grepRange.lowerBound)
    }

    @Test func quotesTheKey() {
        let command = InstallCommand.make(publicKey: "ssh-ed25519 AAAA it's me")
        #expect(command.contains("'ssh-ed25519 AAAA it'\\''s me'"))
        #expect(!command.contains("it's"))
    }
}

@Suite struct KeyBarTests {
    @Test func arrowsSendEscapeSequences() {
        #expect(KeyBar.bytes(for: .up) == [0x1B, 0x5B, 0x41])
        #expect(KeyBar.bytes(for: .down) == [0x1B, 0x5B, 0x42])
        #expect(KeyBar.bytes(for: .right) == [0x1B, 0x5B, 0x43])
        #expect(KeyBar.bytes(for: .left) == [0x1B, 0x5B, 0x44])
        #expect(KeyBar.bytes(for: .esc) == [0x1B])
        #expect(KeyBar.bytes(for: .tab) == [0x09])
    }

    @Test func arrowsFollowApplicationCursorMode() {
        #expect(KeyBar.bytes(for: .up, applicationCursor: true) == [0x1B, 0x4F, 0x41])
        #expect(KeyBar.bytes(for: .left, applicationCursor: true) == [0x1B, 0x4F, 0x44])
        #expect(KeyBar.bytes(for: .tab, applicationCursor: true) == [0x09])
        var state = KeyBarState()
        #expect(state.press(.down, applicationCursor: true) == [0x1B, 0x4F, 0x42])
        #expect(state.press(.down) == [0x1B, 0x5B, 0x42])
    }

    @Test func ctrlAppliesOnce() {
        var state = KeyBarState()
        #expect(state.press(.ctrl).isEmpty)
        #expect(state.ctrl)
        #expect(state.apply(Array("c".utf8)) == [0x03])
        #expect(!state.ctrl)
        #expect(state.apply(Array("c".utf8)) == Array("c".utf8))
    }

    @Test func ctrlLetterIsControlByte() {
        var state = KeyBarState()
        _ = state.press(.ctrl)
        #expect(state.apply(Array("D".utf8)) == [0x04])
        _ = state.press(.ctrl)
        #expect(state.apply(Array("[".utf8)) == [0x1B])
        _ = state.press(.ctrl)
        _ = state.press(.ctrl)
        #expect(state.apply(Array("z".utf8)) == Array("z".utf8))
    }
}

@MainActor
@Suite struct SessionListTests {
    @Test func openAndClose() {
        let list = SessionList()
        let a = list.open(title: "nas", host: "nas.local")
        let b = list.open(title: "pi", host: "pi.local")
        #expect(list.count == 2)
        #expect(list.sessions.first?.state == .connecting)
        list.close(a)
        #expect(list.sessions.map(\.id) == [b])
    }

    @Test func backgroundMarksDisconnected() {
        let list = SessionList()
        let a = list.open(title: "nas", host: "nas.local")
        let b = list.open(title: "pi", host: "pi.local")
        list.setState(.connected, for: a)
        list.setState(.disconnected("Host closed the connection"), for: b)
        list.markAllDisconnected()
        #expect(list.sessions.map(\.state) == [.disconnected(nil), .disconnected("Host closed the connection")])
    }

    @Test func liveSessionsComeBackAfterBackground() {
        let list = SessionList()
        let a = list.open(title: "nas", host: "nas.local")
        let b = list.open(title: "pi", host: "pi.local")
        let c = list.open(title: "vm", host: "vm.local")
        list.setState(.connected, for: a)
        list.setState(.disconnected("Host closed the connection"), for: c)
        let live = list.live()
        #expect(live == [a, b])
        list.markAllDisconnected()
        #expect(list.toReconnect(live) == [a, b])
        list.setState(.connecting, for: a)
        list.close(b)
        #expect(list.toReconnect(live).isEmpty)
    }

    @Test func countsSessionsPerPlace() {
        let list = SessionList()
        list.open(title: "nas", host: "nas.local", key: "ssh.1")
        list.open(title: "nas", host: "nas.local", key: "ssh.1")
        list.open(title: "pi", host: "pi.local", key: "ssh.2")
        #expect(list.count(forKey: "ssh.1") == 2)
        #expect(list.count(forKey: "ssh.2") == 1)
        #expect(list.count(forKey: "ssh.3") == 0)
    }

    @Test func sessionOnScreenIsNotCounted() {
        let list = SessionList()
        let a = list.open(title: "nas", host: "nas.local", key: "ssh.1")
        list.open(title: "nas", host: "nas.local", key: "ssh.1")
        #expect(list.count(forKey: "ssh.1", excluding: a) == 1)
        #expect(list.count(forKey: "ssh.1", excluding: nil) == 2)
    }

    @Test func idsForOnePlace() {
        let list = SessionList()
        let a = list.open(title: "nas", host: "nas.local", key: "ssh.1")
        list.open(title: "pi", host: "pi.local", key: "ssh.2")
        let c = list.open(title: "nas", host: "nas.local", key: "ssh.1")
        #expect(list.ids(forKey: "ssh.1") == [a, c])
        #expect(list.ids(forKey: "ssh.3").isEmpty)
    }
}

@Suite struct OpenSSHKeyFormatTests {
    static let seed = (0..<32).map { UInt8($0) }
    static let publicKey: [UInt8] = Array(hexBytes: "03a107bff3ce10be1d70dd18e74bc09967e4d6309ba50d5f1ddc8664125531b8")
    /// Written by Python's `cryptography` for the same key (checkint 0x19c7827d, no comment).
    static let reference = """
    -----BEGIN OPENSSH PRIVATE KEY-----
    b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtz
    c2gtZWQyNTUxOQAAACADoQe/884Qvh1w3RjnS8CZZ+TWMJulDV8d3IZkElUxuAAA
    AIgZx4J9GceCfQAAAAtzc2gtZWQyNTUxOQAAACADoQe/884Qvh1w3RjnS8CZZ+TW
    MJulDV8d3IZkElUxuAAAAEAAAQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0e
    HwOhB7/zzhC+HXDdGOdLwJln5NYwm6UNXx3chmQSVTG4AAAAAAECAwQF
    -----END OPENSSH PRIVATE KEY-----
    """

    static func key(comment: String) -> String {
        OpenSSHKeyFormat.ed25519(privateKey: seed, publicKey: publicKey, comment: comment, checkInt: 0x19c7_827d)
    }

    /// The private section's bytes, read the way OpenSSH reads them.
    static func section(of pem: String) -> [UInt8]? {
        guard let payload = OpenSSHKeyFormat.payload(of: pem) else { return nil }
        var offset = OpenSSHKeyFormat.magic.count
        for _ in 0..<3 { _ = OpenSSHKeyFormat.readString(payload, &offset) }
        _ = OpenSSHKeyFormat.readInt(payload, &offset)
        _ = OpenSSHKeyFormat.readString(payload, &offset)
        return OpenSSHKeyFormat.readString(payload, &offset)
    }

    /// A key with the fault Citadel's writer has: a whole block of padding added to a full section.
    static func faulty(comment: String) -> String {
        var payload = OpenSSHKeyFormat.payload(of: key(comment: comment))!
        let length = UInt32(section(of: key(comment: comment))!.count + 8)
        payload += (1...8).map { UInt8($0) }
        payload.replaceSubrange(payload.count - Int(length) - 4..<payload.count - Int(length), with: OpenSSHKeyFormat.bigEndian(length))
        return OpenSSHKeyFormat.armor(payload)
    }

    @Test func matchesOpenSSHLayout() {
        #expect(OpenSSHKeyFormat.payload(of: Self.key(comment: "")) == OpenSSHKeyFormat.payload(of: Self.reference))
    }

    @Test func fullSectionGetsNoPadding() throws {
        let section = try #require(Self.section(of: Self.key(comment: "foyer")))
        #expect(section.count == 136)
        #expect(section.count % 8 == 0)
    }

    @Test func wrapsLikeOpenSSH() {
        let lines = Self.key(comment: "foyer").split(separator: "\n")
        #expect(lines.first == "-----BEGIN OPENSSH PRIVATE KEY-----")
        #expect(lines.last == "-----END OPENSSH PRIVATE KEY-----")
        #expect(lines.dropFirst().dropLast().allSatisfy { $0.count <= 70 })
    }

    @Test func repairsAFullBlockOfPadding() {
        let broken = Self.faulty(comment: "foyer")
        #expect(Self.section(of: broken)?.count == 144)
        #expect(OpenSSHKeyFormat.repairingPadding(broken) == Self.key(comment: "foyer"))
    }

    @Test func leavesGoodKeysAlone() {
        #expect(OpenSSHKeyFormat.repairingPadding(Self.key(comment: "foyer")) == nil)
        #expect(OpenSSHKeyFormat.repairingPadding(Self.reference) == nil)
        #expect(OpenSSHKeyFormat.repairingPadding("not a key") == nil)
    }
}

private extension Array where Element == UInt8 {
    init(hexBytes hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self = bytes
    }
}

@Suite struct LiveStatsTests {
    static let output = """
    cpu  1000 50 400 8000 500 0 50 0 0 0
    MemTotal:       16000000 kB
    MemAvailable:    4000000 kB
    45000
    66000
    """

    @Test func parsesAllThree() throws {
        let sample = try #require(LiveStats.parse(Self.output))
        #expect(sample.cpuTotal == 10000)
        #expect(sample.cpuIdle == 8500)
        #expect(sample.memory == 75)
        #expect(sample.temperature == 66)
    }

    @Test func cpuNeedsTwoSamples() throws {
        let first = try #require(LiveStats.parse(Self.output))
        #expect(LiveStats.reading(previous: nil, current: first).cpu == nil)
        #expect(LiveStats.reading(previous: nil, current: first).memory == 75)
        let second = try #require(LiveStats.parse("cpu  1600 50 600 8300 500 0 50 0 0 0\nMemTotal: 100 kB\nMemAvailable: 50 kB"))
        // 1100 more ticks, 300 of them idle: 72.7% busy.
        let cpu = try #require(LiveStats.reading(previous: first, current: second).cpu)
        #expect(abs(cpu - 800.0 / 11) < 0.01)
    }

    @Test func noThermalZonesMeansNoTemperature() throws {
        let sample = try #require(LiveStats.parse("cpu  1 2 3 4 5 6 7 8\nMemTotal: 100 kB\nMemAvailable: 25 kB"))
        #expect(sample.temperature == nil)
        #expect(sample.memory == 75)
    }

    @Test func ignoresBogusZones() throws {
        let sample = try #require(LiveStats.parse("cpu  1 2 3 4 5 6 7 8\n-40000\n0\n200000\n38500"))
        #expect(sample.temperature == 38.5)
        #expect(sample.memory == nil)
    }
}

private actor Count {
    var value = 0
    func next() -> Int { value += 1; return value }
}

private struct Refused: Error {}
private struct Dropped: Error {}

@Suite struct LiveLoopTests {
    @Test func hangingReadTimesOut() async {
        let clock = ContinuousClock()
        let start = clock.now
        await #expect(throws: LiveTimeout.self) {
            try await LiveLoop.withTimeout(.milliseconds(100)) {
                try await Task.sleep(for: .seconds(3600))
                return 1
            }
        }
        // A loose bound: a busy CI machine has taken 7 to 20 seconds to wake the 100 ms timer,
        // and anything well under the hour-long read still proves the timeout cut it short.
        #expect(clock.now - start < .seconds(120))
    }

    @Test func fastReadPassesThrough() async throws {
        let value = try await LiveLoop.withTimeout(.seconds(5)) { 7 }
        #expect(value == 7)
    }

    @Test func refusedLoginStopsRetrying() async {
        let tries = Count()
        await LiveLoop.run(retry: .milliseconds(1), isFatal: { $0 is Refused }, failed: {}) {
            _ = await tries.next()
            throw Refused()
        }
        #expect(await tries.value == 1)
    }

    @Test func droppedConnectionRetries() async {
        let tries = Count()
        await LiveLoop.run(retry: .milliseconds(1), isFatal: { $0 is Refused }, failed: {}) {
            let n = await tries.next()
            if n < 3 { throw Dropped() }
            throw Refused()
        }
        #expect(await tries.value == 3)
    }
}
