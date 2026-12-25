import RunTrackCore
import SwiftUI
import WidgetKit

/// The widget in its sizes, for demo screenshots. Also saves the demo week for the real widget,
/// so the widget test can add it to the simulator's home screen.
struct DemoWidgetView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var plans: PlanStore
    @State private var result = "starting"

    var body: some View {
        let now = Date()
        let planned = WidgetSnapshot(runs: health.runs, plan: plans.plan, weeklyGoalKm: 25, now: now).day(now)
        let plain = WidgetSnapshot(runs: health.runs, plan: nil, weeklyGoalKm: 15, now: now).day(now)
        ScrollView {
            VStack(spacing: 14) {
                tile(planned, .systemMedium, width: 338)
                tile(plain, .systemMedium, width: 338)
                HStack(spacing: 14) {
                    tile(planned, .systemSmall, width: 158)
                    tile(plain, .systemSmall, width: 158)
                }
                HStack(spacing: 14) {
                    tile(nil, .systemSmall, width: 158)
                    VStack(spacing: 14) {
                        accessory(planned, .accessoryRectangular, width: 160, height: 72)
                        accessory(planned, .accessoryCircular, width: 72, height: 72)
                    }
                }
                Text(verbatim: result).font(.caption).accessibilityIdentifier("widget-result")
            }
            .padding(12)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGray3))
        .task {
            WidgetUpdater.shared.update(runs: health.runs, plan: plans.plan, weeklyGoalKm: 25)
            result = WidgetStore.load() == nil ? "not saved" : "saved"
        }
    }

    private func tile(_ day: WidgetDay?, _ family: WidgetFamily, width: CGFloat) -> some View {
        WeekWidgetView(day: day, date: Date(), family: family)
            .padding(16)
            .frame(width: width, height: 158)
            .background(WeekWidgetView.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func accessory(_ day: WidgetDay, _ family: WidgetFamily, width: CGFloat, height: CGFloat) -> some View {
        WeekWidgetView(day: day, date: Date(), family: family)
            .frame(width: width, height: height)
            .foregroundStyle(.white)
            .padding(6)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
