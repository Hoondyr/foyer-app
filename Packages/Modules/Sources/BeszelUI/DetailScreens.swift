import BeszelCore
import SwiftUI

// Detail screens for each part Beszel reports. Each reads the machine's model, so they follow
// the range picked on the machine screen and refresh with it.

private struct ValueRow: View {
    let title: String
    let value: String?

    var body: some View {
        if let value {
            LabeledContent(title) { Text(value).monospacedDigit() }
        }
    }
}

private func percentOf(_ used: Double?, _ total: Double?) -> Double? {
    guard let used, let total, total > 0 else { return nil }
    return used / total * 100
}

struct CPUDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        let cpu = model.deviceDetails.cpu
        let records = model.stats.value ?? []
        List {
            Section {
                MetricChart(title: "Usage", points: ChartSeries.cpu(records), unit: .percent, maxPercent: true)
                    .listRowInsets(EdgeInsets())
                ValueRow(title: "Usage", value: cpu.usage.map(BeszelFormat.percent))
                ValueRow(title: "Model", value: cpu.model)
                ValueRow(title: "Cores", value: cpu.cores.map(String.init))
                ValueRow(title: "Threads", value: cpu.threads.map(String.init))
                if cpu.loadAverage.count == 3 {
                    ValueRow(title: "Load Average", value: cpu.loadAverage.map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: "  "))
                }
            }
            if !cpu.breakdown.isEmpty {
                Section("Time Spent") {
                    ForEach(cpu.breakdown) { ValueRow(title: $0.name, value: BeszelFormat.percent($0.value)) }
                }
            }
            if !cpu.perCore.isEmpty {
                Section("Cores") {
                    MetricChart(title: "Per Core", points: ChartSeries.cores(records), unit: .percent, maxPercent: true)
                        .listRowInsets(EdgeInsets())
                    ForEach(Array(cpu.perCore.enumerated()), id: \.offset) { index, value in
                        HStack {
                            Text("Core \(index)").frame(width: 70, alignment: .leading)
                            ProgressView(value: min(value, 100), total: 100)
                            Text(BeszelFormat.percent(value)).monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .navigationTitle("CPU")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MemoryDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        let memory = model.deviceDetails.memory
        List {
            Section {
                MetricChart(title: "Used", points: ChartSeries.memoryPercent(model.stats.value ?? []), unit: .percent, maxPercent: true)
                    .listRowInsets(EdgeInsets())
                ValueRow(title: "Used", value: memory.used.map(BeszelFormat.bytes))
                ValueRow(title: "Total", value: memory.total.map(BeszelFormat.bytes))
                ValueRow(title: "Used %", value: memory.percent.map(BeszelFormat.percent))
                ValueRow(title: "Buffers and Cache", value: memory.buffersAndCache.map(BeszelFormat.bytes))
                ValueRow(title: "ZFS ARC", value: memory.zfsArc.map(BeszelFormat.bytes))
            }
            if memory.swapTotal ?? 0 > 0 {
                Section("Swap") {
                    ValueRow(title: "Used", value: memory.swapUsed.map(BeszelFormat.bytes))
                    ValueRow(title: "Total", value: memory.swapTotal.map(BeszelFormat.bytes))
                }
            }
        }
        .navigationTitle("Memory")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DisksDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        let parts = model.deviceDetails
        List {
            Section("Disks") {
                ForEach(parts.disks) { disk in
                    NavigationLink { DiskScreen(model: model, disk: disk) } label: { DiskRow(disk: disk) }
                }
            }
            if !parts.drives.isEmpty {
                Section("S.M.A.R.T.") {
                    ForEach(parts.drives) { drive in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(drive.name).font(.headline)
                                Spacer()
                                if let state = drive.state {
                                    Label(state, systemImage: state.uppercased() == "PASSED" ? "checkmark.circle" : "xmark.circle.fill")
                                        .foregroundStyle(state.uppercased() == "PASSED" ? Color.green : .red)
                                        .font(.footnote)
                                }
                            }
                            if let model = drive.model { Text(model).font(.footnote).foregroundStyle(.secondary) }
                            Text([
                                drive.capacity.map(BeszelFormat.bytes),
                                drive.temperature.map { "\($0.formatted())°" },
                                drive.powerOnHours.map { "\(Int($0).formatted()) hours" },
                                drive.powerCycles.map { "\(Int($0).formatted()) power cycles" },
                            ].compactMap(\.self).joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                        // The PASSED label would otherwise set where the row line starts.
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    }
                }
            }
            if !parts.pools.isEmpty {
                Section("ZFS Pools") {
                    ForEach(parts.pools) { pool in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(pool.name).font(.headline)
                                Spacer()
                                if let health = pool.health {
                                    Text(health).font(.footnote).foregroundStyle(health == "ONLINE" ? .green : .red)
                                }
                            }
                            if let percent = percentOf(pool.allocated, pool.size) {
                                ProgressView(value: min(percent, 100), total: 100)
                            }
                            Text([
                                pool.allocated.map { "\(BeszelFormat.bytes($0)) used" },
                                pool.size.map { "of \(BeszelFormat.bytes($0))" },
                                pool.read.map { "Read \(BeszelFormat.speed($0))" },
                                pool.write.map { "Write \(BeszelFormat.speed($0))" },
                            ].compactMap(\.self).joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Disks")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DiskRow: View {
    let disk: DeviceDetails.Disk

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(disk.name).font(.headline)
                Spacer()
                if let percent = percentOf(disk.used, disk.total) { Text(BeszelFormat.percent(percent)).monospacedDigit() }
            }
            if let percent = percentOf(disk.used, disk.total) {
                ProgressView(value: min(percent, 100), total: 100)
                    .tint(percent < 65 ? .green : percent < 85 ? .orange : .red)
            }
            Text([
                disk.used.map { "\(BeszelFormat.bytes($0)) used" },
                disk.total.map { "of \(BeszelFormat.bytes($0))" },
                disk.read.map { "Read \(BeszelFormat.speed($0))" },
                disk.write.map { "Write \(BeszelFormat.speed($0))" },
            ].compactMap(\.self).joined(separator: " · "))
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

private struct DiskScreen: View {
    let model: MachineDetailModel
    let disk: DeviceDetails.Disk

    var body: some View {
        let records = model.stats.value ?? []
        List {
            Section {
                MetricChart(title: "Read and Write", points: disk.isRoot ? ChartSeries.diskIO(records) : ChartSeries.extraDisk(records, name: disk.id), unit: .bytesPerSecond)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                ValueRow(title: "Used", value: disk.used.map(BeszelFormat.bytes))
                ValueRow(title: "Size", value: disk.total.map(BeszelFormat.bytes))
                ValueRow(title: "Read", value: disk.read.map(BeszelFormat.speed))
                ValueRow(title: "Write", value: disk.write.map(BeszelFormat.speed))
                ValueRow(title: "Total Read", value: disk.totalRead.map(BeszelFormat.bytes))
                ValueRow(title: "Total Written", value: disk.totalWritten.map(BeszelFormat.bytes))
                ValueRow(title: "Utilisation", value: disk.utilisation.map(BeszelFormat.percent))
                ValueRow(title: "Read Wait", value: disk.readWait.map { "\($0.formatted(.number.precision(.fractionLength(1)))) ms" })
                ValueRow(title: "Write Wait", value: disk.writeWait.map { "\($0.formatted(.number.precision(.fractionLength(1)))) ms" })
            }
        }
        .navigationTitle(disk.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NetworkDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        let records = model.stats.value ?? []
        List {
            Section {
                MetricChart(title: "Total", points: ChartSeries.network(records), unit: .bytesPerSecond)
                    .listRowInsets(EdgeInsets())
            }
            Section("Interfaces") {
                ForEach(model.deviceDetails.interfaces) { interface in
                    NavigationLink {
                        List {
                            Section {
                                MetricChart(title: interface.name, points: ChartSeries.interface(records, name: interface.name), unit: .bytesPerSecond)
                                    .listRowInsets(EdgeInsets())
                            }
                            Section {
                                ValueRow(title: "Upload", value: BeszelFormat.speed(interface.upload))
                                ValueRow(title: "Download", value: BeszelFormat.speed(interface.download))
                                ValueRow(title: "Total Up", value: interface.totalUp.map(BeszelFormat.bytes))
                                ValueRow(title: "Total Down", value: interface.totalDown.map(BeszelFormat.bytes))
                                ValueRow(title: "Wi-Fi Signal", value: interface.signal.map { "\(Int($0)) dBm" })
                            }
                        }
                        .navigationTitle(interface.name)
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(interface.name).font(.headline)
                            Text("↑ \(BeszelFormat.speed(interface.upload))  ↓ \(BeszelFormat.speed(interface.download))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Network")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SensorsDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        let records = model.stats.value ?? []
        List {
            ForEach(model.deviceDetails.sensors) { sensor in
                Section {
                    MetricChart(title: sensor.name, points: ChartSeries.sensor(records, name: sensor.name), unit: .celsius)
                        .listRowInsets(EdgeInsets())
                }
            }
        }
        .navigationTitle("Temperatures")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GPUDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        List {
            Section {
                MetricChart(title: "Usage", points: ChartSeries.gpu(model.stats.value ?? []), unit: .percent, maxPercent: true)
                    .listRowInsets(EdgeInsets())
            }
            ForEach(model.deviceDetails.gpus) { gpu in
                Section(gpu.name) {
                    ValueRow(title: "Usage", value: gpu.usage.map(BeszelFormat.percent))
                    if let used = gpu.memoryUsed {
                        ValueRow(title: "Memory", value: gpu.memoryTotal.map { "\(BeszelFormat.bytes(used * 1_048_576)) of \(BeszelFormat.bytes($0 * 1_048_576))" } ?? BeszelFormat.bytes(used * 1_048_576))
                    }
                    ValueRow(title: "Power", value: gpu.power.map { "\($0.formatted(.number.precision(.fractionLength(1)))) W" })
                    ForEach(gpu.engines.sorted { $0.key < $1.key }, id: \.key) { name, value in
                        ValueRow(title: name.capitalized, value: BeszelFormat.percent(value))
                    }
                }
            }
        }
        .navigationTitle("GPUs")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct FansDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        let parts = model.deviceDetails
        List {
            if !parts.fans.isEmpty {
                Section("Fans") {
                    ForEach(parts.fans) { ValueRow(title: $0.name, value: "\(Int($0.value).formatted()) RPM") }
                }
            }
            if !parts.batteries.isEmpty {
                Section("Batteries") {
                    ForEach(parts.batteries) { ValueRow(title: $0.name, value: BeszelFormat.percent($0.value)) }
                }
            }
        }
        .navigationTitle("Fans and Batteries")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ContainersDetailScreen: View {
    let model: MachineDetailModel

    var body: some View {
        List {
            ForEach(model.deviceDetails.containers) { container in
                VStack(alignment: .leading, spacing: 2) {
                    Text(container.name).font(.headline)
                    Text([
                        container.cpu.map { "CPU \(BeszelFormat.percent($0))" },
                        container.memory.map { "Memory \(BeszelFormat.bytes($0))" },
                        container.sent.map { "↑ \(BeszelFormat.speed($0))" },
                        container.received.map { "↓ \(BeszelFormat.speed($0))" },
                    ].compactMap(\.self).joined(separator: " · "))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Containers")
        .navigationBarTitleDisplayMode(.inline)
    }
}
