import MapKit
import RunTrackCore
import SwiftUI

/// The map of a replay. This is MapKit's own view and not SwiftUI's `Map`, because the dot, the
/// line behind it and the camera change on every screen refresh.
///
/// From above, the map draws the line. In 3D it would lay it on the ground, under the trees and
/// buildings, where most of it is hidden. So there the line is drawn on top of the map instead.
struct ReplayMap: UIViewRepresentable {
    let replay: RunReplay
    let frame: RunReplay.Frame
    let isPlaying: Bool
    let isFinished: Bool
    let is3D: Bool

    func makeCoordinator() -> Coordinator { Coordinator(replay: replay) }

    func makeUIView(context: Context) -> MKMapView {
        let map = ReplayMapView()
        map.showsCompass = false
        // Room for the buttons at the top and the panel at the bottom.
        map.insetsLayoutMarginsFromSafeArea = false
        map.layoutMargins = UIEdgeInsets(top: 120, left: 24, bottom: 210, right: 24)
        map.delegate = context.coordinator
        context.coordinator.setUp(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.show(frame, isPlaying: isPlaying, isFinished: isFinished, is3D: is3D, on: map)
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        coordinator.stop()
    }

    /// Tells when it first has a size: only then can the run be fitted into it.
    final class ReplayMapView: MKMapView {
        var onFirstLayout: (() -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, let action = onFirstLayout else { return }
            onFirstLayout = nil
            action()
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        private let course: MKPolyline
        private let trail: MKPolyline
        private var trailRenderer: MKPolylineRenderer?
        private let start = Marker(.start), end = Marker(.end), runner = Marker(.runner)
        private let line: ReplayLine
        private let lineView = ReplayLineView()
        /// The map tells where level ground is on the screen, but not where a hill is. It does put
        /// markers on the hills, so invisible ones along the run show how high the ground is.
        private var ground: ReplayGround
        private let probes: [Marker]
        /// The flight up at the end of the 3D replay.
        private var rise: CADisplayLink?
        private var camera: ChaseCamera
        private var shown: RunReplay.Frame
        private var is3D: Bool?
        private var lastUpdate: CFTimeInterval = 0
        private var showsWholeRun = false
        /// While the replay itself moves the camera, it also redraws the line itself.
        private var isMovingCamera = false

        init(replay: RunReplay) {
            let coordinates = replay.profile.points.map(\.coordinate)
            course = MKPolyline(coordinates: coordinates, count: coordinates.count)
            trail = MKPolyline(coordinates: coordinates, count: coordinates.count)
            line = ReplayLine(profile: replay.profile)
            ground = ReplayGround(line: line, meters: replay.profile.distanceMeters)
            probes = ground.markers.map { vertex in
                let probe = Marker(.probe)
                probe.coordinate = vertex.position.coordinate
                return probe
            }
            shown = replay.frame(at: 0)
            camera = ChaseCamera(at: shown)
        }

        func setUp(_ map: ReplayMapView) {
            lineView.frame = map.bounds
            lineView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            map.addSubview(lineView)
            start.coordinate = course.points()[0].coordinate
            end.coordinate = course.points()[course.pointCount - 1].coordinate
            runner.coordinate = shown.position.coordinate
            map.onFirstLayout = { [weak self, weak map] in
                guard let self, let map, self.is3D != true else { return }
                self.showFromAbove(map, animated: false)
            }
        }

        func show(_ frame: RunReplay.Frame, isPlaying: Bool, isFinished: Bool, is3D: Bool, on map: MKMapView) {
            let now = CACurrentMediaTime()
            let passed = min(0.1, now - lastUpdate)
            lastUpdate = now

            let switched = self.is3D != is3D
            if switched {
                let first = self.is3D == nil
                self.is3D = is3D
                map.preferredConfiguration = configuration(is3D: is3D)
                stop()
                showsWholeRun = false
                lineView.isHidden = !is3D
                if is3D {
                    // Lines above the labels would also switch the 3D terrain off.
                    map.removeOverlays([course, trail])
                    map.removeAnnotations([start, end, runner])
                    map.addAnnotations(probes)
                } else {
                    map.removeAnnotations(probes)
                    map.addOverlays([course, trail], level: .aboveRoads)
                    map.addAnnotations([start, end, runner])
                    if !first { showFromAbove(map, animated: true) }
                }
            }
            // While the camera flies along, a finger on the map would only fight with it.
            let free = !(is3D && isPlaying)
            if map.isScrollEnabled != free {
                map.isScrollEnabled = free
                map.isZoomEnabled = free
                map.isRotateEnabled = free
                map.isPitchEnabled = free
            }

            let moved = frame != shown
            guard moved || switched else { return }
            if moved {
                shown = frame
                runner.coordinate = frame.position.coordinate
                trailRenderer?.strokeEnd = frame.lineFraction
            }
            guard is3D else { return }
            if isFinished {
                if !showsWholeRun { showWholeRunIn3D(map) }
                return
            }
            if isPlaying, !switched, !showsWholeRun {
                camera.follow(frame, seconds: passed)
            } else {
                camera = ChaseCamera(at: frame)
            }
            showsWholeRun = false
            stop()
            move(map, to: MKMapCamera(lookingAtCenter: camera.center.coordinate, fromDistance: 1200, pitch: 62, heading: camera.heading))
        }

        private func move(_ map: MKMapView, to camera: MKMapCamera) {
            // Before moving: the markers are still where the last camera saw them.
            learnGround(on: map, weight: 0.3)
            isMovingCamera = true
            map.setCamera(camera, animated: false)
            isMovingCamera = false
            drawLine(on: map)
        }

        private func viewpoint(of map: MKMapView) -> ReplayLine.Camera {
            let camera = map.camera
            return ReplayLine.Camera(center: GeoPoint(latitude: camera.centerCoordinate.latitude, longitude: camera.centerCoordinate.longitude),
                                     distance: camera.centerCoordinateDistance, pitch: camera.pitch, heading: camera.heading)
        }

        private func learnGround(on map: MKMapView, weight: Double) {
            guard is3D == true else { return }
            let viewpoint = viewpoint(of: map)
            var seen: [Int: Double] = [:]
            for (i, probe) in probes.enumerated() {
                // Far away, a pixel is many meters of height, and the hills are still rough.
                guard ground.markers[i].position.distance(to: viewpoint.center) < viewpoint.distance else { continue }
                guard let view = map.view(for: probe), let parent = view.superview else { continue }
                let place = parent.convert(view.center, to: map)
                // Out of sight, or not placed yet.
                guard view.frame.origin != .zero, map.bounds.contains(place) else { continue }
                let marker = ground.markers[i]
                // Not with the map's conversion from screen to ground: it does not match the one back.
                seen[i] = viewpoint.height(of: marker.position, seenAt: (place.x, place.y), guess: ground.height(at: marker.fraction, elevation: marker.elevation)) {
                    let point = map.convert($0.coordinate, toPointTo: map)
                    return (point.x, point.y)
                }
            }
            ground.learn(seen, weight: weight)
        }

        /// Puts the line where the ground of the run is on the screen right now.
        private func drawLine(on map: MKMapView) {
            guard is3D == true else { return }
            let viewpoint = viewpoint(of: map)
            func point(_ position: GeoPoint, height: Double) -> CGPoint {
                map.convert(viewpoint.levelPoint(for: position, height: height).coordinate, toPointTo: lineView)
            }
            let parts = line.parts(seenBy: viewpoint).flatMap { part in
                // Cut where a mountain reaches up to the camera: that has no place on the screen.
                part.map { ($0, ground.height(at: $0.fraction, elevation: $0.elevation)) }
                    .split { !viewpoint.canPlace(height: $0.1) }
                    .map { $0.map { (point: point($0.0.position, height: $0.1), fraction: $0.0.fraction) } }
            }
            lineView.show(
                parts: parts,
                runner: point(shown.position, height: ground.height(at: shown.lineFraction, elevation: shown.elevation)),
                progress: shown.lineFraction
            )
        }

        /// Ends the flight up, if there is one.
        func stop() {
            rise?.invalidate()
            rise = nil
        }

        /// Without shops and sights: this is about the run.
        private func configuration(is3D: Bool) -> MKMapConfiguration {
            if is3D {
                let satellite = MKHybridMapConfiguration(elevationStyle: .realistic)
                satellite.pointOfInterestFilter = .excludingAll
                return satellite
            }
            let plain = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            plain.pointOfInterestFilter = .excludingAll
            return plain
        }

        private func showFromAbove(_ map: MKMapView, animated: Bool) {
            showsWholeRun = false
            let rect = course.boundingMapRect
            // Back to north up first: fitting keeps the direction and tilt the map has.
            map.setCamera(MKMapCamera(lookingAtCenter: center, fromDistance: 5000, pitch: 0, heading: 0), animated: false)
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 24, left: 16, bottom: 24, right: 16), animated: animated)
        }

        /// The end of the 3D replay: rise and look at everything that was run.
        private func showWholeRunIn3D(_ map: MKMapView) {
            showsWholeRun = true
            let rect = course.boundingMapRect
            let size = max(rect.width, rect.height) * MKMetersPerMapPointAtLatitude(center.latitude)
            // An upright phone sees about a quarter of the camera's distance from side to side.
            let overview = MKMapCamera(lookingAtCenter: center, fromDistance: size * 4.6 + 300, pitch: 45, heading: camera.heading)
            // Step by step and not as one map animation, so that the line can keep up.
            let from = map.camera.copy() as? MKMapCamera ?? map.camera
            let begin = CACurrentMediaTime()
            stop()
            rise = FrameTicker.start { [weak self, weak map] _ in
                guard let self, let map else { return }
                let t = min(1, (CACurrentMediaTime() - begin) / 2.5)
                let eased = t * t * (3 - 2 * t)
                func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * eased }
                self.move(map, to: MKMapCamera(
                    lookingAtCenter: CLLocationCoordinate2D(latitude: between(from.centerCoordinate.latitude, overview.centerCoordinate.latitude),
                                                            longitude: between(from.centerCoordinate.longitude, overview.centerCoordinate.longitude)),
                    fromDistance: from.centerCoordinateDistance * pow(overview.centerCoordinateDistance / from.centerCoordinateDistance, eased),
                    pitch: between(from.pitch, overview.pitch),
                    heading: overview.heading
                ))
                if t >= 1 { self.stop() }
            }
        }

