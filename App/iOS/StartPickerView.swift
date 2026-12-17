import MapKit
import RunTrackCore
import SwiftUI

/// Where planned routes begin. Nil in the planner means "where I am now".
struct StartPlace: Codable, Hashable, Identifiable {
    var name: String
    var point: GeoPoint

    var id: String { "\(name)|\(point.latitude)|\(point.longitude)" }
}

/// The chosen start and the last few places used, kept between launches.
enum StartPlaces {
    private static let chosenKey = "plannerStartPlace"
    private static let recentKey = "plannerRecentStarts"

    static var chosen: StartPlace? {
        get {
            if AppMode.isDemo { return AppMode.screen == "routes" || AppMode.screen == "route-start" ? demo[0] : nil }
            return UserDefaults.standard.data(forKey: chosenKey).flatMap { try? JSONDecoder().decode(StartPlace.self, from: $0) }
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: chosenKey)
                remember(newValue)
            } else {
                UserDefaults.standard.removeObject(forKey: chosenKey)
            }
        }
    }

    static var recent: [StartPlace] {
        if AppMode.isDemo { return demo }
        return UserDefaults.standard.data(forKey: recentKey).flatMap { try? JSONDecoder().decode([StartPlace].self, from: $0) } ?? []
    }

    private static func remember(_ place: StartPlace) {
        var list = recent.filter { $0.point.distance(to: place.point) > 30 }
        list.insert(place, at: 0)
        if let data = try? JSONEncoder().encode(Array(list.prefix(6))) {
            UserDefaults.standard.set(data, forKey: recentKey)
        }
    }

    private static let demo = [
        StartPlace(name: "Großer Stern, Berlin", point: DemoRoutes.start),
        StartPlace(name: "Schlosspark Charlottenburg", point: GeoPoint(latitude: 52.5233, longitude: 13.2925)),
    ]
}

/// Address and place suggestions as the runner types, from Apple Maps.
@MainActor
final class PlaceSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" { didSet { update() } }
    @Published private(set) var results: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    private func update() {
        let text = query.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { results = [] } else { completer.queryFragment = text }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        Task { @MainActor in self.results = results }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {}

    /// The place a suggestion stands for.
    func resolve(_ completion: MKLocalSearchCompletion) async -> StartPlace? {
        guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start().mapItems.first else { return nil }
        let coordinate = item.placemark.coordinate
        let name = completion.subtitle.isEmpty ? completion.title : "\(completion.title), \(completion.subtitle)"
        return StartPlace(name: name, point: GeoPoint(coordinate))
    }
}

/// Choose where routes start: here, an address, a recent place, or a pin on the map.
struct StartPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = PlaceSearch()
    @State private var showMap = false
    let current: StartPlace?
    let choose: (StartPlace?) -> Void

    var body: some View {
        NavigationStack {
            List {
                if search.query.isEmpty {
                    Section {
                        row(icon: "location.fill", tint: Theme.blue, title: String(localized: "Current location"), subtitle: nil, selected: current == nil) {
                            choose(nil)
                            dismiss()
                        }
                        NavigationLink {
                            PinPickerView(initial: current?.point) { place in
                                choose(place)
                                dismiss()
                            }
                        } label: {
                            Label {
                                Text("Choose on the map")
                            } icon: {
                                Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.flame)
                            }
                        }
                    }
                    if !StartPlaces.recent.isEmpty {
                        Section("Recent") {
                            ForEach(StartPlaces.recent) { place in
                                row(icon: "clock.arrow.circlepath", tint: .secondary, title: place.name, subtitle: nil, selected: current?.point == place.point) {
                                    choose(place)
                                    dismiss()
                                }
                            }
                        }
                    }
                } else {
                    Section {
                        ForEach(search.results, id: \.self) { result in
                            row(icon: "mappin.circle.fill", tint: Theme.teal, title: result.title, subtitle: result.subtitle.isEmpty ? nil : result.subtitle, selected: false) {
                                Task {
                                    if let place = await search.resolve(result) {
                                        choose(place)
                                        dismiss()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Address or place, e.g. your home"))
            .navigationTitle("Start from")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(icon: String, tint: Color, title: String, subtitle: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(verbatim: subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Theme.blue)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Drop a pin anywhere to start routes there.
struct PinPickerView: View {
    let initial: GeoPoint?
    let choose: (StartPlace) -> Void
    @State private var pin: CLLocationCoordinate2D?
    @State private var camera: MapCameraPosition

    init(initial: GeoPoint?, choose: @escaping (StartPlace) -> Void) {
        self.initial = initial
        self.choose = choose
        _pin = State(initialValue: initial?.coordinate)
        _camera = State(initialValue: initial.map {
            .region(MKCoordinateRegion(center: $0.coordinate, latitudinalMeters: 3000, longitudinalMeters: 3000))
        } ?? .userLocation(fallback: .automatic))
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                if let pin {
                    Marker(String(localized: "Start"), systemImage: "flag.fill", coordinate: pin)
                        .tint(Theme.teal)
                }
            }
            .mapControls { MapUserLocationButton() }
            .onTapGesture { location in
                if let coordinate = proxy.convert(location, from: .local) { pin = coordinate }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Text(pin == nil ? "Tap the map where your runs should start." : "Tap again to move the pin.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    if let pin { choose(StartPlace(name: String(localized: "Pin on the map"), point: GeoPoint(pin))) }
                } label: {
                    Text("Start here")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(pin == nil)
                .opacity(pin == nil ? 0.5 : 1)
            }
            .padding()
            .background(.regularMaterial)
        }
        .navigationTitle("Choose on the map")
        .navigationBarTitleDisplayMode(.inline)
    }
}
