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

/// The run part by part: warm up, every repeat, every break, cool down, with one thing to do next time.
struct SessionReviewCard: View {
    let review: SessionReview
    /// Places the parts on the track, for their climb. Nil without GPS.
    var profile: TrackProfile?
    @State private var repeatsOnly = false

    var body: some View {
        let phases = review.phases(on: profile)
        let efforts = phases.filter { phase in review.efforts.contains { $0.start == phase.step.start && $0.step.id == phase.step.step.id } }
        let shown = repeatsOnly ? efforts : phases
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: review.headline)
                .font(.headline)
            if efforts.count < phases.count, review.hasRepeats {
                Picker("Parts shown", selection: $repeatsOnly) {
                    Text("All parts").tag(false)
                    Text("Only the fast ones").tag(true)
                }
                .pickerStyle(.segmented)
            }
            let hasHeight = shown.contains { $0.elevationChange != nil }
            let hasHeart = shown.contains { $0.step.averageHeartRate != nil }
            VStack(spacing: 8) {
                TableHeader(height: hasHeight, heart: hasHeart, trailing: 22)
                ForEach(shown) { phase in
                    row(phase, among: shown, hasHeight: hasHeight, hasHeart: hasHeart)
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

    private func row(_ phase: RunPhase, among shown: [RunPhase], hasHeight: Bool, hasHeart: Bool) -> some View {
        let part = phase.step
        let paces = shown.compactMap { $0.step.pace?.secondsPerKilometer }
        let fast = part.step.kind == .run
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    if part.position.repeats > 1, fast {
                        Text(verbatim: "\(part.position.rep)").monospacedDigit()
                    }
                    Text(verbatim: part.step.label)
                }
                .font(.subheadline.weight(fast ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Text(verbatim: "\(length(part.meters)) · \(RunFormat.duration(part.seconds))")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 88, alignment: .leading)
            PaceBar(pace: part.pace?.secondsPerKilometer, among: paces, fill: AnyShapeStyle(fast ? color(part.verdict).opacity(part.completed ? 0.85 : 0.4) : Color(.systemGray4)))
            Text(verbatim: part.pace?.formatted ?? "–")
                .font(.subheadline.weight(fast ? .semibold : .regular).monospacedDigit())
                .frame(width: 44, alignment: .trailing)
            TableNumbers(elevationChange: phase.elevationChange, heartRate: part.averageHeartRate, height: hasHeight, heart: hasHeart)
            Group {
                if fast, part.verdict != .none {
                    Image(systemName: icon(part.verdict))
                        .foregroundStyle(color(part.verdict))
                        .accessibilityLabel(meaning(part.verdict))
                } else {
                    Color.clear
                }
            }
            .font(.caption.weight(.bold))
            .frame(width: 14, height: 14)
        }
        .foregroundStyle(fast ? .primary : .secondary)
    }

    /// "75 m", "1.2 km".
    private func length(_ meters: Double) -> String {
        meters < 995 ? "\(Int((meters / 5).rounded()) * 5) m" : String(format: "%.1f km", locale: Locale.current, meters / 1000)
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
    /// The heading for this review: "Repeats" makes sense only when there were some.
    var sectionTitle: String { isDetected ? String(localized: "Fast parts") : hasRepeats ? String(localized: "Repeats") : String(localized: "Session parts") }
    var targetText: String? {
        guard let target = efforts.first?.step.pace, efforts.allSatisfy({ $0.step.pace == target }) else { return nil }
        return String(localized: "target \(target.formatted) /km")
    }
}
