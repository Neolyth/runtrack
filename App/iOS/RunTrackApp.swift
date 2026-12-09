import SwiftUI

@main
struct RunTrackApp: App {
    @StateObject private var health = HealthService()
    @StateObject private var session = RunSession()
    @StateObject private var strava = StravaService()
    @StateObject private var plans = PlanStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(health)
                .environmentObject(session)
                .environmentObject(strava)
                .environmentObject(plans)
        }
    }
}

enum AppTab: Hashable {
    case home, plan, history, progress, settings
}

struct RootView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var session: RunSession
    @EnvironmentObject private var plans: PlanStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("onboarded") private var onboarded = false
    @State private var tab: AppTab = RootView.initialTab
    @State private var showRun = AppMode.isDemo && AppMode.screen == "run"

    private static var initialTab: AppTab {
        switch AppMode.screen {
        case "history", "detail": return .history
        case "plan", "plan-empty", "goal", "session", "coach": return .plan
        case "progress": return .progress
        case "settings": return .settings
        default: return .home
        }
    }

    private var showWelcome: Bool {
        AppMode.isDemo ? AppMode.screen == "welcome" : !onboarded
    }

    var body: some View {
        Group {
            if showWelcome {
                WelcomeView { onboarded = true }
            } else {
                tabs
            }
        }
        .tint(Theme.blue)
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            HomeView(startRun: { showRun = true }, openPlan: { tab = .plan })
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            PlanView()
                .tabItem { Label("Plan", systemImage: "calendar") }
                .tag(AppTab.plan)
            HistoryView()
                .tabItem { Label("History", systemImage: "list.bullet") }
                .tag(AppTab.history)
            TrendsView()
                .tabItem { Label("Progress", systemImage: "chart.bar.fill") }
                .tag(AppTab.progress)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        .fullScreenCover(isPresented: $showRun) {
            RunView()
        }
        .task {
            if AppMode.isDemo {
                if AppMode.screen == "run" { session.loadDemoRun() }
                return
            }
            await health.requestAuthorization()
            await health.reloadRuns()
        }
        .onChange(of: health.runs) { _, runs in
            // New runs: let the plan check last week and adjust the weeks ahead.
            plans.refresh(runs: runs)
        }
        .onChange(of: scenePhase) { _, phase in
            // Pick up runs the Watch recorded while the app was in the background.
            if phase == .active { Task { await health.reloadRuns() } }
        }
    }
}
