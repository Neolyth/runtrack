import Charts
import RunTrackCore
import SwiftUI

/// Weekly distance and totals.
struct TrendsView: View {
    @EnvironmentObject private var health: HealthService

    private var weeks: [WeekTotal] {
        RunStats.weeklyTotals(for: health.runs, weeks: 12, endingAt: Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    let weeks = self.weeks
                    let thisWeek = weeks.last
                    HStack(alignment: .top) {
                        StatView(title: "This week", value: RunFormat.kilometers(thisWeek?.distanceMeters ?? 0), unit: "km")
                        StatView(title: "Runs this week", value: String(thisWeek?.runCount ?? 0), unit: nil)
                        StatView(title: "12 week total", value: RunFormat.kilometers(weeks.reduce(0) { $0 + $1.distanceMeters }), unit: "km")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Weekly distance")
                            .font(.headline)
                        Chart(weeks) { week in
                            BarMark(
                                x: .value("Week", week.weekStart, unit: .weekOfYear),
                                y: .value("Kilometers", week.distanceMeters / 1000)
                            )
                            .foregroundStyle(.tint)
                        }
                        .chartYAxisLabel("km")
                        .frame(height: 220)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Weekly time")
                            .font(.headline)
                        Chart(weeks) { week in
                            BarMark(
                                x: .value("Week", week.weekStart, unit: .weekOfYear),
                                y: .value("Hours", week.duration / 3600)
                            )
                            .foregroundStyle(.orange)
                        }
                        .chartYAxisLabel("hours")
                        .frame(height: 180)
                    }
                }
                .padding()
            }
            .navigationTitle("Progress")
            .refreshable { await health.reloadRuns() }
        }
    }
}
