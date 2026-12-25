import MapKit
import RunTrackCore
import SwiftUI

/// The map of a replay. This is MapKit's own view and not SwiftUI's `Map`, because the dot, the
/// line behind it and the camera change on every screen refresh.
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
        private let runner = Marker(.runner)
        private var camera: ChaseCamera
        private var shown: RunReplay.Frame
        private var is3D: Bool?
        private var lastUpdate: CFTimeInterval = 0
        private var showsWholeRun = false

        init(replay: RunReplay) {
            let coordinates = replay.profile.points.map(\.coordinate)
            course = MKPolyline(coordinates: coordinates, count: coordinates.count)
            trail = MKPolyline(coordinates: coordinates, count: coordinates.count)
            shown = replay.frame(at: 0)
            camera = ChaseCamera(at: shown)
        }

        func setUp(_ map: ReplayMapView) {
            // Above labels, MapKit switches 3D terrain off as soon as there is a line on the map.
            map.addOverlay(course, level: .aboveRoads)
            map.addOverlay(trail, level: .aboveRoads)
            let start = Marker(.start), end = Marker(.end)
            start.coordinate = course.points()[0].coordinate
            end.coordinate = course.points()[course.pointCount - 1].coordinate
            runner.coordinate = shown.position.coordinate
            map.addAnnotations([start, end, runner])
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
                if !is3D, !first { showFromAbove(map, animated: true) }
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
            map.setCamera(MKMapCamera(lookingAtCenter: camera.center.coordinate, fromDistance: 1200, pitch: 62, heading: camera.heading), animated: false)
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
            UIView.animate(withDuration: 2.5, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) { map.camera = overview }
        }

        private var center: CLLocationCoordinate2D {
            let rect = course.boundingMapRect
            return MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        }

        // MARK: MKMapViewDelegate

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

/// The runner, or one end of the run.
private final class Marker: MKPointAnnotation {
    enum Kind { case start, end, runner }
    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
        super.init()
    }
}

private final class MarkerView: MKAnnotationView {
    init(marker: Marker) {
        super.init(annotation: marker, reuseIdentifier: nil)
        let color: UIColor, size: CGFloat
        switch marker.kind {
        case .start: (color, size) = (UIColor(Theme.teal), 16)
        case .end: (color, size) = (UIColor(Theme.heart), 16)
        case .runner: (color, size) = (UIColor(Theme.flame), 26)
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
        displayPriority = .required
        // On a loop, start and finish are in the same place: the start is on top.
        switch marker.kind {
        case .end: zPriority = .min
        case .start: zPriority = .defaultUnselected
        case .runner: zPriority = .max
        }
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
