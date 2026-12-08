import MapKit
import RunTrackCore
import SwiftUI

/// Start a run, watch it live, and finish it.
struct RunView: View {
    @EnvironmentObject private var session: RunSession
    @EnvironmentObject private var health: HealthService
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var confirmFinish = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Map(position: $camera) {
                    UserAnnotation()
                    if session.coordinates.count > 1 {
                        MapPolyline(coordinates: session.coordinates)
                            .stroke(.tint, lineWidth: 5)
                    }
                }
                .mapControls { MapUserLocationButton() }

                VStack(spacing: 20) {
                    if session.state == .idle {
                        idleControls
                    } else {
                        stats
                        if let last = session.tracker.splits.last {
                            Text("Kilometer \(last.kilometer) in \(last.pace.formatted)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        controls
                    }
                }
                .padding()
            }
            .navigationTitle("Run")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { session.requestLocationPermission() }
            .confirmationDialog("Finish this run?", isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("Finish and save") {
                    Task { await session.finish(savingTo: health) }
                }
                Button("Keep running", role: .cancel) {}
            }
        }
    }

    private var idleControls: some View {
        VStack(spacing: 12) {
            if session.locationDenied {
                Text("Location access is off. Turn it on for RunTrack in Settings to record a route.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                session.start()
            } label: {
                Text("Start run")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var stats: some View {
        HStack(alignment: .top) {
            StatView(title: "Distance", value: RunFormat.kilometers(session.tracker.distanceMeters), unit: "km")
            StatView(title: "Time", value: RunFormat.duration(session.elapsed), unit: nil)
            StatView(title: "Avg pace", value: RunFormat.pace(session.pace), unit: "/km")
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch session.state {
        case .running:
            Button {
                session.pause()
            } label: {
                Label("Pause", systemImage: "pause.fill")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        case .paused:
            HStack(spacing: 12) {
                Button {
                    session.resume()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                Button(role: .destructive) {
                    confirmFinish = true
                } label: {
                    Label("Finish", systemImage: "stop.fill")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
            }
        case .finished:
            VStack(spacing: 12) {
                if session.isSaving {
                    ProgressView("Saving to Apple Health")
                } else if let error = session.saveError {
                    Text("Could not save to Apple Health: \(error)")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                } else {
                    Label("Saved to Apple Health", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Button("Done") { session.reset() }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.isSaving)
            }
        case .idle:
            EmptyView()
        }
    }
}

/// One big number with a caption, used on the live screen and in run details.
struct StatView: View {
    let title: String
    let value: String
    let unit: String?

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
