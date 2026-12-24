import RunTrackCore
import SwiftUI

/// Opens a planned session from a list.
struct SessionLink: Hashable {
    let id: UUID
}

extension SessionKind {
    var tint: Color {
        switch self {
        case .easy, .shakeout: return Theme.teal
        case .strides: return Color(red: 0.2, green: 0.62, blue: 0.85)
        case .long: return Theme.blue
        case .tempo, .threshold, .progression: return Theme.energy
        case .intervals: return Theme.heart
        case .racePace: return Theme.climb
        case .race: return Theme.flame
        }
    }
}

extension PlanPhase {
    var tint: Color {
        switch self {
        case .base: return Theme.teal
        case .build: return Theme.blue
        case .peak: return Theme.climb
        case .taper: return Theme.energy
        case .race: return Theme.flame
        }
    }
}

/// The training plan: goal, coach, this week, and the weeks ahead.
struct PlanView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: PlanStore
    @State private var showSetup = AppMode.isDemo && AppMode.screen == "goal"
    @State private var confirmEnd = false
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.isPreparing {
                    PreparingView()
                } else if let plan = store.plan {
                    PlanContent(plan: plan)
                } else {
                    PlanIntro { showSetup = true }
                }
            }
            .background(Theme.background)
            .navigationTitle("Plan")
            .navigationBarTitleDisplayMode(store.plan == nil ? .large : .inline)
            .toolbar {
                if store.plan != nil {
                    Menu {
                        Button { showSetup = true } label: { Label("New goal", systemImage: "target") }
                        Button(role: .destructive) { confirmEnd = true } label: { Label("End plan", systemImage: "xmark.circle") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("End this plan?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("End plan", role: .destructive) { store.endPlan() }
            } message: {
                Text("Your runs stay in Apple Health. The plan and the coach's notes are removed.")
            }
            .sheet(isPresented: $showSetup) {
                GoalSetupView()
            }
            .navigationDestination(for: SessionLink.self) { link in
                if let session = store.plan?.allSessions.first(where: { $0.id == link.id }) {
                    SessionDetailView(session: session)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let run = health.runs.first(where: { $0.id == id }) {
                    RunDetailView(run: run)
                }
            }
            .navigationDestination(for: CoachRoute.self) { _ in
                CoachChatView()
            }
            .onAppear(perform: openDemoScreen)
        }
    }

    private func openDemoScreen() {
        guard AppMode.isDemo, path.isEmpty, let plan = store.plan else { return }
        switch AppMode.screen {
        case "session":
            let ahead = plan.allSessions.filter { $0.kind.isQuality && $0.date >= Calendar.current.startOfDay(for: Date()) }
            if let session = ahead.first(where: { SessionOutline(steps: $0.steps).hasRepeats }) ?? ahead.first {
                path.append(SessionLink(id: session.id))
            }
        case "coach":
            path.append(CoachRoute())
        default:
            break
        }
    }
}

struct CoachRoute: Hashable {}

/// Shown before there is a plan.
private struct PlanIntro: View {
    let start: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "flag.checkered")
                        .font(.system(size: 34, weight: .bold))
                    Text("Train for a race")
                        .font(.title.bold())
                    Text("Pick a race and a date. RunTrack looks at your runs in Apple Health, finds what to build on and what to work on, and builds a plan week by week up to race day.")
                        .font(.subheadline)
                        .opacity(0.9)
                }
                .foregroundStyle(.white)
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                Button(action: start) {
                    Label("Set a goal", systemImage: "target")
                        .font(.headline)
                        .foregroundStyle(Theme.blue)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 14) {
                    IntroRow(icon: "waveform.path.ecg", title: "Starts where you are", text: "Weekly distance, long runs, pace and heart rate from your history.")
                    IntroRow(icon: "calendar", title: "A plan that adapts", text: "Each week it checks what you actually ran and adjusts the next weeks.")
                    IntroRow(icon: "applewatch", title: "On your wrist", text: "Today's session shows on your Apple Watch, with each step and pace.")
                    IntroRow(icon: "sparkles", title: "A coach to ask", text: "Claude explains the plan and answers your questions.")
                }
                .card(padding: 18)

            }
            .padding()
        }
    }
}

