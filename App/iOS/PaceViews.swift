import Charts
import RunTrackCore
import SwiftUI

/// A bar that is longer the faster the pace is, compared with the other rows of its table.
struct PaceBar: View {
    let pace: Double?
    let among: [Double]
    let fill: AnyShapeStyle

    var body: some View {
        let fastest = among.min() ?? 1, slowest = among.max() ?? 1
        // From 25% to 100% of the width. At least 30 s apart, so close paces look close.
        let spread = max(slowest - fastest, 30)
        let share = 1 - 0.75 * ((pace ?? slowest) - fastest) / spread
        GeometryReader { proxy in
            Capsule()
                .fill(fill)
                .frame(width: max(6, proxy.size.width * share))
                .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// Small icons over the climb and heart rate columns.
struct TableHeader: View {
    let height: Bool
    let heart: Bool
    var trailing: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Text(verbatim: "/km").frame(width: 44, alignment: .trailing)
            if height {
                Text("± m").frame(width: 30, alignment: .trailing)
            }
            if heart {
                Image(systemName: "heart.fill")
                    .foregroundStyle(Theme.heart)
                    .frame(width: 30, alignment: .trailing)
                    .accessibilityLabel("Heart rate")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.trailing, trailing)
    }
}

struct TableNumbers: View {
    let elevationChange: Double?
    let heartRate: Double?
    let height: Bool
    let heart: Bool

    var body: some View {
        Group {
            if height {
                Text(verbatim: elevationChange.map { Int($0.rounded()).formatted(.number.sign(strategy: .always(includingZero: false))) } ?? "–")
                    .frame(width: 30, alignment: .trailing)
            }
            if heart {
                Text(verbatim: heartRate.map { "\(Int($0.rounded()))" } ?? "–")
                    .frame(width: 30, alignment: .trailing)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// Pace, climb and heart rate of every kilometer. The fastest is highlighted.
struct SplitsCard: View {
    let splits: [TrackProfile.KilometerSplit]

    var body: some View {
        let paces = splits.compactMap { $0.pace?.secondsPerKilometer }
        let fastest = splits.filter(\.isWhole).compactMap { $0.pace?.secondsPerKilometer }.min()
        let hasHeart = splits.contains { $0.averageHeartRate != nil }
        VStack(spacing: 8) {
            TableHeader(height: true, heart: hasHeart)
            ForEach(splits) { split in
                let best = split.isWhole && split.pace?.secondsPerKilometer == fastest
                HStack(spacing: 8) {
                    Text(verbatim: split.isWhole ? "\(split.number)" : String(format: "%.1f", locale: Locale.current, split.meters / 1000))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 26, alignment: .trailing)
                    PaceBar(pace: split.pace?.secondsPerKilometer, among: paces,
                            fill: best ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.blue.opacity(0.35)))
                    Text(verbatim: split.pace?.formatted ?? "–")
                        .font(.subheadline.weight(best ? .bold : .regular).monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                    TableNumbers(elevationChange: split.elevationChange, heartRate: split.averageHeartRate, height: true, heart: hasHeart)
                }
            }
        }
        .card()
    }
}

/// Pace over the whole run with the hills behind it. Fast parts are marked, so short repeats
/// that disappear in the kilometer splits can be seen. Touch it to read a spot.
struct PaceChartCard: View {
    let samples: [TrackProfile.PaceSample]
    let phases: [RunPhase]
    @State private var selected: Double?

    private struct Scale {
        /// Paces, in seconds per km. The chart plots them negative, so faster is higher.
        var fast: Double
        var slow: Double
        var lowHeight: Double
        var highHeight: Double

        init(_ samples: [TrackProfile.PaceSample]) {
            let paces = samples.map(\.secondsPerKilometer).sorted()
            fast = max(120, (paces.first ?? 300) - 15)
            // Walking and standing would squeeze the rest of the chart, so it is cut off there.
            let usual = paces.isEmpty ? 400 : paces[Int(Double(paces.count - 1) * 0.9)]
            slow = max(fast + 60, min(1200, usual * 1.2))
            lowHeight = samples.map(\.elevation).min() ?? 0
            // At least 20 m, so a flat run does not look hilly.
            highHeight = max(samples.map(\.elevation).max() ?? 0, lowHeight + 20)
        }

        func y(pace: Double) -> Double { -min(slow, max(fast, pace)) }
        func y(height: Double) -> Double { -slow + (slow - fast) * 0.9 * (height - lowHeight) / (highHeight - lowHeight) }

        var ticks: [Double] {
            let step: Double = slow - fast > 480 ? 120 : (slow - fast > 150 ? 60 : 30)
            return Array(stride(from: (fast / step).rounded(.up) * step, through: slow, by: step)).map { -$0 }
        }
    }

    var body: some View {
        let scale = Scale(samples)
        VStack(alignment: .leading, spacing: 10) {
            readout
            Chart {
                hills(scale)
                bands(scale)
                pace(scale)
                if let spot {
                    RuleMark(x: .value("km", spot.meters / 1000))
                        .foregroundStyle(.primary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXSelection(value: $selected)
            .chartXScale(domain: 0...max(0.1, (samples.last?.meters ?? 0) / 1000))
            .chartYScale(domain: -scale.slow ... -scale.fast)
            .chartYAxis {
                AxisMarks(position: .leading, values: scale.ticks) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) { Text(verbatim: Pace(secondsPerKilometer: -seconds).formatted) }
                    }
                }
            }
            .chartXAxisLabel("km")
            .frame(height: 220)
            HStack(spacing: 14) {
                legend(Theme.blue, Text("Pace"))
                if !efforts.isEmpty { legend(Theme.flame, Text("Fast parts")) }
                legend(Color(.systemGray3), Text("Height \(Int(scale.lowHeight.rounded()))–\(Int((samples.map(\.elevation).max() ?? 0).rounded())) m"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .card()
    }

    private var efforts: [(id: Int, range: ClosedRange<Double>)] {
        phases.compactMap { phase in phase.isEffort ? phase.range.map { (phase.id, $0) } : nil }
    }

    private var spot: TrackProfile.PaceSample? {
        guard let selected else { return nil }
        return samples.min { abs($0.meters - selected * 1000) < abs($1.meters - selected * 1000) }
    }

    /// What is under the finger, or how to use it.
    @ViewBuilder
    private var readout: some View {
        if let spot {
            let part = phases.first { $0.range?.contains(spot.meters) ?? false }
            HStack(spacing: 10) {
                Text(verbatim: "\(RunFormat.kilometers(spot.meters)) km")
                Text(verbatim: "\(Pace(secondsPerKilometer: spot.secondsPerKilometer).formatted) /km").foregroundStyle(Theme.blue)
                Text(verbatim: "\(Int(spot.elevation.rounded())) m")
                if let part {
                    Text(verbatim: part.isEffort ? "\(part.step.step.label) \(part.step.position.rep)" : part.step.step.label)
                        .foregroundStyle(part.isEffort ? Theme.flame : .secondary)
                }
            }
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
        } else {
            Text("Touch the chart to see the pace at any point.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ChartContentBuilder
    private func hills(_ scale: Scale) -> some ChartContent {
        ForEach(samples) { sample in
            AreaMark(x: .value("km", sample.meters / 1000), yStart: .value("Low", -scale.slow), yEnd: .value("Height", scale.y(height: sample.elevation)),
                     series: .value("Line", "height"))
                .foregroundStyle(Color(.systemGray3).opacity(0.6))
        }
    }

    @ChartContentBuilder
    private func bands(_ scale: Scale) -> some ChartContent {
        ForEach(efforts, id: \.id) { effort in
            RectangleMark(xStart: .value("From", effort.range.lowerBound / 1000), xEnd: .value("To", effort.range.upperBound / 1000),
                          yStart: .value("Low", -scale.slow), yEnd: .value("High", -scale.fast))
                .foregroundStyle(Theme.flame.opacity(0.35))
        }
    }

    @ChartContentBuilder
    private func pace(_ scale: Scale) -> some ChartContent {
        ForEach(samples) { sample in
            AreaMark(x: .value("km", sample.meters / 1000), yStart: .value("Low", -scale.slow), yEnd: .value("Pace", scale.y(pace: sample.secondsPerKilometer)),
                     series: .value("Line", "pace"))
                .foregroundStyle(Theme.blue.opacity(0.35))
        }
        ForEach(samples) { sample in
            LineMark(x: .value("km", sample.meters / 1000), y: .value("Pace", scale.y(pace: sample.secondsPerKilometer)), series: .value("Line", "pace line"))
                .foregroundStyle(Theme.blue)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
        }
    }

    private func legend(_ color: Color, _ text: Text) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            text
        }
    }
}
