import RunTrackCore
import SwiftUI

/// One planned session: what to do, why, and each step with its pace.
struct SessionDetailView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: PlanStore
    let session: PlannedSession

    var body: some View {
        let status = store.plan?.statuses(runs: health.runs, now: Date())[session.id] ?? .upcoming
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: session.kind.symbol)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(session.kind.tint.gradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(session.title)
                                .font(.title2.bold())
                        }
                    }
                    Text(session.summary)
                        .font(.body)
                    HStack(spacing: 8) {
                        Metric(value: String(format: "%.1f", locale: Locale.current, session.distanceKm), label: "km")
                        if let time = estimatedTime {
                            Metric(value: RunFormat.hoursMinutes(time), label: String(localized: "about"))
                        }
                        if let pace = mainPace {
                            Metric(value: pace.formatted, label: "min/km")
                        }
                    }
                    .padding(.top, 4)
                }
                .card(padding: 18)

                statusCard(status)

                VStack(alignment: .leading, spacing: 6) {
                    Label("Why this session", systemImage: "lightbulb.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.flame)
                    Text(session.purpose)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .card()

                if session.steps.count > 1 || session.steps.first?.pace != nil {
                    SectionTitle(text: String(localized: "Steps"))
                    VStack(spacing: 0) {
                        ForEach(Array(session.steps.enumerated()), id: \.element.id) { index, step in
                            StepRow(step: step, tint: session.kind.tint)
                            if index < session.steps.count - 1 { Divider().padding(.leading, 40) }
                        }
                    }
                    .padding(.vertical, 4)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }

                Label("Start this session on your Apple Watch: it shows each step, its pace, and taps your wrist when the next one begins.", systemImage: "applewatch")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var mainPace: PaceRange? {
        session.steps.first { $0.kind == .run }?.pace
    }

    private var estimatedTime: Double? {
        var total = 0.0
        for step in session.steps {
            if let seconds = step.seconds {
                total += seconds
            } else if let meters = step.meters, let pace = step.pace {
                total += meters / 1000 * (pace.fast + pace.slow) / 2
            }
        }
        return total > 0 ? total : nil
    }

    @ViewBuilder
    private func statusCard(_ status: SessionStatus) -> some View {
        switch status {
        case .done(let run):
            NavigationLink(value: run.id) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Theme.teal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Done").font(.headline)
                        Text("\(RunFormat.kilometers(run.distanceMeters)) km in \(RunFormat.duration(run.duration)) · \(RunFormat.pace(run.pace)) /km")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .card()
            }
            .buttonStyle(.plain)
        case .missed:
            Label("Missed. No problem: the plan takes it into account next week.", systemImage: "arrow.uturn.forward")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .card()
        default:
            EmptyView()
        }
    }
}

private struct StepRow: View {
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
