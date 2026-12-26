import Charts
import RunTrackCore
import SwiftUI

// The cards of the Progress tab that say where the runner is heading.

/// The verdict on top, and what stands out below it.
struct ProgressSummaryCard: View {
    let report: ProgressReport
    let best: [RaceDistance: Double]

    var body: some View {
        let insights = report.insights(best: best)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title2.weight(.bold))
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.2), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.headline)
                        .font(.title3.bold())
                    Text(subtitle)
                        .font(.subheadline)
                        .opacity(0.9)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.gradient)

            if !insights.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(insights.prefix(5)) { insight in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: insight.isGood ? Self.symbol(insight.topic) : "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(insight.isGood ? Theme.teal : Theme.flame)
                                .frame(width: 24)
                            Text(insight.text)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var subtitle: String {
        if report.isBuildingEndurance { return String(localized: "Easy running first, as your plan asks") }
        if report.verdict == .notEnough { return String(localized: "After about three months of regular runs you see here how you develop.") }
        return String(localized: "Today compared with 8 weeks ago")
    }

    private var icon: String {
        if report.isBuildingEndurance { return "figure.run" }
        switch report.verdict {
        case .improving: return "arrow.up.right"
        case .steady: return "arrow.right"
        case .easing: return "arrow.down.right"
        case .notEnough: return "hourglass"
        }
    }

    private static func symbol(_ topic: ProgressReport.Insight.Topic) -> String {
        switch topic {
        case .coach: return "sparkles"
        case .raceTime: return "stopwatch.fill"
        case .heart: return "heart.fill"
        case .distance: return "ruler.fill"
        case .longRun: return "arrow.left.and.right"
        case .consistency: return "calendar"
        case .load: return "gauge.with.needle.fill"
        case .tryRecord: return "trophy.fill"
        }
    }
}

/// A word from the coach below a number: why it is what it is.
struct CoachLine: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "sparkles")
                .foregroundStyle(Theme.climb)
        }
        .font(.subheadline)
    }
}

// MARK: Race times

/// What the runner could race today, how that moved, and where it goes if the trend holds.
struct RaceTimesSection: View {
    let report: ProgressReport
    let goal: TrainingGoal?
    @State private var selected: Date?

    /// 5 km times in seconds.
    private var line: [TrendPoint] {
        report.fitness.filter { report.now.timeIntervalSince($0.date) < 183 * 86_400 }.map(Self.fiveK)
    }

    private static func fiveK(_ point: TrendPoint) -> TrendPoint {
        TrendPoint(date: point.date, value: VDOT.raceTime(meters: RaceDistance.fiveK.meters, vdot: point.value))
    }

    private var forecast: [TrendPoint] {
        guard report.hasForecast else { return [] }
        return (0...ProgressReport.forecastWeeks).compactMap { week in
            report.forecastFitness(weeks: Double(week)).map {
                Self.fiveK(TrendPoint(date: report.now.addingTimeInterval(Double(week) * 7 * 86_400), value: $0))
            }
        }
    }

    var body: some View {
        let times = report.raceTimes
        if !times.isEmpty {
            HStack {
                SectionTitle(text: String(localized: "Race times"))
                InfoButton(topic: .raceTimes)
            }
            VStack(alignment: .leading, spacing: 14) {
                if line.count >= 3 { chart }
                table(times)
                if let goal, let range = report.raceDay(for: goal) {
                    Divider()
                    raceDay(goal, range)
                }
            }
            .card()
        }
    }

