import BeszelCore
import Charts
import SharedUI
import SwiftUI

/// What a chart's numbers are, for its axis and its latest-value line.
enum MetricUnit {
    case percent, bytesPerSecond, celsius

    func format(_ value: Double) -> String {
        switch self {
        case .percent: value.formatted(.number.precision(.fractionLength(0))) + "%"
        case .bytesPerSecond: BeszelFormat.speed(value)
        case .celsius: value.formatted(.number.precision(.fractionLength(0))) + "°"
        }
    }
}

/// A titled line chart of one or more series over the chosen range.
struct MetricChart: View {
    let title: String
    let points: [ChartPoint]
    let unit: MetricUnit
    var maxPercent: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(latestText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if points.isEmpty {
                Text("No data for this range.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                Chart(points) { point in
                    LineMark(x: .value("Time", point.date), y: .value(title, point.value))
                        .foregroundStyle(by: .value("Series", point.series))
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: maxPercent ? 0...100 : 0...(max(points.map(\.value).max() ?? 1, 1) * 1.1))
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel { if let number = value.as(Double.self) { Text(unit.format(number)) } }
                    }
                }
                .chartLegend(seriesNames.count > 1 ? .visible : .hidden)
                .frame(height: 140)
            }
        }
        .padding()
        .foyerCard()
    }

    private var seriesNames: [String] {
        var seen: [String] = []
        for point in points where !seen.contains(point.series) { seen.append(point.series) }
        return seen
    }

    /// The latest value of each series, "Read 5 MB/s · Write 1 MB/s".
    private var latestText: String {
        seriesNames.compactMap { name in
            guard let last = points.last(where: { $0.series == name }) else { return nil }
            return seriesNames.count > 1 ? "\(name) \(unit.format(last.value))" : unit.format(last.value)
        }
        .joined(separator: " · ")
    }
}

enum BeszelFormat {
    static func bytes(_ value: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .binary)
    }

    static func speed(_ value: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .binary) + "/s"
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + "%"
    }
}
