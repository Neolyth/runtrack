import RunTrackCore
import SwiftUI

/// A replay to show full screen, for `fullScreenCover(item:)`.
struct ReplayItem: Identifiable {
    let id = UUID()
    let replay: RunReplay
}

/// Plays a finished run again: a dot runs the track, seen from above or in 3D from behind.
struct ReplayView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var player: ReplayPlayer
    @State private var is3D = AppMode.isDemo ? AppMode.screen == "replay-3d" : UserDefaults.standard.bool(forKey: "replay3D")

    init(replay: RunReplay) {
        _player = StateObject(wrappedValue: ReplayPlayer(replay: replay))
    }

    var body: some View {
        let frame = player.frame
        ReplayMap(replay: player.replay, frame: frame, isPlaying: player.isPlaying, isFinished: player.isFinished, is3D: is3D)
            .ignoresSafeArea()
            .overlay(alignment: .top) { topBar }
            .overlay(alignment: .bottom) { panel(frame) }
            .task {
                // A moment for the map to load, and for the eye to find the start.
                try? await Task.sleep(for: .seconds(is3D ? 2.5 : 1.2))
                if !Task.isCancelled { player.play() }
            }
            .onChange(of: is3D, initial: true) { _, new in
                // Up close everything rushes by, and the satellite pictures need time to load.
                player.stretch = new ? 1.6 : 1
                if !AppMode.isDemo { UserDefaults.standard.set(new, forKey: "replay3D") }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { player.pause() }
            }
            .onChange(of: player.isPlaying) { _, playing in
                // Watching is not touching: keep the screen on while it plays.
                UIApplication.shared.isIdleTimerDisabled = playing
            }
            .onDisappear {
                player.pause()
                UIApplication.shared.isIdleTimerDisabled = false
            }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .accessibilityLabel("Close")
            Spacer()
            Picker("Map view", selection: $is3D) {
                Text(verbatim: "2D").tag(false)
                Text(verbatim: "3D").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 120)
            .padding(4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private func panel(_ frame: RunReplay.Frame) -> some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                Metric(value: RunFormat.kilometers(frame.meters), label: String(localized: "km"))
                Metric(value: RunFormat.duration(frame.seconds), label: String(localized: "Time"))
                Metric(value: RunFormat.pace(frame.pace), label: String(localized: "Pace"))
                Metric(value: frame.heartRate.map { String(Int($0.rounded())) } ?? "–", label: String(localized: "Heart rate"))
            }
            HStack(spacing: 14) {
                Button {
                    player.isPlaying ? player.pause() : player.play()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : (player.isFinished ? "arrow.counterclockwise" : "play.fill"))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Theme.gradient, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? Text("Pause") : Text("Play"))
                ReplayScrubber(heights: player.outline, progress: player.time / player.replay.duration) { player.seek(to: $0) }
                    .frame(height: 52)
                    .accessibilityElement()
                    .accessibilityLabel("Position in the run")
                    .accessibilityValue(Text(verbatim: RunFormat.duration(frame.seconds)))
                    .accessibilityAdjustableAction { direction in
                        player.seek(to: player.time / player.replay.duration + (direction == .increment ? 0.1 : -0.1))
                    }
                Button { player.nextSpeed() } label: {
                    Text(verbatim: player.speedLabel)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .frame(width: 44, height: 44)
                        .background(Color(.secondarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Playback speed")
                .accessibilityValue(Text(verbatim: player.speedLabel))
            }
        }
        .padding(18)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

/// The clock of a replay: moves through the run on every screen refresh.
@MainActor
final class ReplayPlayer: ObservableObject {
    let replay: RunReplay
    /// Heights along the run, for the time slider.
    let outline: [Double]
    /// Moving seconds into the run.
    @Published private(set) var time: Double = 0
    @Published private(set) var isPlaying = false
    @Published private var speed: Double = 1
    /// How many times longer than usual playing takes.
    var stretch: Double = 1

    private static let speeds: [(factor: Double, label: String)] = [(1, "1×"), (2, "2×"), (4, "4×"), (0.5, "½×")]
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval?

    init(replay: RunReplay) {
        self.replay = replay
        outline = replay.elevations(count: 80)
    }

    var frame: RunReplay.Frame { replay.frame(at: time) }
    var isFinished: Bool { time >= replay.duration }
    var speedLabel: String { Self.speeds.first { $0.factor == speed }?.label ?? "" }

    func play() {
        guard !isPlaying else { return }
        if isFinished { time = 0 }
        isPlaying = true
        lastTick = nil
        link = FrameTicker.start { [weak self] in self?.tick($0) }
    }

    func pause() {
        link?.invalidate()
        link = nil
        isPlaying = false
    }

    /// Jumps to a part of the run, 0 to 1.
    func seek(to fraction: Double) {
        time = replay.duration * min(1, max(0, fraction))
    }

    func nextSpeed() {
        let i = Self.speeds.firstIndex { $0.factor == speed } ?? 0
        speed = Self.speeds[(i + 1) % Self.speeds.count].factor
    }

    private func tick(_ now: CFTimeInterval) {
        // After a hiccup, go on where it was instead of jumping ahead.
        let passed = min(0.1, now - (lastTick ?? now))
        lastTick = now
        time = min(replay.duration, time + passed * speed * replay.duration / (replay.playbackSeconds * stretch))
        if isFinished { pause() }
    }
}

/// Calls back on every screen refresh until the returned link is invalidated. A display link keeps
/// its target alive, so this is the target instead of whoever wants the calls.
@MainActor
final class FrameTicker: NSObject {
    private let action: @MainActor (CFTimeInterval) -> Void

    private init(action: @escaping @MainActor (CFTimeInterval) -> Void) { self.action = action }

    static func start(_ action: @escaping @MainActor (CFTimeInterval) -> Void) -> CADisplayLink {
        let link = CADisplayLink(target: FrameTicker(action: action), selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        return link
    }

    @objc private func tick(_ link: CADisplayLink) { action(link.timestamp) }
}

/// The hills of the run as a time slider: drag anywhere on it to jump there.
private struct ReplayScrubber: View {
    let heights: [Double]
    let progress: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let x = size.width * min(1, max(0, progress))
            ZStack(alignment: .topLeading) {
                HillShape(heights: heights).fill(Color.secondary.opacity(0.25))
                HillShape(heights: heights).fill(Theme.gradient)
                    .mask(alignment: .leading) { Rectangle().frame(width: x) }
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 3, height: size.height)
                    .offset(x: x - 1.5)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { seek($0.location.x / max(1, size.width)) })
        }
    }
}

private struct HillShape: Shape {
    let heights: [Double]

    func path(in rect: CGRect) -> Path {
        guard heights.count > 1, let low = heights.min(), let high = heights.max() else { return Path(rect) }
        // A flat run should look flat, so three meters of height difference do not fill the picture.
        let span = max(high - low, 25)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for (i, height) in heights.enumerated() {
            path.addLine(to: CGPoint(x: rect.minX + rect.width * Double(i) / Double(heights.count - 1),
                                     y: rect.maxY - rect.height * (0.25 + 0.65 * (height - low) / span)))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