    private var chart: some View {
        let line = line, forecast = forecast
        let domain = TrendChart.domain((line + forecast).map { -$0.value }, atLeast: 60)
        let shown = selected.flatMap { date in TrendChart.nearest(to: date, in: line + forecast.dropFirst()) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("5 km time")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(shown.map { "\($0.date.formatted(.dateTime.day().month())): \(RunFormat.duration($0.value))" }
                    ?? String(localized: "higher is faster"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Chart {
                if let today = line.last {
                    ForEach(forecast) { point in
                        AreaMark(x: .value("Date", point.date), yStart: .value("Today", -today.value), yEnd: .value("Time", -point.value))
                            .foregroundStyle(Theme.teal.opacity(0.15))
                    }
                }
                ForEach(line) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Time", -point.value), series: .value("Line", "past"))
                        .foregroundStyle(Theme.blue)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                ForEach(forecast) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Time", -point.value), series: .value("Line", "forecast"))
                        .foregroundStyle(Theme.teal)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 5]))
                }
                if let today = line.last {
                    PointMark(x: .value("Date", today.date), y: .value("Time", -today.value))
                        .foregroundStyle(Theme.blue)
                        .symbolSize(70)
                        .annotation(position: .bottomTrailing, spacing: 2) { TrendChart.label(RunFormat.duration(today.value)) }
                }
                if let last = forecast.last {
                    PointMark(x: .value("Date", last.date), y: .value("Time", -last.value))
                        .foregroundStyle(Theme.teal)
                        .symbolSize(70)
                        .annotation(position: .topLeading, spacing: 2) { TrendChart.label(RunFormat.duration(last.value)) }
                }
                if let shown {
                    RuleMark(x: .value("Date", shown.date))
                        .foregroundStyle(.secondary.opacity(0.5))
                }
            }
            .chartYScale(domain: domain)
            .chartYAxis {
                AxisMarks(values: TrendChart.roundTimes(in: domain)) { mark in
                    AxisGridLine()
                    AxisValueLabel {
                        if let value = mark.as(Double.self) { Text(verbatim: RunFormat.duration(-value)) }
                    }
                }
            }
            .chartXSelection(value: $selected)
            .frame(height: 190)
            if !forecast.isEmpty {
                Text("Dashed: the next 8 weeks if your trend goes on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func table(_ times: [ProgressReport.RaceTime]) -> some View {
        let hasBefore = times.contains { $0.before != nil }, hasAhead = times.contains { $0.ahead != nil }
        return Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text(verbatim: "").gridColumnAlignment(.leading)
                if hasBefore { Text("8 weeks ago") }
                Text("Today")
                if hasAhead { Text("In 8 weeks") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ForEach(times) { time in
                GridRow {
                    Text(time.distance.name)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if hasBefore {
                        Text(verbatim: time.before.map(RunFormat.duration) ?? "–").foregroundStyle(.secondary)
                    }
                    Text(verbatim: RunFormat.duration(time.today)).fontWeight(.bold)
                    if hasAhead {
                        Text(verbatim: time.ahead.map(RunFormat.duration) ?? "–").foregroundStyle(.secondary)
                    }
                }
                .font(.system(.subheadline, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
    }

    private func raceDay(_ goal: TrainingGoal, _ range: (fast: Double, slow: Double)) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "flag.checkered")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Theme.climb, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(goal.title), \(goal.raceDate.formatted(.dateTime.day().month(.wide)))")
                    .font(.subheadline.weight(.semibold))
                if range.slow - range.fast >= 30 {
                    Text("Between \(RunFormat.duration(range.fast)) if your trend goes on and \(RunFormat.duration(range.slow)) at today's level.")
                        .font(.subheadline)
                } else {
                    Text("About \(RunFormat.duration(range.slow)) at today's level.")
                        .font(.subheadline)
                }
                if let target = goal.targetTime {
                    Text(targetText(target, range))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func targetText(_ target: Double, _ range: (fast: Double, slow: Double)) -> String {
        let time = RunFormat.duration(target)
        if target >= range.slow { return String(localized: "Your goal of \(time) is already within reach.") }
        if target >= range.fast { return String(localized: "Your goal of \(time) lies in between: keep going like this.") }
        return String(localized: "Your goal of \(time) is still faster than that.")
    }
}

// MARK: Pace at the same heart rate

struct HeartPaceSection: View {
    let report: ProgressReport
    @State private var selected: Date?

    var body: some View {
        let line = report.heartPace.filter { report.now.timeIntervalSince($0.date) < 183 * 86_400 }
        if let reference = report.referenceHeartRate, line.count >= 3, let last = line.last {
            let domain = TrendChart.domain(line.map { -$0.value }, atLeast: 30)
            let shown = selected.flatMap { TrendChart.nearest(to: $0, in: line) }
            HStack {
                SectionTitle(text: String(localized: "Pace at the same heart rate"))
                InfoButton(topic: .heartPace)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: "\(RunFormat.pace(Pace(secondsPerKilometer: (shown ?? last).value))) /km")
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    Text("at heart rate \(reference)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(shown.map { $0.date.formatted(.dateTime.day().month()) } ?? String(localized: "higher is faster"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Chart {
                    ForEach(line) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Pace", -point.value))
                            .foregroundStyle(Theme.heart)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }
                    PointMark(x: .value("Date", (shown ?? last).date), y: .value("Pace", -(shown ?? last).value))
                        .foregroundStyle(Theme.heart)
                        .symbolSize(70)
                }
                .chartYScale(domain: domain)
                .chartYAxis {
                    AxisMarks(values: TrendChart.roundTimes(in: domain)) { mark in
                        AxisGridLine()
                        AxisValueLabel {
                            if let value = mark.as(Double.self) { Text(verbatim: RunFormat.pace(Pace(secondsPerKilometer: -value))) }
                        }
                    }
                }
                .chartXSelection(value: $selected)
                .frame(height: 150)
            }
            .card()
        }
    }
}

// MARK: Distance

/// The last 7 days against a usual week.
struct LoadCard: View {
    let load: ProgressReport.Load
    /// Set when the plan asked for this distance.
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.headline)
                    .foregroundStyle(.primary, tint)
                Spacer()
                InfoButton(topic: .load)
            }
            // From nothing to twice the usual week, with the steady range marked.
            GeometryReader { space in
                let width = space.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18)).frame(height: 10)
                    Rectangle().fill(Theme.teal.opacity(0.45))
                        .frame(width: width * 0.25, height: 10)
                        .offset(x: width * 0.4)
                    Circle().fill(tint)
                        .overlay(Circle().stroke(Theme.cardBackground, lineWidth: 3))
                        .frame(width: 22, height: 22)
                        .offset(x: max(0, min(width - 22, width * min(load.ratio, 2) / 2 - 11)))
                }
                .frame(height: 22)
            }
            .frame(height: 22)
            .accessibilityHidden(true)
            Text("\(RunFormat.kilometersShort(load.lastWeek)) km in the last 7 days. Your usual week: \(RunFormat.kilometersShort(load.usualWeek)) km.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let note { CoachLine(text: note) }
        }
        .card()
    }

    private var title: String {
        switch load.level {
        case .lighter: return String(localized: "Lighter week than usual")
        case .steady: return String(localized: "Steady training load")
        case .building: return String(localized: "Load is building up")
        case .jump: return String(localized: "Big jump in load")
        }
    }

    private var icon: String {
        switch load.level {
        case .lighter: return "leaf.fill"
        case .steady: return "checkmark.circle.fill"
        case .building: return "arrow.up.circle.fill"
        case .jump: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch load.level {
        case .lighter: return Theme.blue
        case .steady: return Theme.teal
        case .building, .jump: return Theme.flame
        }
    }
}

