import RunTrackCore
import SwiftUI

@main
struct RunTrackApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var health = HealthService()
    @StateObject private var session = RunSession()
    @StateObject private var strava = StravaService()
    @StateObject private var plans = PlanStore()
    @StateObject private var routes = RouteStore(demo: AppMode.isDemo)
    @StateObject private var social = SocialService(demo: AppMode.isDemo)
    @StateObject private var records = RecordsStore()
    @StateObject private var reviews = MonthReviewStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(health)
                .environmentObject(session)
                .environmentObject(strava)
                .environmentObject(plans)
                .environmentObject(routes)
                .environmentObject(social)
                .environmentObject(records)
                .environmentObject(reviews)
        }
    }
}

/// iOS starts the app in the background when the Watch has added a run, without showing a
/// screen. Listening has to start here for that run to reach the widget.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if UserDefaults.standard.bool(forKey: "onboarded") { WidgetUpdater.shared.watchForNewRuns() }
        return true
    }
}

enum AppTab: Hashable {
    case home, plan, routes, friends, progress
}

struct RootView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var session: RunSession
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var social: SocialService
    @EnvironmentObject private var records: RecordsStore
    @EnvironmentObject private var reviews: MonthReviewStore
    @EnvironmentObject private var routes: RouteStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("weeklyGoalKm") private var weeklyGoalKm = 20.0
    @State private var tab: AppTab = RootView.initialTab
    @State private var showRun = AppMode.isDemo && (AppMode.screen == "run" || AppMode.screen == "run-route")

    private static var initialTab: AppTab {
        switch AppMode.screen {
        case "history", "detail", "intervals", "intervals-2", "replay", "replay-3d", "progress", "progress-2", "progress-3", "progress-4", "progress-5", "progress-coach", "progress-coach-pace": return .progress
        case "friends", "friend", "friends-invite", "friends-intro": return .friends
        case "plan", "plan-empty", "goal", "session", "coach", "coach-memory": return .plan
        case "routes", "route-plan", "route-detail", "route-start": return .routes
        default: return .home
        }
    }

    private var showWelcome: Bool {
        AppMode.isDemo ? AppMode.screen == "welcome" : !onboarded
    }

    var body: some View {
        Group {
            if AppMode.isDemo, AppMode.screen == "live" {
                DemoLiveView()
            } else if AppMode.isDemo, AppMode.screen.hasPrefix("widget") {
                DemoWidgetView()
            } else if showWelcome {
                WelcomeView { onboarded = true }
            } else {
                tabs
            }
        }
        .tint(Theme.blue)
    }

    private func updateWidget() {
        guard health.lastLoaded != nil else { return }
        WidgetUpdater.shared.update(runs: health.runs, plan: plans.plan, weeklyGoalKm: weeklyGoalKm)
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            HomeView(startRun: { showRun = true }, openPlan: { tab = .plan })
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            PlanView()
                .tabItem { Label("Plan", systemImage: "calendar") }
                .tag(AppTab.plan)
            RoutesView(runRoute: { route in
                session.route = route
                showRun = true
            })
                .tabItem { Label("Routes", systemImage: "map.fill") }
                .tag(AppTab.routes)
            FriendsView()
                .tabItem { Label("Friends", systemImage: "person.2.fill") }
                .tag(AppTab.friends)
            TrendsView()
                .tabItem { Label("Progress", systemImage: "chart.bar.fill") }
                .tag(AppTab.progress)
        }
        .fullScreenCover(isPresented: $showRun) {
            RunView()
        }
        .onChange(of: session.presentRequested) { _, requested in
            guard requested else { return }
            session.presentRequested = false
            showRun = true
        }
        .task {
            if AppMode.isDemo {
                if AppMode.screen == "run" || AppMode.screen == "run-route" { session.loadDemoRun() }
                await records.update(runs: health.runs, routes: routes.routes, health: health)
                return
            }
            await health.requestAuthorization()
            await health.reloadRuns()
        }
        .onChange(of: health.runs) { _, runs in
            // New runs: let the plan check last week and adjust the weeks ahead.
            plans.refresh(runs: runs) { run, session in await health.sessionReview(for: run, session: session) }
            // A first guess at the max heart rate, for the coach's heart rate cues.
            if CoachVoice.maxHeartRate == nil, let estimate = HeartRateLimits.estimatedMax(age: health.age, runs: runs) {
                CoachVoice.maxHeartRate = estimate
                plans.voiceSettingsChanged()
            }
            // Rate how hard new runs were, so Apple's Training Load counts them.
            Task { await health.rateRecentRuns(maxHeartRate: CoachVoice.maxHeartRate, thresholdPace: plans.plan?.paces.threshold.middle) }
            // And share them with friends.
            Task { await social.sync(runs: runs, goal: plans.plan?.goal.title, health: health) }
            // And look for personal records in them, then write last month's review if it is due.
            Task {
                await records.update(runs: runs, routes: routes.routes, health: health)
                await reviews.refresh(runs: runs, plan: plans.plan, notes: plans.memory, book: records.book(for: runs), analyses: records.analyses)
            }
        }
        .onChange(of: health.lastLoaded) { _, _ in updateWidget() }
        .onChange(of: plans.plan) { _, _ in updateWidget() }
        .onChange(of: weeklyGoalKm) { _, _ in updateWidget() }
        .onChange(of: routes.routes.map(\.id)) { _, _ in
            // A newly saved route becomes a segment: time the runs along it.
            Task { await records.update(runs: health.runs, routes: routes.routes, health: health) }
        }
        .onChange(of: scenePhase) { _, phase in
            // Pick up runs the Watch recorded while the app was in the background.
            // Then share new runs and load what friends shared.
            if phase == .active {
                Task {
                    await health.reloadRuns()
                    await social.sync(runs: health.runs, goal: plans.plan?.goal.title, health: health)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            // Midnight passed while the app was open: reading the runs again redraws what depends on the day.
            Task { await health.reloadRuns() }
        }
        .onOpenURL { url in
            // Invite link runtrack://follow/<code>, from a message or a scanned QR code.
            guard let code = FriendCode.parse(url: url) else { return }
            tab = .friends
            social.pendingInvite = code
        }
        .alert(
            "Follow this runner?",
            isPresented: Binding(get: { social.pendingInvite != nil && social.isSetUp }, set: { if !$0 { social.pendingInvite = nil } }),
            presenting: social.pendingInvite
        ) { code in
            Button("Follow") {
                social.pendingInvite = nil
                Task { await social.follow(code: code) }
            }
            Button("Cancel", role: .cancel) { social.pendingInvite = nil }
        } message: { code in
            Text("You will see the runs of the runner with code \(FriendCode.display(code)).")
        }
    }
}