        private var center: CLLocationCoordinate2D {
            let rect = course.boundingMapRect
            return MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        }

        // MARK: MKMapViewDelegate

        /// The runner moved the map by hand.
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            guard !isMovingCamera else { return }
            learnGround(on: mapView, weight: 0.3)
            drawLine(on: mapView)
        }

        /// More of the hills has loaded, which moves the ground.
        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            learnGround(on: mapView, weight: 1)
            drawLine(on: mapView)
        }

        /// A finger on the map ends the flight up.
        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            if mapView.gestureRecognizers(in: [.began, .changed]) { stop() }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.lineCap = .round
            renderer.lineJoin = .round
            if line === trail {
                renderer.strokeColor = UIColor(Theme.blue)
                renderer.lineWidth = 6
                renderer.strokeEnd = shown.lineFraction
                trailRenderer = renderer
            } else {
                renderer.strokeColor = UIColor(Theme.teal).withAlphaComponent(0.45)
                renderer.lineWidth = 5
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let marker = annotation as? Marker else { return nil }
            return MarkerView(marker: marker)
        }
    }
}

private extension MKMapView {
    /// Whether one of the map's own gestures is in one of these states.
    func gestureRecognizers(in states: Set<UIGestureRecognizer.State>) -> Bool {
        subviews.contains { $0.gestureRecognizers?.contains { states.contains($0.state) } == true }
    }
}

