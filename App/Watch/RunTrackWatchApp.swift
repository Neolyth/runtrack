import SwiftUI
import RunTrackCore

@main
struct RunTrackWatchApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 6) {
                Image(systemName: "figure.run")
                    .font(.title)
                    .foregroundStyle(.tint)
                Text("RunTrack")
                    .font(.headline)
                Text("\(Pace(secondsPerKilometer: 315).formatted) /km")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
