import RunTrackCore
import SwiftUI

/// The lock screen cards side by side, for demo screenshots.
struct DemoLiveView: View {
    static let runs: [LiveRunSnapshot] = {
        let now = Date()
        var plain = LiveRunSnapshot(phase: .running, distanceMeters: 4270, elapsedSeconds: 1387, at: now, averagePace: 325, lastSplit: 318)
        var intervals = plain
        intervals.step = .init(label: String(localized: "Fast"), rep: 3, repeats: 6, share: 0.45, remaining: "0:52", endsAt: now.addingTimeInterval(52))
        var turn = plain
        if let status = DemoRoutes.guideInProgress().guide.status.nextTurn {
            turn.direction = .init(headline: status.kind.title, symbolName: status.kind.symbolName, meters: 150)
        }
        var long = LiveRunSnapshot(phase: .paused, distanceMeters: 21_340, elapsedSeconds: 7384, at: now, averagePace: 346, lastSplit: 352)
        long.step = intervals.step
        long.step?.endsAt = nil
        plain.phase = .running
        let done = LiveRunSnapshot(phase: .finished, distanceMeters: 8020, elapsedSeconds: 2604, at: now, averagePace: 325, lastSplit: 311)
        return [plain, intervals, turn, long, done]
    }()

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(Array(Self.runs.enumerated()), id: \.offset) { _, run in card(run) }
            }
            .padding(12)
        }
        .background(Color(.systemGray3))
    }

    /// iOS cuts off lock screen cards taller than 160 points, so do the same here.
    private func card(_ run: LiveRunSnapshot) -> some View {
        LiveRunView(run: run)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 160)
            .background(LiveRunView.background)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
