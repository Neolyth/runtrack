import SwiftUI

/// Shown once, before the system asks for Health and location access.
struct WelcomeView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var session: RunSession
    let onDone: () -> Void
    @State private var isWorking = false

    var body: some View {
        ZStack {
            Theme.gradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 28) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "figure.run")
                        .font(.system(size: 44, weight: .bold))
                        .frame(width: 84, height: 84)
                        .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    Text("Welcome to RunTrack")
                        .font(.largeTitle.bold())
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text("Your runs, your progress, no subscription.")
                        .font(.title3)
                        .opacity(0.9)
                }

                VStack(alignment: .leading, spacing: 20) {
                    feature(icon: "location.fill", title: "Track every run", text: "Distance, pace and route on your iPhone or straight from your Apple Watch.")
                    feature(icon: "chart.bar.fill", title: "See how you improve", text: "Weekly goals, streaks, splits and personal records.")
                    feature(icon: "heart.fill", title: "Your data stays with you", text: "Runs are kept in Apple Health. Runs you already have there show up right away.")
                }

                Spacer(minLength: 0)

                VStack(spacing: 12) {
                    Button {
                        isWorking = true
                        Task {
                            await health.requestAuthorization()
                            session.requestLocationPermission()
                            await health.reloadRuns()
                            onDone()
                        }
                    } label: {
                        Group {
                            if isWorking {
                                ProgressView()
                            } else {
                                Text("Get started")
                                    .font(.headline)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .foregroundStyle(Theme.blue)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .disabled(isWorking)
                    Text("Next, your iPhone asks whether RunTrack may use Health and your location.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .opacity(0.85)
                        .frame(maxWidth: .infinity)
                }
            }
            .foregroundStyle(.white)
            .padding(28)
        }
    }

    private func feature(icon: String, title: LocalizedStringKey, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title3)
                .frame(width: 32)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .font(.subheadline)
                    .opacity(0.9)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
