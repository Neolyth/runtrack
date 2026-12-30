import MapKit
import RunTrackCore
import SwiftUI

/// Start a run, watch it live, and finish it. Shown full screen over the tabs.
struct RunView: View {
    @EnvironmentObject private var session: RunSession
    @EnvironmentObject private var health: HealthService
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition = AppMode.isDemo ? .automatic : .userLocation(fallback: .automatic)
    @State private var confirmFinish = false
    @State private var playing: ReplayItem?

    var body: some View {
        ZStack(alignment: .bottom) {
            Map(position: $camera) {
                UserAnnotation()
                if let route = session.route {
                    MapPolyline(coordinates: route.coordinates)
                        .stroke(Theme.teal.opacity(0.55), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    if let start = route.coordinates.first {
                        Annotation("Start", coordinate: start) {
                            Image(systemName: "flag.fill")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(Theme.teal, in: Circle())
                        }
                    }
                }
                // Straight to the route, while heading to it or off it.
                if let line = session.guidance?.lineToTarget(from: session.coordinates.last.map(GeoPoint.init)) {
                    MapPolyline(coordinates: line.map(\.coordinate))
                        .stroke(Theme.teal, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 8]))
                }
                if session.coordinates.count > 1 {
                    MapPolyline(coordinates: session.coordinates)
                        .stroke(Theme.blue, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
            }
            .mapControls { MapUserLocationButton() }
            .safeAreaPadding(.bottom, 300)

            panel
        }
        .overlay(alignment: .top) {
            if let guidance = session.guidance, session.state != .idle {
                NavigationBanner(status: guidance)
                    .padding(.horizontal, 12)
            }
        }
        .overlay(alignment: .topLeading) {
            if session.state == .idle {
                Button {
                    session.route = nil
                    session.plannedSession = nil
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                }
                .padding(.leading, 16)
                .accessibilityLabel("Close")
            }
        }
        .onAppear {
            if session.route != nil { camera = .automatic }
            if !AppMode.isDemo {
                session.requestLocationPermission()
                session.warmUpVoice()
            }
        }
        .confirmationDialog("Finish this run?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish and save") {
                Task { await session.finish(savingTo: health) }
            }
            Button("Keep running", role: .cancel) {}
        }
        .fullScreenCover(item: $playing) { ReplayView(replay: $0.replay) }
        .interactiveDismissDisabled(session.state != .idle)
    }