private struct IntroRow: View {
    let icon: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.blue)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlanContent: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var store: PlanStore
    let plan: TrainingPlan

    var body: some View {
        let now = Date()
        let statuses = plan.statuses(runs: health.runs, now: now)
        let thisWeek = plan.week(containing: now)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GoalHeader(plan: plan, now: now)
                if store.builtBeforeDataCheck {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Rebuild your plan", systemImage: "arrow.clockwise.circle.fill")
                            .font(.headline)
                            .foregroundStyle(Theme.blue)
                        Text("This plan was made before the app merged runs saved twice (for example by Strava and Runna). Rebuild it so your coach checks your runs and starts from your real distance. Your goal stays the same.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Rebuild with the same goal") {
                            store.createPlan(goal: plan.goal, runs: health.runs, duplicates: health.duplicates)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.blue)
                    }
                    .card()
                }
                PhaseStrip(plan: plan, current: thisWeek?.number)
                CoachCard(plan: plan)
                if let feedback = plan.lastRunFeedback, now.timeIntervalSince(feedback.date) < 3 * 86_400 {
                    RunFeedbackCard(feedback: feedback)
                } else if store.isFollowingUp {
                    RunFeedbackCard(feedback: nil)
                }

                if let week = thisWeek {
                    let done = plan.kilometersRun(in: week, runs: health.runs)
                    SectionTitle(text: String(localized: "This week"), detail: String(localized: "\(RunFormat.kilometersShort(done * 1000)) of \(String(format: "%.0f", week.plannedKm)) km"))
                    WeekSessions(week: week, statuses: statuses)
                    if week.isRecoveryWeek {
                        Label("Easier week: lower distance so your body absorbs the work.", systemImage: "leaf.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.teal)
                    }
                }

                if let note = plan.adjustments.last {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(Theme.blue)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Plan adjusted").font(.subheadline.weight(.semibold))
                            Text(note.text).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .card()
                }

                AssessmentCard(plan: plan)

                SectionTitle(text: String(localized: "Weeks ahead"))
                ForEach(plan.weeks.filter { $0.startDate > now }) { week in
                    WeekCardRow(week: week)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .refreshable { await health.reloadRuns() }
    }
}

private struct GoalHeader: View {
    let plan: TrainingPlan
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(plan.goal.distance.name.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(plan.goal.title)
                .font(.largeTitle.bold())
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            HStack(spacing: 16) {
                Label(plan.goal.raceDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()), systemImage: "calendar")
                if let target = plan.goal.targetTime {
                    Label(RunFormat.duration(target), systemImage: "stopwatch")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                let days = plan.daysToGo(from: now)
                Text("\(days)")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.gradient)
                (days == 1 ? Text("day to go") : Text("days to go"))
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
        .padding(.top, 8)
    }
}

