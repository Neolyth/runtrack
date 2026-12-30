import RunTrackCore
import SwiftUI

/// The first screen: this week at a glance, and the button to start a run.
struct HomeView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var records: RecordsStore
    @EnvironmentObject private var reviews: MonthReviewStore
    @State private var showRecap: MonthRecap? = AppMode.isDemo && AppMode.screen == "month" ? MonthReviewStore.demo() : nil
    @AppStorage("weeklyGoalKm") private var weeklyGoalKm = 20.0
    let startRun: () -> Void
    var openPlan: () -> Void = {}
    @State private var showSettings = AppMode.isDemo && AppMode.screen == "settings"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let recap = reviews.fresh {
                        MonthRecapCard(recap: recap) { showRecap = recap }
                    }
                    if let plan = plans.plan {
                        TodayCard(plan: plan, runs: health.runs, now: Date())
                        if let feedback = plan.lastRunFeedback, Date().timeIntervalSince(feedback.date) < 86_400 {
                            RunFeedbackCard(feedback: feedback)
                        }
                    }
                    NewRecordsCard(records: records.book(for: health.runs).recentRecords(since: Date().addingTimeInterval(-3 * 86_400)))
                    weekCard
                    startButton
                    if plans.plan == nil {
                        Button(action: openPlan) {
                            HStack(spacing: 12) {
                                Image(systemName: "flag.checkered")
                                    .font(.title3)
                                    .foregroundStyle(Theme.flame)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Train for a race").font(.headline)
                                    Text("Set a goal and get a plan that adapts to you.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .card()
                        }
                        .buttonStyle(.plain)
                    }
                    lastRun
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .navigationDestination(for: UUID.self) { id in
                if let run = health.runs.first(where: { $0.id == id }) {
                    RunDetailView(run: run)
                }
            }
            .navigationDestination(for: SessionLink.self) { link in
                if let session = plans.plan?.allSessions.first(where: { $0.id == link.id }) {
                    SessionDetailView(session: session)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await health.reloadRuns() }
        }
    }

    private var weekCard: some View {
        let now = Date()
        let week = plans.plan?.week(containing: now)
        let isPlanDone = week.flatMap { plans.plan?.isComplete($0, runs: health.runs, now: now) } ?? false
        return WeekCard(runs: health.runs, goalKm: week?.plannedKm ?? weeklyGoalKm, isPlanDone: isPlanDone, now: now)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(RunFormat.greeting(at: Date()))
                    .font(.largeTitle.bold())
                Spacer()
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 40, height: 40)
                        .background(Theme.cardBackground, in: Circle())
                }
                .accessibilityLabel("Settings")
            }
        }
        .padding(.top, 12)
        .fullScreenCover(item: $showRecap) { MonthRecapView(recap: $0) }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
    }

    private var startButton: some View {
        Button(action: startRun) {
            HStack(spacing: 10) {
                Image(systemName: "figure.run")
                    .font(.title2.weight(.bold))
                Text("Start a run")
                    .font(.title3.weight(.bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: Theme.blue.opacity(0.3), radius: 12, y: 6)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var lastRun: some View {
        if let run = health.runs.first {
            SectionTitle(text: String(localized: "Last run"))
            NavigationLink(value: run.id) {
                RunCard(run: run, now: Date())
            }
            .buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("Ready when you are", systemImage: "sparkles")
                    .font(.headline)
                Text("Your first run will show up here. Start one above, or record it on your Apple Watch and it appears by itself.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .card()
        }
    }
}

/// Today's planned session, or the next one on a rest day.
struct TodayCard: View {
    let plan: TrainingPlan
    let runs: [RunSummary]
    /// Passed in, not read here: SwiftUI skips a view whose inputs are the same, so on a new day
    /// without new runs the card would keep showing yesterday's session as today's.
    let now: Date

    var body: some View {
        let statuses = plan.statuses(runs: runs, now: now)
        let today = plan.sessions(on: now).first
        let next = today ?? plan.nextSession(from: Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now)

        if let session = next {
            NavigationLink(value: SessionLink(id: session.id)) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(today == nil ? String(localized: "REST DAY · NEXT UP") : (statuses[session.id]?.run != nil ? String(localized: "TODAY · DONE") : String(localized: "TODAY")))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text("\(plan.daysToGo(from: now)) days to \(plan.goal.title)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                    HStack(spacing: 14) {
                        Image(systemName: session.kind.symbol)
                            .font(.title2.weight(.bold))
                            .frame(width: 48, height: 48)
                            .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(today == nil ? "\(session.date.formatted(.dateTime.weekday(.wide))): \(session.title)" as String : session.title)
                                .font(.title3.bold())
                            Text(session.summary)
                                .font(.subheadline)
                                .opacity(0.9)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: statuses[session.id]?.run != nil ? "checkmark.circle.fill" : "chevron.right")
                            .font(.headline)
                    }
                }
                .foregroundStyle(.white)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(session.kind.tint.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

/// Progress toward the weekly goal, the week's totals, and one bar per day.
struct WeekCard: View {
    let runs: [RunSummary]
    let goalKm: Double
    /// Every planned run of the week is done, even if the distance is a little below the goal.
    var isPlanDone = false
    /// Passed in so a new day redraws the card, see `TodayCard`.
    let now: Date

    var body: some View {
        let week = RunStats.weeklyTotals(for: runs, weeks: 1, endingAt: now).first
        let distance = week?.distanceMeters ?? 0
        let progress = isPlanDone ? 1 : goalKm > 0 ? distance / (goalKm * 1000) : 0
        let streak = RunStats.weekStreak(for: runs, endingAt: now)
        let days = RunStats.dailyDistances(for: runs, weekOf: now)

        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 20) {
                ZStack {
                    Circle()
                        .stroke(Color(.systemGray5), lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: min(1, max(0.001, progress)))
                        .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text(RunFormat.kilometersShort(distance))
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("of \(RunFormat.goalKilometers(goalKm)) km")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 118, height: 118)

                VStack(alignment: .leading, spacing: 10) {
                    Text("This week")
                        .font(.headline)
                    if progress >= 1 {
                        Label(isPlanDone ? String(localized: "All runs done") : String(localized: "Goal reached"), systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.teal)
                    } else {
                        Text("\(RunFormat.kilometersShort(max(0, goalKm * 1000 - distance))) km to go")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Label("\(week?.runCount ?? 0) runs · \(RunFormat.hoursMinutes(week?.duration ?? 0))", systemImage: "figure.run")
                        .font(.subheadline)
                    if streak > 1 {
                        Label("\(streak) week streak", systemImage: "flame.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.flame)
                    }
                }
                Spacer(minLength: 0)
            }

            DayBars(distances: days, now: now)
        }
        .card(padding: 18)
    }
}

/// Seven small bars, one per day of the current week.
private struct DayBars: View {
    let distances: [Double]
    let now: Date

    var body: some View {
        let calendar = Calendar.current
        let symbols = calendar.veryShortWeekdaySymbols
        let first = calendar.firstWeekday - 1
        let longest = max(distances.max() ?? 0, 1)
        let today = (calendar.component(.weekday, from: now) - calendar.firstWeekday + 7) % 7

        HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<7, id: \.self) { day in
                let meters = day < distances.count ? distances[day] : 0
                VStack(spacing: 6) {
                    Capsule()
                        .fill(meters > 0 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color(.systemGray5)))
                        .frame(width: 10, height: meters > 0 ? 14 + 30 * meters / longest : 10)
                        .frame(maxWidth: .infinity)
                    Text(symbols[(first + day) % 7])
                        .font(.caption2.weight(day == today ? .bold : .regular))
                        .foregroundStyle(day == today ? Color.primary : Color.secondary)
                }
            }
        }
        .frame(height: 64, alignment: .bottom)
    }
}

/// One run as a card, used on the home screen and in history.
struct RunCard: View {
    let run: RunSummary
    /// Passed in so "Today" turns into "Yesterday" on a new day, see `TodayCard`.
    let now: Date

    private var dateText: String {
        let calendar = Calendar.current
        let time = run.startDate.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(run.startDate, inSameDayAs: now) { return String(localized: "Today, \(time)") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(run.startDate, inSameDayAs: yesterday) { return String(localized: "Yesterday, \(time)") }
        return run.startDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", \(time)"
    }

    private var sourceIcon: String {
        run.sourceName.localizedCaseInsensitiveContains("watch") ? "applewatch" : "iphone"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "figure.run")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Theme.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(RunFormat.title(for: run.startDate))
                        .font(.headline)
                    Text(dateText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: sourceIcon)
                    .foregroundStyle(.tertiary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            HStack(alignment: .top, spacing: 8) {
                Metric(value: RunFormat.kilometers(run.distanceMeters), label: "km")
                Metric(value: RunFormat.duration(run.duration), label: String(localized: "time"))
                Metric(value: RunFormat.pace(run.pace), label: "min/km")
                if let heartRate = run.averageHeartRate {
                    Metric(value: String(Int(heartRate.rounded())), label: "bpm")
                }
            }
        }
        .card()
    }
}