/// The line and the dot of the 3D replay, drawn on top of the map.
private final class ReplayLineView: UIView {
    private let ahead = CAShapeLayer(), edge = CAShapeLayer(), done = CAShapeLayer(), dot = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        // What is still to come is thin and pale, so it does not look like something already run.
        style(ahead, UIColor.white.withAlphaComponent(0.55), width: 2.5)
        style(edge, UIColor.white.withAlphaComponent(0.9), width: 8)
        style(done, UIColor(Theme.blue), width: 5.5)
        dot.path = UIBezierPath(ovalIn: CGRect(x: -12, y: -12, width: 24, height: 24)).cgPath
        dot.fillColor = UIColor(Theme.flame).cgColor
        dot.strokeColor = UIColor.white.cgColor
        dot.lineWidth = 3
        dot.shadowOpacity = 0.35
        dot.shadowRadius = 4
        dot.shadowOffset = CGSize(width: 0, height: 2)
        [ahead, edge, done, dot].forEach(layer.addSublayer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func style(_ layer: CAShapeLayer, _ color: UIColor, width: CGFloat) {
        layer.strokeColor = color.cgColor
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
    }

    /// - Parameter parts: the line in running order, as places on the screen and shares of the run.
    func show(parts: [[(point: CGPoint, fraction: Double)]], runner: CGPoint, progress: Double) {
        let past = CGMutablePath(), future = CGMutablePath()
        for part in parts {
            let split = part.firstIndex { $0.fraction > progress } ?? part.count
            // The runner is on this part when it starts behind and ends ahead of them.
            let before = part[..<split].map(\.point), after = part[split...].map(\.point)
            let meets = !before.isEmpty && (!after.isEmpty || part.last?.fraction == progress)
            if !before.isEmpty { past.addLines(between: before + (meets ? [runner] : [])) }
            if !after.isEmpty { future.addLines(between: (meets ? [runner] : []) + after) }
        }
        // Layers fade to their new look by themselves, which would trail behind the map.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ahead.path = future
        edge.path = past
        done.path = past
        dot.position = runner
        CATransaction.commit()
    }
}

/// The runner, or one end of the run.
private final class Marker: MKPointAnnotation {
    enum Kind { case start, end, runner, probe }
    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
        super.init()
    }
}

private final class MarkerView: MKAnnotationView {
    init(marker: Marker) {
        super.init(annotation: marker, reuseIdentifier: nil)
        displayPriority = .required
        isAccessibilityElement = false
        guard marker.kind != .probe else {
            // The map leaves a marker that is far out of sight where it was made. At zero, that
            // would look like a place in the corner of the screen.
            frame = CGRect(x: -10_000, y: -10_000, width: 1, height: 1)
            isUserInteractionEnabled = false
            return
        }
        let color: UIColor, size: CGFloat
        switch marker.kind {
        case .start: (color, size) = (UIColor(Theme.teal), 16)
        case .end: (color, size) = (UIColor(Theme.heart), 16)
        case .runner, .probe: (color, size) = (UIColor(Theme.flame), 26)
        }
        frame = CGRect(x: 0, y: 0, width: size, height: size)
        backgroundColor = color
        layer.cornerRadius = size / 2
        layer.borderColor = UIColor.white.cgColor
        layer.borderWidth = 3
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
        // On a loop, start and finish are in the same place: the start is on top.
        switch marker.kind {
        case .end: zPriority = .min
        case .start: zPriority = .defaultUnselected
        case .runner: zPriority = .max
        case .probe: break
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
