import MapKit
import RunTrackCore
import SwiftUI

/// Shows a few route choices for the wanted distance. Tap the map to add stops the route must pass.
struct RoutePlannerView: View {
    init(kilometers: Double, terrain: Terrain, ground: GroundWish = .any, initialStart: GeoPoint?, runRoute: @escaping (Route) -> Void) {
        self.kilometers = kilometers
        self.terrain = terrain
        self.ground = ground
        self.runRoute = runRoute
        _start = State(initialValue: initialStart)
        _camera = State(initialValue: initialStart.map {
            .region(MKCoordinateRegion(center: $0.coordinate, latitudinalMeters: kilometers * 450, longitudinalMeters: kilometers * 450))
        } ?? .automatic)
    }

    @EnvironmentObject private var store: RouteStore
    let kilometers: Double
    let terrain: Terrain
    let ground: GroundWish
    let runRoute: (Route) -> Void

    @State private var start: GeoPoint?
    @State private var movingStart = false
    @State private var stops: [GeoPoint] = []
    /// The chosen route as it was before it was bent through the stops.
    @State private var unbent: Route?
    @State private var bentID: UUID?
    @State private var candidates: [Route] = []
    @State private var selected = 0
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var note: String?
    @State private var addingStops = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var savedID: UUID?
    @State private var groundFailed = false

    private let colors: [Color] = [Theme.blue, Theme.climb, Theme.energy]

