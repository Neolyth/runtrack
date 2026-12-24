import RunTrackCore
import SwiftUI

/// A session's steps, with repeated ones shown once: "Repeat 6 times: 800 m fast, 1:30 jog".
struct SessionOutlineCard: View {
    let steps: [WorkoutStep]
    let tint: Color

    var body: some View {
        let blocks = SessionOutline(steps: steps).blocks
        VStack(spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if block.repeats > 1 {
                    repeated(block)
                } else {
                    rows(block)
                }
                if index < blocks.count - 1, block.repeats == 1, blocks[index + 1].repeats == 1 {
                    Divider().padding(.leading, 40)
                }
            }
        }
        .padding(.vertical, 4)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func repeated(_ block: StepBlock) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Repeat \(block.repeats) times", systemImage: "repeat")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 14)
                .padding(.top, 10)
            rows(block)
            if block.skipLastRecovery, block.steps.last?.kind == .recover {
                Text("No break after the last one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .leading) {
            Capsule().fill(tint).frame(width: 4).padding(.vertical, 10)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private func rows(_ block: StepBlock) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(block.steps.enumerated()), id: \.offset) { index, step in
                StepRow(step: step, tint: tint)
                if index < block.steps.count - 1 { Divider().padding(.leading, 40) }
            }
        }
    }
}

struct StepRow: View {
    let step: WorkoutStep
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(step.kind == .run ? tint : Color(.systemGray4))
                .frame(width: 10, height: 10)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.label).font(.subheadline.weight(step.kind == .run ? .semibold : .regular))
                if let pace = step.pace {
                    Text("\(pace.formatted) /km").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                } else if step.kind == .recover {
                    Text("Easy jog or walk").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(step.lengthText)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// How each repeat went against its target, and one thing to do next time.
struct SessionReviewCard: View {
    let review: SessionReview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: review.headline)
                .font(.headline)
            VStack(spacing: 9) {
                ForEach(Array(review.efforts.enumerated()), id: \.offset) { _, effort in
                    row(effort)
                }
            }
            if !review.notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(review.notes, id: \.self) { note in
                        Text(verbatim: note)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let tip = review.nextTime {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Next time", systemImage: "lightbulb.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.flame)
                    Text(verbatim: tip)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.flame.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if review.isEstimate {
                Text("Worked out from the GPS track, so times can be a few seconds off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var paces: [Double] { review.efforts.compactMap { $0.pace?.secondsPerKilometer } }

    private func row(_ effort: RecordedStep) -> some View {
        let fastest = paces.min() ?? 1, slowest = paces.max() ?? 1
        // Faster repeats get longer bars, as on the splits card. Close paces look close.
        let spread = max(slowest - fastest, 30)
        let pace = effort.pace?.secondsPerKilometer ?? slowest
        let fraction = 1 - 0.55 * (pace - fastest) / spread
        return HStack(spacing: 10) {
            name(effort)
            GeometryReader { proxy in
                Capsule()
                    .fill(color(effort.verdict).opacity(effort.completed ? 0.8 : 0.35))
                    .frame(width: max(8, proxy.size.width * fraction))
            }
            .frame(height: 12)
            if let heartRate = effort.averageHeartRate {
                HStack(spacing: 2) {
                    Text(verbatim: "\(Int(heartRate.rounded()))").monospacedDigit()
                    Image(systemName: "heart.fill").font(.system(size: 8)).foregroundStyle(Theme.heart)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Text(verbatim: effort.pace?.formatted ?? "–")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .frame(width: 44, alignment: .trailing)
            Image(systemName: icon(effort.verdict))
                .font(.caption.weight(.bold))
                .foregroundStyle(color(effort.verdict))
                .frame(width: 14)
                .accessibilityLabel(meaning(effort.verdict))
        }
    }

    /// The repeat's number, with the step's name when one repeat holds several efforts.
    @ViewBuilder
    private func name(_ effort: RecordedStep) -> some View {
        let named = Set(review.efforts.map(\.step.label)).count > 1 || !review.hasRepeats
        HStack(spacing: 6) {
            if effort.position.repeats > 1 {
                Text(verbatim: "\(effort.position.rep)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 20, alignment: .trailing)
            }
            if named {
                Text(verbatim: effort.step.label)
                    .lineLimit(1)
                    .frame(width: 76, alignment: .leading)
            }
        }
        .font(.subheadline)
    }

    private func color(_ verdict: SessionGuide.PaceFeedback) -> Color {
        switch verdict {
        case .onPace: return Theme.teal
        case .tooFast, .tooSlow: return Theme.flame
        case .none: return Theme.blue
        }
    }

    private func icon(_ verdict: SessionGuide.PaceFeedback) -> String {
        switch verdict {
        case .onPace: return "checkmark"
        case .tooFast: return "hare.fill"
        case .tooSlow: return "tortoise.fill"
        case .none: return "minus"
        }
    }

    private func meaning(_ verdict: SessionGuide.PaceFeedback) -> Text {
        switch verdict {
        case .onPace: return Text("On pace")
        case .tooFast: return Text("Faster than the target")
        case .tooSlow: return Text("Slower than the target")
        case .none: return Text("No pace target")
        }
    }
}

extension SessionReview {
    /// The heading for this review: "6 repeats" makes sense only when there were some.
    var sectionTitle: String { hasRepeats ? String(localized: "Repeats") : String(localized: "Session parts") }
    var targetText: String? {
        guard let target = efforts.first?.step.pace, efforts.allSatisfy({ $0.step.pace == target }) else { return nil }
        return String(localized: "target \(target.formatted) /km")
    }
}