/// This month against last month, day by day, and where it ends if the runner goes on like this.
struct MonthCard: View {
    let report: ProgressReport

    var body: some View {
        let month = report.month
        let name = report.now.formatted(.dateTime.month(.wide))
        let before = Calendar.current.date(byAdding: .month, value: -1, to: report.now)?.formatted(.dateTime.month(.wide)) ?? ""
        let days = Calendar.current.range(of: .day, in: .month, for: report.now)?.count ?? 31
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Metric(value: "\(RunFormat.kilometersShort(month.soFar)) km", label: name)
                if let projected = month.projected, report.monthDays.count < days {
                    Metric(value: "≈ \(Int((projected / 1000).rounded())) km", label: String(localized: "by the end of the month"))
                }
                if let previous = month.previousTotal {
                    Metric(value: "\(RunFormat.kilometersShort(previous)) km", label: before)
                }
            }
            Chart {
                ForEach(Array(report.previousMonthDays.enumerated()), id: \.offset) { index, km in
                    LineMark(x: .value("Day", index + 1), y: .value("Kilometers", km), series: .value("Month", "before"))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                ForEach(Array(report.monthDays.enumerated()), id: \.offset) { index, km in
                    LineMark(x: .value("Day", index + 1), y: .value("Kilometers", km), series: .value("Month", "now"))
                        .foregroundStyle(Theme.blue)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                if let projected = month.projected, let last = report.monthDays.last, report.monthDays.count < days {
                    ForEach([(report.monthDays.count, last), (days, projected / 1000)], id: \.0) { day, km in
                        LineMark(x: .value("Day", day), y: .value("Kilometers", km), series: .value("Month", "forecast"))
                            .foregroundStyle(Theme.teal)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 5]))
                    }
                }
            }
            .chartXScale(domain: 1...31)
            .chartXAxis { AxisMarks(values: [1, 8, 15, 22, 29]) }
            .chartYAxisLabel("km")
            .frame(height: 150)
            HStack(spacing: 16) {
                TrendChart.key(Theme.blue, name)
                if !report.previousMonthDays.isEmpty { TrendChart.key(Color.secondary.opacity(0.6), before) }
                if month.projected != nil, report.monthDays.count < days { TrendChart.key(Theme.teal, String(localized: "Forecast"), dashed: true) }
            }
            if let text = comparison(month, before) {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }

    private func comparison(_ month: ProgressReport.Projection, _ before: String) -> String? {
        guard let then = month.previousAtThisPoint else { return nil }
        let km = RunFormat.kilometersShort(abs(month.soFar - then))
        if abs(month.soFar - then) < 1000 { return String(localized: "The same as at this point in \(before).") }
        return month.soFar > then
            ? String(localized: "\(km) km more than at this point in \(before).")
            : String(localized: "\(km) km less than at this point in \(before).")
    }
}

