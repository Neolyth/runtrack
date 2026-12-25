import Charts
import RunTrackCore
import SwiftUI

/// Weekly distance over time, totals, and personal records.
struct TrendsView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var records: RecordsStore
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
            ScrollView {
                let weeks = RunStats.weeklyTotals(for: health.runs, weeks: range.rawValue, endingAt: Date())
                let distance = weeks.reduce(0) { $0 + $1.distanceMeters }
                let duration = weeks.reduce(0) { $0 + $1.duration }
                let count = weeks.reduce(0) { $0 + $1.runCount }
                let records = RunStats.records(for: health.runs)
                let book = self.records.book(for: health.runs)

                VStack(alignment: .leading, spacing: 16) {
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

                    Picker("Range", selection: $range) {
                        ForEach(Span.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    LazyVGrid(columns: columns, spacing: 12) {
                        StatTile(icon: "ruler", tint: Theme.blue, title: String(localized: "Distance"), value: RunFormat.kilometersShort(distance), unit: "km")
                        StatTile(icon: "figure.run", tint: Theme.teal, title: String(localized: "Runs"), value: String(count))
                        StatTile(icon: "stopwatch", tint: Theme.climb, title: String(localized: "Time"), value: RunFormat.hoursMinutes(duration))
                        StatTile(icon: "speedometer", tint: Theme.energy, title: String(localized: "Average pace"), value: RunFormat.pace(Pace(meters: distance, seconds: duration)), unit: "/km")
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
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .navigationTitle("Progress")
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
                } else if ["detail", "intervals", "replay", "replay-3d"].contains(AppMode.screen), health.runs.count > 1 {
                    path.append(AllRuns())
                    path.append(health.runs[1].id)
                }
            }
        }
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