    private var panel: some View {
        VStack(spacing: 18) {
            switch session.state {
            case .idle:
                idle
            case .running, .paused:
                liveStats
                controls
            case .finished:
                liveStats
                finished
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var idle: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text("Ready to run?")
                    .font(.title2.bold())
                Text(session.locationDenied
                     ? String(localized: "Location access is off. Turn it on for RunTrack in Settings to record your route.")
                     : session.route != nil
                     ? String(localized: "You'll hear each turn through your earbuds. Wait a moment for a good GPS signal, then go.")
                     : String(localized: "Wait a moment outdoors for a good GPS signal, then go."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let planned = session.plannedSession {
                plannedChip(planned)
            }
            if let route = session.route {
                routeChip(route)
            }
            bigButton(title: "Start", icon: "play.fill", style: AnyShapeStyle(Theme.gradient)) {
                session.start()
            }
        }
    }

    private func plannedChip(_ planned: PlannedSession) -> some View {
        HStack(spacing: 12) {
            Image(systemName: planned.kind.symbol)
                .font(.title3)
                .foregroundStyle(planned.kind.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(planned.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(planned.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                session.plannedSession = nil
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .accessibilityLabel("Run without the session")
        }
        .foregroundStyle(.primary)
        .padding(12)
        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func routeChip(_ route: Route) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                .font(.title3)
                .foregroundStyle(Theme.teal)
            VStack(alignment: .leading, spacing: 1) {
                Text(route.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(RunFormat.kilometers(route.distanceMeters)) km · \(Int(route.ascentMeters)) m climb")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                session.voiceOn.toggle()
            } label: {
                Image(systemName: session.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .accessibilityLabel(session.voiceOn ? Text("Spoken directions on") : Text("Spoken directions off"))
            Button {
                session.route = nil
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 36, height: 36)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .accessibilityLabel("Run without the route")
        }
        .foregroundStyle(.primary)
        .padding(12)
        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var liveStats: some View {
        VStack(spacing: 14) {
            if session.state == .paused {
                Text("PAUSED")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.flame)
            }
            if let steps = session.sessionGuide, session.state != .finished {
                StepBanner(guide: steps, elapsed: session.elapsed, meters: session.tracker.distanceMeters) {
                    session.skipStep()
                }
            }
            VStack(spacing: -4) {
                Text(RunFormat.kilometers(session.tracker.distanceMeters))
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("kilometers")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top) {
                centered(value: RunFormat.duration(session.elapsed), label: "time")
                centered(value: RunFormat.pace(session.pace), label: "avg pace /km")
                centered(value: session.tracker.splits.last.map { $0.pace.formatted } ?? "–:––", label: "last km")
            }
        }
    }

    private func centered(value: String, label: LocalizedStringKey) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var controls: some View {
        if session.state == .running {
            bigButton(title: "Pause", icon: "pause.fill", style: AnyShapeStyle(Theme.flame)) {
                session.pause()
            }
        } else {
            HStack(spacing: 12) {
                bigButton(title: "Finish", icon: "stop.fill", style: AnyShapeStyle(Theme.heart)) {
                    confirmFinish = true
                }
                bigButton(title: "Resume", icon: "play.fill", style: AnyShapeStyle(Theme.gradient)) {
                    session.resume()
                }
            }
        }
    }

    private var finished: some View {
        VStack(spacing: 14) {
            if session.isSaving {
                ProgressView("Saving to Apple Health")
            } else if let error = session.saveError {
                Text("Could not save to Apple Health: \(error)")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            } else {
                Label("Nice work. Saved to Apple Health.", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.teal)
            }
            if let review = session.review {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: review.headline).font(.headline)
                    if let tip = review.nextTime {
                        Text(verbatim: tip)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if !session.isSaving, session.tracker.distanceMeters >= 100 {
                Button {
                    let profile = TrackProfile(track: session.tracker.points, measuredDistance: session.tracker.distanceMeters)
                    playing = RunReplay(profile: profile).map(ReplayItem.init)
                } label: {
                    Label("Watch the replay", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 18))
            }
            bigButton(title: "Done", icon: "checkmark", style: AnyShapeStyle(Theme.gradient)) {
                session.reset()
                dismiss()
            }
            .disabled(session.isSaving)
        }
    }

    private func bigButton(title: LocalizedStringKey, icon: String, style: AnyShapeStyle, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(style, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Next turn at the top of the run screen, like a navigation app.
struct NavigationBanner: View {
    let status: GuidanceStatus

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: status.symbolName)
                .font(.system(size: 34, weight: .bold))
                .rotationEffect(.degrees(status.arrowRotation))
                .animation(.easeInOut(duration: 0.4), value: status.arrowRotation)
                .frame(width: 56, height: 56)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                if let meters = status.metersToNextTurn, !status.isOffRoute, !status.isApproaching, !status.isFinished {
                    Text(distanceText(meters))
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .monospacedDigit()
                }
                Text(status.headline)
                    .font(.headline)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .opacity(0.85)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                Text(RunFormat.kilometers(status.remainingMeters))
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text("km left")
                    .font(.caption2)
                    .opacity(0.8)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private var background: AnyShapeStyle {
        status.isOffRoute ? AnyShapeStyle(Theme.flame) : AnyShapeStyle(Theme.gradient)
    }

    private var detail: String? {
        if status.isOffRoute { return String(localized: "\(Int(status.metersFromRoute)) m from the route") }
        if status.isApproaching { return String(localized: "\(Int(status.metersFromRoute)) m away") }
        return status.nextTurn?.street.map { String(localized: "onto \($0)") }
    }

    private func distanceText(_ meters: Double) -> String {
        meters >= 1000 ? String(format: "%.1f km", locale: Locale.current, meters / 1000) : "\(GuidanceCue.rounded(meters)) m"
    }
}

/// The step of a plan session the runner is on, with what is left and the target pace.
struct StepBanner: View {
    let guide: SessionGuide
    let elapsed: Double
    let meters: Double
    let skip: () -> Void

    var body: some View {
        if let step = guide.current {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if let here = guide.repeatPosition {
                        Text(verbatim: "\(here.rep)/\(here.repeats)")
                            .font(.headline)
                            .monospacedDigit()
                            .foregroundStyle(Theme.teal)
                    }
                    Text(guide.currentLabel).font(.headline).lineLimit(1)
                    Spacer()
                    Text(guide.remainingText(elapsed: elapsed, meters: meters))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Button(action: skip) {
                        Image(systemName: "forward.end.fill")
                            .frame(width: 32, height: 32)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .accessibilityLabel("Next step")
                }
                if let here = guide.repeatPosition {
                    RepeatBar(rep: here.rep, repeats: here.repeats, share: guide.repeatShare(elapsed: elapsed, meters: meters), tint: Theme.teal)
                } else {
                    ProgressView(value: guide.progress(elapsed: elapsed, meters: meters))
                        .tint(Theme.teal)
                }
                HStack {
                    if let last = guide.lastEffort, let pace = last.pace {
                        Label("Last \(pace.formatted)", systemImage: last.verdict == .tooFast ? "hare.fill" : (last.verdict == .tooSlow ? "tortoise.fill" : "checkmark"))
                            .foregroundStyle(last.verdict == .tooFast || last.verdict == .tooSlow ? Theme.flame : Theme.teal)
                    } else if let pace = step.pace {
                        Text("Target \(pace.formatted) /km")
                    }
                    if step.kind != .recover, let now = guide.stepPace(elapsed: elapsed, meters: meters) {
                        Text("· now \(now.formatted)")
                            .foregroundStyle(feedbackColor)
                    }
                    Spacer()
                    if let next = guide.next, let label = guide.nextLabel {
                        Text("Next: \(label) \(next.lengthText)").lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            Label("Session complete", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(Theme.teal)
        }
    }

    private var feedbackColor: Color {
        switch guide.feedback(elapsed: elapsed, meters: meters) {
        case .onPace: return Theme.teal
        case .tooFast, .tooSlow: return Theme.flame
        case .none: return .secondary
        }
    }
}