struct YearCard: View {
    let report: ProgressReport

    var body: some View {
        let year = report.year
        HStack(alignment: .top) {
            Metric(value: "\(Int((year.soFar / 1000).rounded())) km", label: String(localized: "so far this year"))
            if let projected = year.projected {
                Metric(value: "≈ \(Int((projected / 1000).rounded())) km", label: String(localized: "by the end of the year"))
            }
            if let previous = year.previousTotal {
                Metric(value: "\(Int((previous / 1000).rounded())) km", label: String(localized: "last year"))
            }
        }
        .card()
    }
}

/// A `StatTile` with an arrow against the same stretch of time before.
struct ComparedTile: View {
    struct Change {
        /// Nil when nothing changed.
        var up: Bool?
        var text: String
    }

    let icon: String
    let tint: Color
    let title: String
    let value: String
    var unit: String? = nil
    let change: Change?

    var body: some View {
        StatTile(icon: icon, tint: tint, title: title, value: value, unit: unit) {
            if let change {
                HStack(spacing: 3) {
                    Image(systemName: change.up.map { $0 ? "arrow.up.right" : "arrow.down.right" } ?? "equal")
                    Text(verbatim: change.text)
                }
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(change.up == true ? AnyShapeStyle(Theme.teal) : AnyShapeStyle(.secondary))
            }
        }
    }
}

/// Small helpers the trend charts share.
enum TrendChart {
    static func nearest(to date: Date, in points: [TrendPoint]) -> TrendPoint? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// Room above and below the line, and never so tight that a few seconds look like a leap.
    static func domain(_ values: [Double], atLeast: Double) -> ClosedRange<Double> {
        let low = values.min() ?? 0, high = values.max() ?? 1
        let extra = max((high - low) * 0.2, (atLeast - (high - low)) / 2)
        return (low - extra)...(high + extra)
    }

