import Core
import Foundation
import Testing
@testable import PortainerCore

func frame(_ stream: UInt8, _ text: String) -> Data {
    let payload = [UInt8](text.utf8)
    let length = UInt32(payload.count)
    return Data([stream, 0, 0, 0, UInt8(length >> 24), UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)] + payload)
}

@Suite struct DockerLogsTests {
    @Test func demultiplexesStdoutAndStderr() {
        let data = frame(1, "2026-12-13T10:00:01.000000000Z started\n") + frame(2, "2026-12-13T10:00:02.000000000Z warning: low disk\n")
        let lines = DockerLogs.lines(from: data)
        #expect(lines == [
            LogLine(time: "2026-12-13T10:00:01.000000000Z", text: "started", stream: .stdout),
            LogLine(time: "2026-12-13T10:00:02.000000000Z", text: "warning: low disk", stream: .stderr),
        ])
    }

    @Test func lineSplitAcrossFramesIsJoined() {
        let data = frame(1, "2026-12-13T10:00:01.000000000Z hel") + frame(1, "lo\nsecond\n")
        #expect(DockerLogs.lines(from: data).map(\.text) == ["hello", "second"])
    }

    @Test func rawTTYBodyIsText() {
        let data = Data("2026-12-13T10:00:01.000000000Z one\r\ntwo\n".utf8)
        let lines = DockerLogs.lines(from: data)
        #expect(lines.map(\.text) == ["one", "two"])
        #expect(lines.first?.time == "2026-12-13T10:00:01.000000000Z")
        #expect(lines.last?.time == nil)
    }

    @Test func invalidUTF8KeepsLaterLines() {
        var data = Data("bad ".utf8)
        data.append(contentsOf: [0xFF, 0xFE])
        data.append(Data("\nnext\n".utf8))
        let lines = DockerLogs.lines(from: data)
        #expect(lines.count == 2)
        #expect(lines.last?.text == "next")
    }

    @Test func truncatedFrameKeepsWhatArrived() {
        let whole = frame(1, "first\n") + frame(1, "second line\n")
        let cut = whole.prefix(whole.count - 4)
        #expect(DockerLogs.lines(from: cut).map(\.text) == ["first", "second l"])
    }

    @Test func timesOrderExactly() throws {
        let a = try #require(DockerLogs.instant("2026-12-13T10:00:01.000000002Z"))
        let b = try #require(DockerLogs.instant("2026-12-13T10:00:01.000000010Z"))
        #expect(a.seconds == b.seconds)
        #expect(a.nanoseconds == 2)
        #expect(b.nanoseconds == 10)
        #expect(DockerLogs.unixTime("2026-12-13T10:00:01.5Z")?.hasSuffix(".500000000") == true)
    }
}

@Suite struct ContainerStatsTests {
    func sample(_ json: String) throws -> StatsSample { try StatsSample.decode(Data(json.utf8)) }

    @Test func cpuPercentFromDeltas() throws {
        let stats = try sample(#"{"cpu_stats":{"cpu_usage":{"total_usage":2000000000},"system_cpu_usage":110000000000,"online_cpus":4},"precpu_stats":{"cpu_usage":{"total_usage":1000000000},"system_cpu_usage":100000000000}}"#)
        #expect(stats.cpuPercent == 40)
    }

    @Test func memoryExcludesInactiveFileOrCache() throws {
        let v2 = try sample(#"{"memory_stats":{"usage":500,"limit":1000,"stats":{"inactive_file":100}}}"#)
        #expect(v2.memoryUsed == 400)
        #expect(v2.memoryLimit == 1000)
        let v1 = try sample(#"{"memory_stats":{"usage":500,"limit":1000,"stats":{"cache":50}}}"#)
        #expect(v1.memoryUsed == 450)
    }

    @Test func networkTotalsAndRatesPerSecond() throws {
        let first = try sample(#"{"read":"2026-12-13T10:00:00.000000000Z","networks":{"eth0":{"rx_bytes":1000,"tx_bytes":500},"eth1":{"rx_bytes":24,"tx_bytes":12}}}"#)
        #expect(first.networkReceived == 1024)
        let second = try sample(#"{"read":"2026-12-13T10:00:05.000000000Z","networks":{"eth0":{"rx_bytes":6000,"tx_bytes":1500},"eth1":{"rx_bytes":24,"tx_bytes":12}}}"#)
        let rates = StatsSample.rates(from: first, to: second)
        #expect(rates.received == 1000)
        #expect(rates.sent == 200)
    }
}