/// One small bar per week, colored by phase, with this week marked.
private struct PhaseStrip: View {
    let plan: TrainingPlan
    let current: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 3) {
                let top = max(plan.weeks.map(\.plannedKm).max() ?? 1, 1)
                ForEach(plan.weeks) { week in
                    let isCurrent = week.number == current
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(week.phase.tint.opacity(current.map { week.number < $0 } ?? false ? 0.35 : 1))
                        .frame(height: 10 + 36 * (week.phase == .race ? 1 : week.plannedKm / top))
                        .overlay(alignment: .top) {
                            if isCurrent {
                                Circle().fill(Color.primary).frame(width: 5, height: 5).offset(y: -9)
                            }
                        }
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 56, alignment: .bottom)
            HStack {
                if let current, let week = plan.weeks.first(where: { $0.number == current }) {
                    Text("Week \(current) of \(plan.weeks.count) · ").foregroundStyle(.secondary)
                        + Text(week.phase.name).foregroundStyle(week.phase.tint).bold()
                }
                Spacer()
                InfoButton(topic: .phases)
            }
            .font(.caption)
            // What the colors mean.
            HStack(spacing: 12) {
                ForEach([PlanPhase.base, .build, .peak, .taper], id: \.self) { phase in
                    if plan.weeks.contains(where: { $0.phase == phase }) {
                        HStack(spacing: 4) {
                            Circle().fill(phase.tint).frame(width: 7, height: 7)
                            Text(phase.name).lineLimit(1)
                        }
                    }
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            if let current, let week = plan.weeks.first(where: { $0.number == current }) {
                Text(week.phase.purpose)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

private struct CoachCard: View {
    @EnvironmentObject private var store: PlanStore
    @State private var expanded = false
    let plan: TrainingPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Your coach", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(Theme.climb)
                Spacer()
                if store.isReviewing { ProgressView() }
            }
            if let note = plan.coachNote {
                Text(note)
                    .font(.subheadline)
                    .lineLimit(expanded ? nil : 5)
                    .fixedSize(horizontal: false, vertical: true)
                Button(expanded ? String(localized: "Less") : String(localized: "More")) { withAnimation { expanded.toggle() } }
                    .font(.subheadline.weight(.semibold))
            } else if store.isReviewing {
                Text("Looking at your runs and your plan…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            NavigationLink(value: CoachRoute()) {
                HStack {
                    Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    Text("Ask the coach")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Theme.climb.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .card()
    }
}

struct WeekSessions: View {
    let week: PlanWeek
    let statuses: [UUID: SessionStatus]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(week.sessions.enumerated()), id: \.element.id) { index, session in
                NavigationLink(value: SessionLink(id: session.id)) {
                    SessionRow(session: session, status: statuses[session.id] ?? .upcoming)
                }
                .buttonStyle(.plain)
                if index < week.sessions.count - 1 {
                    Divider().padding(.leading, 58)
                }
            }
        }
        .padding(.vertical, 6)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct SessionRow: View {
    let session: PlannedSession
    let status: SessionStatus

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(session.kind.tint.opacity(status == .missed ? 0.12 : 0.18))
                Image(systemName: session.kind.symbol)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(session.kind.tint.opacity(status == .missed ? 0.5 : 1))
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(status == .today ? Theme.blue : Color.secondary)
                    if status == .today {
                        Text("TODAY").font(.caption2.weight(.bold)).foregroundStyle(Theme.blue)
                    }
                }
                Text(session.title)
                    .font(.subheadline.weight(.semibold))
                    .strikethrough(status == .missed, color: .secondary)
                    .foregroundStyle(status == .missed ? Color.secondary : Color.primary)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            statusIcon
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private var statusText: String {
        if let run = status.run {
            return "\(RunFormat.kilometers(run.distanceMeters)) km · \(RunFormat.pace(run.pace)) /km"
        }
        return session.summary
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch status {
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.teal)
        case .missed:
            Image(systemName: "minus.circle").font(.title3).foregroundStyle(.tertiary)
        default:
            Text(String(format: session.distanceKm == session.distanceKm.rounded() ? "%.0f km" : "%.1f km", locale: Locale.current, session.distanceKm))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

/// Shown while the coach checks the runs before the first weeks are built.
private struct PreparingView: View {
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView().controlSize(.large)
            Text("Your coach is checking your runs")
                .font(.title3.weight(.semibold))
            Text("Looking for runs saved twice by different apps, walks logged as runs and GPS errors, so the plan starts from where you really are.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

/// The coach's words on the latest run, and what changed in the plan because of it.
struct RunFeedbackCard: View {
    @EnvironmentObject private var store: PlanStore
    let feedback: RunFeedback?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "figure.run.circle.fill")
                .font(.title2)
                .foregroundStyle(Theme.climb)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("After your run").font(.subheadline.weight(.semibold))
                    Spacer()
                    if store.isFollowingUp { ProgressView() }
                }
                if let feedback {
                    Text(feedback.text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Your coach is looking at your latest run…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .card()
    }
}

private struct AssessmentCard: View {
    let plan: TrainingPlan

    var body: some View {
        let a = plan.assessment
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Where you're at").font(.headline)
                Spacer()
                InfoButton(topic: .assessment)
            }
            HStack(alignment: .top, spacing: 8) {
                Metric(value: String(format: "%.0f", a.weeklyKmLast4), label: String(localized: "km / week"))
                Metric(value: String(format: "%.1f", locale: Locale.current, a.longestRunKm), label: String(localized: "longest km"))
                Metric(value: a.predictedTime.map(RunFormat.duration) ?? "–", label: String(localized: "\(plan.goal.distance.name) today"))
            }
            ForEach(a.findings) { finding in
                FindingRow(finding: finding)
            }
            Text(a.bestEffortDescription.map { String(localized: "From your runs in Apple Health over the last 12 weeks; fitness estimated from \($0).") } ?? String(localized: "From your runs in Apple Health over the last 12 weeks."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }
}

struct FindingRow: View {
    let finding: Finding

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: finding.area == .data ? "checklist" : finding.kind == .strength ? "checkmark.seal.fill" : "scope")
                .font(.headline)
                .foregroundStyle(finding.area == .data ? Theme.blue : finding.kind == .strength ? Theme.teal : Theme.energy)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.title).font(.subheadline.weight(.semibold))
                Text(finding.detail).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct WeekCardRow: View {
    let week: PlanWeek
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Week \(week.number)").font(.headline)
                        Text(week.startDate.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 74, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(week.isRecoveryWeek ? String(localized: "\(week.phase.name) · easier") : week.phase.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(week.phase.tint)
                        HStack(spacing: 4) {
                            ForEach(week.sessions) { session in
                                Capsule()
                                    .fill(session.kind.tint)
                                    .frame(width: max(8, CGFloat(session.distanceKm) * 3), height: 6)
                            }
                        }
                    }
                    Spacer()
                    Text(String(format: "%.0f km", week.plannedKm))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(week.sessions) { session in
                    NavigationLink(value: SessionLink(id: session.id)) {
                        HStack {
                            Text(session.date.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .leading)
                            Circle().fill(session.kind.tint).frame(width: 8, height: 8)
                            Text(session.title).font(.subheadline)
                            Spacer()
                            Text(String(format: "%.1f km", locale: Locale.current, session.distanceKm))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card(padding: 14)
    }
}