    /// Axis marks on full 5, 10, 15, 30 seconds or minutes, at most five of them.
    static func roundTimes(in domain: ClosedRange<Double>) -> [Double] {
        let span = domain.upperBound - domain.lowerBound
        let step = [5.0, 10, 15, 30, 60, 120, 300].first { span / $0 <= 5 } ?? 600
        return Array(stride(from: (domain.lowerBound / step).rounded(.up) * step, through: domain.upperBound, by: step))
    }

    static func label(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold).monospacedDigit())
    }

    static func key(_ color: Color, _ text: String, dashed: Bool = false) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 2))
                path.addLine(to: CGPoint(x: 18, y: 2))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 3, dash: dashed ? [4, 3] : []))
            .frame(width: 18, height: 4)
            Text(verbatim: text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: Explanations

extension InfoTopic {
    static var raceTimes: InfoTopic {
        InfoTopic(
            id: "raceTimes",
            title: String(localized: "Race times"),
            intro: String(localized: "What you could run in a race, worked out from your fastest run or 5 km stretch, usually of the last 8 weeks, with a well-known running formula (Jack Daniels' VDOT)."),
            items: [
                Item(symbol: "stopwatch.fill", tint: Theme.blue, title: String(localized: "Today"),
                     text: String(localized: "Training runs are rarely all-out, so a little is added. If you only ran easily, you can probably do better than shown."), example: nil),
                Item(symbol: "arrow.up.right", tint: Theme.teal, title: String(localized: "In 8 weeks"),
                     text: String(localized: "The trend of your last 12 weeks, carried on. Gains get smaller with time, so the line flattens. Without an upward trend there is no forecast."), example: nil),
                Item(symbol: "sparkles", tint: Theme.climb, title: String(localized: "Easy weeks"),
                     text: String(localized: "Runs your plan wants easy or long say nothing about your speed. If you only ran those, your best earlier run keeps counting for up to half a year, until you run hard again."), example: nil),
                Item(symbol: "arrow.left.and.right", tint: Theme.climb, title: String(localized: "Longer races"),
                     text: String(localized: "They appear once your long runs can carry them: 10 km from a 5 km run, the half marathon from 10 km, the marathon from 20 km."), example: nil),
            ],
            footer: String(localized: "An estimate, not a promise: heat, hills and the day itself matter too.")
        )
    }

    static var heartPace: InfoTopic {
        InfoTopic(
            id: "heartPace",
            title: String(localized: "Pace at the same heart rate"),
            intro: String(localized: "The fairest sign of better endurance: how fast you run while your heart works equally hard. You don't need to race to see it."),
            items: [
                Item(symbol: "heart.fill", tint: Theme.heart, title: String(localized: "How it is worked out"),
                     text: String(localized: "Each run of 3 km or more with a heart rate is converted to your usual heart rate, with hills evened out. Each point is the middle value of four weeks."), example: nil),
                Item(symbol: "thermometer.sun.fill", tint: Theme.flame, title: String(localized: "What else moves it"),
                     text: String(localized: "Heat, little sleep, stress or a cold raise your heart rate. Look at the direction over weeks, not at single dips."), example: nil),
            ],
            footer: nil
        )
    }

    static var load: InfoTopic {
        InfoTopic(
            id: "load",
            title: String(localized: "Training load"),
            intro: String(localized: "The distance of your last 7 days against a usual week, the average of the four weeks before. The green part is steady training: 80 to 130 percent of usual."),
            items: [
                Item(symbol: "leaf.fill", tint: Theme.blue, title: String(localized: "Lighter"),
                     text: String(localized: "Good now and then: recovery weeks and the weeks before a race are meant to be light."), example: nil),
                Item(symbol: "arrow.up.circle.fill", tint: Theme.flame, title: String(localized: "More than usual"),
                     text: String(localized: "Muscles and tendons need longer than your lungs to get used to more. After a big jump, plan a few easy days."), example: nil),
            ],
            footer: String(localized: "A rule of thumb, not medical advice. If something hurts, rest.")
        )
    }
}
