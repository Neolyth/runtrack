import SwiftUI

@main
struct RunTrackApp: App {
    @StateObject private var health = HealthService()
    @StateObject private var session = RunSession()

    var body: some Scene {
        WindowGroup {
            TabView {
                RunView()
                    .tabItem { Label("Run", systemImage: "figure.run") }
                HistoryView()
                    .tabItem { Label("History", systemImage: "list.bullet") }
                TrendsView()
                    .tabItem { Label("Progress", systemImage: "chart.bar.fill") }
            }
            .environmentObject(health)
            .environmentObject(session)
            .task {
                await health.requestAuthorization()
                await health.reloadRuns()
            }
        }
    }
}