    var body: some View {
        VStack(spacing: 0) {
            map
            panel
        }
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await plan() }
                } label: {
                    Label("Other routes", systemImage: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
        }
        .task {
            guard candidates.isEmpty else { return }
            await plan()
        }
    }

    private var title: String {
        String(format: kilometers.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f km" : "%.1f km", locale: Locale.current, kilometers) + " · \(terrain.title)"
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                ForEach(Array(candidates.enumerated()).reversed(), id: \.element.id) { index, route in
                    MapPolyline(coordinates: route.coordinates)
                        .stroke(index == selected ? colors[index % colors.count] : Color.gray.opacity(0.45),
                                style: StrokeStyle(lineWidth: index == selected ? 6 : 4, lineCap: .round, lineJoin: .round))
                }
                if let start {
                    Annotation("Start", coordinate: start.coordinate) {
                        Image(systemName: "flag.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(Theme.teal, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }
                ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                    Annotation("Stop \(index + 1)", coordinate: stop.coordinate) {
                        Text(verbatim: "\(index + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Theme.flame, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }
            }
            .mapControls { MapUserLocationButton() }
            .onTapGesture { location in
                guard let coordinate = proxy.convert(location, from: .local) else { return }
                if movingStart {
                    movingStart = false
                    start = GeoPoint(coordinate)
                    Task { await plan() }
                } else if addingStops {
                    stops.append(GeoPoint(coordinate))
                }
            }
            .overlay(alignment: .topLeading) { stopsBar }
            .overlay {
                if isLoading {
                    ProgressView("Finding routes")
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private var stopsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
            Button {
                movingStart.toggle()
                if movingStart { addingStops = false }
            } label: {
                Label(movingStart ? String(localized: "Tap the new start") : String(localized: "Move start"), systemImage: movingStart ? "hand.tap.fill" : "flag")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(movingStart ? AnyShapeStyle(Theme.teal.opacity(0.9)) : AnyShapeStyle(.regularMaterial), in: Capsule())
                    .foregroundStyle(movingStart ? .white : .primary)
            }
            Button {
                addingStops.toggle()
                if addingStops { movingStart = false }
            } label: {
                Label(addingStops ? String(localized: "Tap the map to add stops") : String(localized: "Add stops"), systemImage: addingStops ? "hand.tap.fill" : "mappin.and.ellipse")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(addingStops ? AnyShapeStyle(Theme.flame.opacity(0.9)) : AnyShapeStyle(.regularMaterial), in: Capsule())
                    .foregroundStyle(addingStops ? .white : .primary)
            }
            if !stops.isEmpty {
                Button {
                    addingStops = false
                    Task { await bendSelected() }
                } label: {
                    Text("Route via \(stops.count) stops")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Theme.blue, in: Capsule())
                        .foregroundStyle(.white)
                }
                Button {
                    stops = []
                    if let unbent, let index = candidates.firstIndex(where: { $0.id == bentID }) { candidates[index] = unbent }
                    unbent = nil
                    bentID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(.regularMaterial, in: Circle())
                }
                .accessibilityLabel("Remove stops")
            }
        }
        }
        .buttonStyle(.plain)
        .padding(12)
    }

    @ViewBuilder
    private var panel: some View {
        VStack(spacing: 12) {
            if let note {
                Label(note, systemImage: "info.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.flame)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !candidates.isEmpty {
                TabView(selection: $selected) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, route in
                        candidateCard(route, color: colors[index % colors.count], number: index + 1)
                            .padding(.horizontal, 2)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 246)

                HStack(spacing: 6) {
                    ForEach(candidates.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == selected ? colors[index % colors.count] : Color(.systemGray4))
                            .frame(width: index == selected ? 22 : 8, height: 8)
                    }
                }

                HStack(spacing: 12) {
                    let route = candidates[min(selected, candidates.count - 1)]
                    Button {
                        store.save(route)
                        savedID = route.id
                    } label: {
                        Label(store.isSaved(route) ? String(localized: "Saved") : String(localized: "Save"), systemImage: store.isSaved(route) ? "checkmark" : "bookmark")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .disabled(store.isSaved(route))
                    Button {
                        runRoute(route)
                    } label: {
                        Label("Run it", systemImage: "figure.run")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
            } else if !isLoading && errorText == nil {
                Text("Looking for your location…")
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private func candidateCard(_ route: Route, color: Color, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(route.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text("\(number) of \(candidates.count) · \(route.source)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                Metric(value: RunFormat.kilometers(route.distanceMeters), label: "km")
                Metric(value: "\(Int(route.ascentMeters))", label: String(localized: "m climb"))
                Metric(value: "\(route.turns.count)", label: String(localized: "turns"))
                Metric(value: Terrain.describe(climbPerKilometer: route.climbPerKilometer), label: String(localized: "terrain"))
            }
            GroundBar(mix: route.ground, failed: groundFailed)
            ElevationChart(route: route, height: 70)
        }
        .card(padding: 14)
    }

    private func plan() async {
        isLoading = true
        errorText = nil
        note = nil
        defer { isLoading = false }
        if AppMode.isDemo {
            start = DemoRoutes.start
            candidates = DemoRoutes.candidates
            selected = 0
            return
        }
        if start == nil {
            guard let here = await CurrentLocation.fetch() else {
                errorText = CurrentLocation.Failure.unavailable.localizedDescription
                return
            }
            start = GeoPoint(here)
        }
        guard let start else { return }
        do {
            let request = RouteRequest(start: start, distanceMeters: kilometers * 1000, terrain: terrain, ground: ground)
            let found = try await RoutePlanner.suggestions(request)
            unbent = nil
            bentID = nil
            candidates = found.routes
            if !stops.isEmpty, let best = found.routes.first {
                // Only the best loop is bent through the stops, so the others are not on offer.
                let bent = try await RoutePlanner.bend(best, through: stops)
                candidates = [bent]
                unbent = best
                bentID = bent.id
            }
            note = found.note
            selected = 0
            camera = Self.framing(candidates, around: start)
            groundFailed = false
            // With a wish the mix is already there (or did not load); without one it follows after the routes.
            if candidates.contains(where: { $0.ground == nil }) {
                if ground.isAny || !stops.isEmpty { Task { await loadGround() } } else { groundFailed = true }
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

extension RoutePlannerView {
    /// Changes the chosen route so that it passes the stops, and leaves the others as they are.
    private func bendSelected() async {
        guard candidates.indices.contains(selected) else { return await plan() }
        isLoading = true
        errorText = nil
        note = nil
        defer { isLoading = false }
        let shown = candidates[selected], wanted = stops
        // Always from the route as it was found, so stops do not pile up detours.
        let base = shown.id == bentID ? unbent ?? shown : shown
        do {
            let bent = try await RoutePlanner.bend(base, through: wanted)
            guard stops == wanted, let index = candidates.firstIndex(where: { $0.id == shown.id }) else { return }
            // An earlier route that was bent goes back to how it was.
            if shown.id != bentID, let unbent, let old = candidates.firstIndex(where: { $0.id == bentID }) { candidates[old] = unbent }
            candidates[index] = bent
            unbent = base
            bentID = bent.id
            groundFailed = false
            if bent.ground == nil { Task { await loadGround() } }
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// Fills in roads, woods and fields for the routes on screen.
    private func loadGround() async {
        let asked = candidates
        let known = await RoutePlanner.withGround(asked)
        // Other routes may have been asked for in the meantime.
        guard candidates.map(\.id) == asked.map(\.id) else { return }
        guard let known else { groundFailed = true; return }
        candidates = known
        for route in known {
            if let mix = route.ground { store.setGround(mix, for: route.id) }
        }
    }

    /// Shows the routes, not the runner: the start may be far from where they are now.
    static func framing(_ routes: [Route], around start: GeoPoint) -> MapCameraPosition {
        var rect = MKMapRect.null
        for route in routes {
            for point in route.points {
                let p = MKMapPoint(point.geoPoint.coordinate)
                rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 0, height: 0))
            }
        }
        if rect.isNull {
            return .region(MKCoordinateRegion(center: start.coordinate, latitudinalMeters: 3000, longitudinalMeters: 3000))
        }
        let padX = rect.width * 0.12 + 200, padY = rect.height * 0.12 + 200
        return .rect(rect.insetBy(dx: -padX, dy: -padY))
    }
}

/// A saved route: map, height profile, turns, and the button to run it.
struct RouteDetailView: View {
    @EnvironmentObject private var store: RouteStore
    @EnvironmentObject private var social: SocialService
    @Environment(\.dismiss) private var dismiss
    let route: Route
    let runRoute: (Route) -> Void
    @State private var confirmDelete = false
    @State private var loadedGround: GroundMix?
    @State private var groundFailed = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Map(initialPosition: .automatic) {
                    MapPolyline(coordinates: route.coordinates)
                        .stroke(Theme.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    ForEach(Array(route.turns.enumerated()), id: \.offset) { _, turn in
                        Annotation("", coordinate: route.coordinates[turn.pointIndex]) {
                            Image(systemName: turn.kind.symbolName)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Theme.teal, in: Circle())
                        }
                    }
                    if let start = route.coordinates.first {
                        Annotation("Start", coordinate: start) {
                            Image(systemName: "flag.fill")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(7)
                                .background(Theme.flame, in: Circle())
                        }
                    }
                }
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(route.name)
                        .font(.title.bold())
                    Text("Planned \(route.createdAt.formatted(date: .abbreviated, time: .omitted)) with \(route.source)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, spacing: 12) {
                    StatTile(icon: "ruler", tint: Theme.blue, title: String(localized: "Distance"), value: RunFormat.kilometers(route.distanceMeters), unit: "km")
                    StatTile(icon: "mountain.2.fill", tint: Theme.climb, title: String(localized: "Climb"), value: "\(Int(route.ascentMeters))", unit: "m")
                    StatTile(icon: "arrow.triangle.turn.up.right.diamond.fill", tint: Theme.teal, title: String(localized: "Turns"), value: "\(route.turns.count)")
                }

                SectionTitle(text: String(localized: "Elevation"), detail: Terrain.describe(climbPerKilometer: route.climbPerKilometer))
                ElevationChart(route: route, height: 140)
                    .card()

                SectionTitle(text: String(localized: "Surroundings"), detail: nil)
                VStack(alignment: .leading, spacing: 8) {
                    GroundBar(mix: route.ground ?? loadedGround, failed: groundFailed)
                    Text("Map data © OpenStreetMap contributors")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .card()

                Button {
                    runRoute(route)
                } label: {
                    Label("Run this route", systemImage: "figure.run")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 58)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)

                if !route.turns.isEmpty {
                    SectionTitle(text: String(localized: "Directions"), detail: String(localized: "\(route.turns.count) turns"))
                    VStack(spacing: 0) {
                        ForEach(Array(route.turns.enumerated()), id: \.offset) { index, turn in
                            HStack(spacing: 12) {
                                Image(systemName: turn.kind.symbolName)
                                    .font(.headline)
                                    .foregroundStyle(Theme.teal)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(turn.street.map { String(localized: "\(turn.kind.title) onto \($0)") } ?? turn.kind.title)
                                        .font(.subheadline.weight(.medium))
                                    Text("at \(RunFormat.kilometers(route.distance(of: turn))) km")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 8)
                            if index < route.turns.count - 1 { Divider().padding(.leading, 44) }
                        }
                    }
                    .card(padding: 12)
                }

                if social.isSetUp, store.isSaved(route) {
                    let shared = social.isShared(route)
                    Button {
                        Task {
                            if shared { await social.unshare(route) } else { await social.share(route) }
                        }
                    } label: {
                        Label(shared ? String(localized: "Shared with your followers") : String(localized: "Share with your followers"),
                              systemImage: shared ? "person.2.fill" : "person.2")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                    }
                    .buttonStyle(.bordered)
                    .tint(shared ? Theme.teal : Theme.blue)
                    Text(shared ? String(localized: "People who follow you see it on your page and can save it. Tap to stop sharing.") : String(localized: "People who follow you can save it to their own routes and Watch."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if store.isSaved(route) {
                    Button("Delete route", role: .destructive) { confirmDelete = true }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .task {
            // Routes saved before this was known, or shared by a friend.
            guard route.ground == nil, loadedGround == nil, !AppMode.isDemo else { return }
            groundFailed = false
            if let mix = await RoutePlanner.withGround([route])?.first?.ground {
                loadedGround = mix
                store.setGround(mix, for: route.id)
            } else if !Task.isCancelled {
                groundFailed = true
            }
        }
        .navigationTitle("Route")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete \(route.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(route)
                dismiss()
            }
        }
    }
}
