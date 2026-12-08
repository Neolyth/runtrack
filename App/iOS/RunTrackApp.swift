import SwiftUI
import RunTrackCore

@main
struct RunTrackApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "figure.run")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("RunTrack")
                .font(.largeTitle.bold())
            Text("Sample pace: \(Pace(secondsPerKilometer: 315).formatted) /km")
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
