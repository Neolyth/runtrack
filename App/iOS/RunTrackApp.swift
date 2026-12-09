import SwiftUI

@main
struct RunTrackApp: App {
    @StateObject private var health = HealthService()
    @StateObject private var session = RunSession()
    @StateObject private var strava = StravaService()
    @StateObject private var routes = RouteStore(demo: AppMode.isDemo)

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(health)
                .environmentObject(session)
                .environmentObject(strava)
                .environmentObject(routes)
        }
    }
}

enum AppTab: Hashable {
    case home, routes, history, progress, settings
}

struct RootView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var session: RunSession
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("onboarded") private var onboarded = false
    @State private var tab: AppTab = RootView.initialTab
    @State private var showRun = AppMode.isDemo && (AppMode.screen == "run" || AppMode.screen == "run-route")

    private static var initialTab: AppTab {
        switch AppMode.screen {
        case "history", "detail": return .history
        case "progress": return .progress
        case "settings": return .settings
        case "routes", "route-plan", "route-detail": return .routes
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
            HomeView(startRun: { showRun = true })
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            RoutesView(runRoute: { route in
                session.route = route
                showRun = true
            })
                .tabItem { Label("Routes", systemImage: "map.fill") }
                .tag(AppTab.routes)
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
                if AppMode.screen == "run" || AppMode.screen == "run-route" { session.loadDemoRun() }
                return
            }
            await health.requestAuthorization()
            await health.reloadRuns()
        }
        .onChange(of: scenePhase) { _, phase in
            // Pick up runs the Watch recorded while the app was in the background.
            if phase == .active { Task { await health.reloadRuns() } }
        }
    }
}
