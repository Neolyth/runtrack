import Charts
import RunTrackCore
import SwiftUI

/// How the runner is developing: what stands out, race times and where they are heading, pace at the
/// same heart rate, distance with projections, and personal records.
struct TrendsView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var records: RecordsStore
    @EnvironmentObject private var plans: PlanStore
    @AppStorage("weeklyGoalKm") private var weeklyGoalKm = 20.0
    @State private var range: Span = .quarter
    @State private var path = NavigationPath()

    private struct AllRuns: Hashable {}
    private struct Reviews: Hashable {}

    enum Span: Int, CaseIterable, Identifiable {
        case quarter = 12, half = 26, year = 52
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .quarter: return String(localized: "12 weeks")
            case .half: return String(localized: "6 months")
            case .year: return String(localized: "1 year")
            }
        }
    }

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroller in
                ScrollView {
                    let book = self.records.book(for: health.runs)
                    // The coach's side of the story: which runs were meant to be slow, and how far the plan went.
                    let knowledge = plans.knowledge(runs: health.runs)
                    let report = ProgressReport(runs: health.runs, analyses: book.analyses,
                                                anchor: plans.plan?.fitnessAnchor(runs: health.runs, knowledge: knowledge),
                                                knowledge: knowledge)
                    let weeks = RunStats.weeklyTotals(for: health.runs, weeks: range.rawValue, endingAt: Date())
                    let period = report.period(weeks: range.rawValue)
                    let records = RunStats.records(for: health.runs)

                    VStack(alignment: .leading, spacing: 16) {
                        ProgressSummaryCard(report: report, best: Self.bestTimes(in: book))

                        RaceTimesSection(report: report, goal: plans.plan?.goal)
                            .id("progress-2")

                        HeartPaceSection(report: report)
                            .id("progress-3")

                        SectionTitle(text: String(localized: "Distance"))
                        if let load = report.load {
                            LoadCard(load: load, note: report.loadNote)
                        }
                        MonthCard(report: report)
                            .id("progress-4")
                        YearCard(report: report)

                        Picker("Range", selection: $range) {
                            ForEach(Span.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .id("progress-5")

                        LazyVGrid(columns: columns, spacing: 12) {
                            ComparedTile(icon: "ruler", tint: Theme.blue, title: String(localized: "Distance"), value: RunFormat.kilometersShort(period.current.distanceMeters), unit: "km",
                                         change: Self.change(period.current.distanceMeters, period.previous?.distanceMeters))
                            ComparedTile(icon: "figure.run", tint: Theme.teal, title: String(localized: "Runs"), value: String(period.current.runCount),
                                         change: Self.change(Double(period.current.runCount), period.previous.map { Double($0.runCount) }))
                            ComparedTile(icon: "stopwatch", tint: Theme.climb, title: String(localized: "Time"), value: RunFormat.hoursMinutes(period.current.duration),
                                         change: Self.change(period.current.duration, period.previous?.duration))
                            ComparedTile(icon: "speedometer", tint: Theme.energy, title: String(localized: "Average pace"), value: RunFormat.pace(period.current.pace), unit: "/km",
                                         change: Self.paceChange(period.current.pace, period.previous?.pace))
                        }
                        if period.previous != nil {
                            Text("Arrows compare with the same length of time before.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let note = report.paceNote(weeks: range.rawValue) {
                            CoachLine(text: note)
                                .id("progress-coach-pace")
                        }

                        SectionTitle(text: String(localized: "Weekly distance"), detail: String(localized: "goal \(Int(weeklyGoalKm)) km"))
                        Chart {
                            ForEach(weeks) { week in
                                BarMark(
                                    x: .value("Week", week.weekStart, unit: .weekOfYear),
                                    y: .value("Kilometers", week.distanceMeters / 1000),
                                    width: .ratio(0.7)
                                )
                                .foregroundStyle(week.distanceMeters >= weeklyGoalKm * 1000 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.blue.opacity(0.45)))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                            RuleMark(y: .value("Goal", weeklyGoalKm))
                                .foregroundStyle(Theme.teal)
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                        .chartYAxisLabel("km")
                        .frame(height: 220)
                        .card()

                        if !records.isEmpty {
                            SectionTitle(text: String(localized: "Personal records"))
                            VStack(spacing: 0) {
                                if let run = records.longestRun {
                                    RecordRow(icon: "arrow.left.and.right", tint: Theme.blue, title: String(localized: "Longest run"), value: "\(RunFormat.kilometers(run.distanceMeters)) km", date: run.startDate)
                                }
                                if let run = records.fastestRun {
                                    Divider()
                                    RecordRow(icon: "bolt.fill", tint: Theme.flame, title: String(localized: "Fastest pace over 5 km or more"), value: "\(RunFormat.pace(run.pace)) /km", date: run.startDate)
                                }
                                if let run = records.longestDuration {
                                    Divider()
                                    RecordRow(icon: "stopwatch", tint: Theme.climb, title: String(localized: "Longest time on your feet"), value: RunFormat.duration(run.duration), date: run.startDate)
                                }
                                if let week = records.biggestWeek {
                                    Divider()
                                    RecordRow(icon: "calendar", tint: Theme.teal, title: String(localized: "Biggest week"), value: "\(RunFormat.kilometersShort(week.distanceMeters)) km", date: week.weekStart)
                                }
                                if let run = book.mostClimb, run.gainMeters >= 10 {
                                    Divider()
                                    RecordRow(icon: "mountain.2.fill", tint: Theme.climb, title: String(localized: "Most climb in one run"), value: "\(Int(run.gainMeters.rounded())) m", date: run.date)
                                }
                                if let run = book.fastestFlatRun {
                                    Divider()
                                    RecordRow(icon: "speedometer", tint: Theme.energy, title: String(localized: "Best grade-adjusted pace over 5 km or more"), value: "\(RunFormat.pace(run.flatPace)) /km", date: run.date)
                                }
                            }
                            .card(padding: 4)

                            RecordsSection()
                        } else {
                            Text("Your records appear here after your first runs.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .card()
                        }

                        NavigationLink(value: AllRuns()) {
                            HStack(spacing: 12) {
                                Image(systemName: "list.bullet")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("All runs")
                                        .font(.headline)
                                    Text("\(health.runs.count) runs in Apple Health")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .card(padding: 12)
                        }
                        .buttonStyle(.plain)

                        NavigationLink(value: Reviews()) {
                            HStack(spacing: 12) {
                                Image(systemName: "sparkles.rectangle.stack.fill")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(Theme.climb.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Monthly reviews")
                                        .font(.headline)
                                    Text("Your month in numbers, with your coach's review")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .card(padding: 12)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                .background(Theme.background)
                .task {
                    // Demo screenshots of the lower parts.
                    guard AppMode.isDemo, AppMode.screen.hasPrefix("progress-") else { return }
                    try? await Task.sleep(for: .seconds(3))
                    scroller.scrollTo(AppMode.screen, anchor: AppMode.screen == "progress-coach-pace" ? .bottom : .top)
                }
            }
            .navigationTitle("Progress")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { path.append(AllRuns()) } label: { Label("All runs", systemImage: "list.bullet") }
                }
            }
            .refreshable { await health.reloadRuns() }
            .navigationDestination(for: BestEffortLink.self) { link in
                BestEffortsView(distance: link.distance)
            }
            .navigationDestination(for: SegmentLink.self) { link in
                SegmentDetailView(id: link.id)
            }
            .navigationDestination(for: Reviews.self) { _ in
                MonthReviewList()
            }
            .navigationDestination(for: AllRuns.self) { _ in
                HistoryView(embedded: true)
            }
            .navigationDestination(for: UUID.self) { id in
                if let run = health.runs.first(where: { $0.id == id }) {
                    RunDetailView(run: run)
                }
            }
            .onAppear {
                // Demo screenshots: the run list, or the second run directly (an evening run with heart rate).
                guard AppMode.isDemo, path.isEmpty else { return }
                if AppMode.screen == "history" {
                    path.append(AllRuns())
                } else if ["detail", "intervals", "intervals-2", "replay", "replay-3d"].contains(AppMode.screen), health.runs.count > 1 {
                    path.append(AllRuns())
                    path.append(health.runs[1].id)
                }
            }
        }
    }

    /// The best times over the race distances, from the GPS tracks.
    private static func bestTimes(in book: RecordBook) -> [RaceDistance: Double] {
        var times: [RaceDistance: Double] = [:]
        for (race, distance) in [(RaceDistance.fiveK, EffortDistance.k5), (.tenK, .k10), (.half, .half), (.marathon, .marathon)] {
            times[race] = book.ranking(for: distance, limit: 1).first?.effort.seconds
        }
        return times
    }

    /// "12 %" up or down against the time before.
    private static func change(_ now: Double, _ before: Double?) -> ComparedTile.Change? {
        guard let before, before > 0 else { return nil }
        let share = Int(((now / before - 1) * 100).rounded())
        return ComparedTile.Change(up: share == 0 ? nil : share > 0, text: "\(abs(share)) %")
    }

    /// Seconds per km: an arrow up means faster.
    private static func paceChange(_ now: Pace?, _ before: Pace?) -> ComparedTile.Change? {
        guard let now, let before else { return nil }
        let gain = Int((before.secondsPerKilometer - now.secondsPerKilometer).rounded())
        return ComparedTile.Change(up: gain == 0 ? nil : gain > 0, text: "\(abs(gain)) s")
    }
}

private struct RecordRow: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String
    let date: Date

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline)
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(value)
                .font(.system(.headline, design: .rounded))
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
