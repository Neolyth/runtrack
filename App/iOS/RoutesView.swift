import Charts
import MapKit
import RunTrackCore
import SwiftUI

/// The Routes tab: plan a new route from here, or pick a saved one.
struct RoutesView: View {
    @EnvironmentObject private var store: RouteStore
    let runRoute: (Route) -> Void

    @AppStorage("plannerKilometers") private var kilometers = 8.0
    @AppStorage("plannerTerrain") private var terrainRaw = Terrain.any.rawValue
    @State private var path = NavigationPath()
    @State private var startPlace = StartPlaces.chosen
    @State private var choosingStart = AppMode.isDemo && AppMode.screen == "route-start"

    private var terrain: Terrain { Terrain(rawValue: terrainRaw) ?? .any }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Routes")
                            .font(.largeTitle.bold())
                        Text("Get a route from where you are, or from any place you choose, then follow it with spoken directions on your iPhone or Watch.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 12)

                    planCard

                    SectionTitle(text: String(localized: "Saved routes"), detail: store.routes.isEmpty ? nil : "\(store.routes.count)")
                    if store.routes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("No saved routes yet", systemImage: "bookmark")
                                .font(.headline)
                            Text("Routes you save appear here and on your Apple Watch, ready for a run without your phone.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .card()
                    } else {
                        ForEach(store.routes) { route in
                            NavigationLink(value: route) {
                                RouteRow(route: route)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                RouteDetailView(route: route, runRoute: runRoute)
            }
            .navigationDestination(for: PlanRequest.self) { request in
                RoutePlannerView(kilometers: request.kilometers, terrain: request.terrain, initialStart: request.start, runRoute: runRoute)
            }
            .onAppear {
                if AppMode.isDemo, AppMode.screen == "route-plan", path.isEmpty {
                    path.append(PlanRequest(kilometers: 5.5, terrain: .rolling, start: nil))
                } else if AppMode.isDemo, AppMode.screen == "route-detail", path.isEmpty, let first = store.routes.first {
                    path.append(first)
                }
            }
        }
    }

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Label("New route", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.teal)
                Spacer()
                Text("loop")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Button {
                choosingStart = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: startPlace == nil ? "location.fill" : "mappin.circle.fill")
                        .font(.title3)
                        .foregroundStyle(startPlace == nil ? Theme.blue : Theme.flame)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Start from")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let startPlace {
                            Text(verbatim: startPlace.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        } else {
                            Text("Current location")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    Spacer()
                    Text("Change")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.blue)
                }
                .padding(12)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $choosingStart) {
                StartPickerView(current: startPlace) { place in
                    startPlace = place
                    StartPlaces.chosen = place
                }
            }

            HStack(alignment: .center) {
                roundButton("minus") { kilometers = max(1, kilometers - (kilometers > 10 ? 1 : 0.5)) }
                Spacer()
                VStack(spacing: -2) {
                    Text(kilometers.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(kilometers)) : String(format: "%.1f", locale: Locale.current, kilometers))
                        .font(.system(size: 56, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("kilometers")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                roundButton("plus") { kilometers = min(42, kilometers + (kilometers >= 10 ? 1 : 0.5)) }
            }

            HStack(spacing: 8) {
                ForEach([5.0, 8, 10, 15, 21.1], id: \.self) { value in
                    Button {
                        withAnimation { kilometers = value }
                    } label: {
                        (value == 21.1 ? Text("Half") : Text("\(Int(value)) km"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(kilometers == value ? Theme.blue.opacity(0.16) : Color(.tertiarySystemFill), in: Capsule())
                            .foregroundStyle(kilometers == value ? Theme.blue : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Terrain")
                    .font(.subheadline.weight(.semibold))
                Picker("Terrain", selection: $terrainRaw) {
                    ForEach(Terrain.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }

            Button {
                path.append(PlanRequest(kilometers: kilometers, terrain: terrain, start: startPlace?.point))
            } label: {
                Label("Find routes", systemImage: "sparkle.magnifyingglass")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .card(padding: 18)
    }

    private func roundButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation { action() }
        } label: {
            Image(systemName: icon)
                .font(.title2.weight(.bold))
                .frame(width: 52, height: 52)
                .background(Color(.tertiarySystemFill), in: Circle())
        }
        .buttonStyle(.plain)
    }
}

struct PlanRequest: Hashable {
    let kilometers: Double
    let terrain: Terrain
    /// Nil starts where the runner is.
    let start: GeoPoint?
}

extension Route: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// One saved route in a list.
struct RouteRow: View {
    let route: Route

    var body: some View {
        HStack(spacing: 14) {
            RouteShape(route: route)
                .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .padding(8)
                .frame(width: 64, height: 64)
                .background(Theme.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(route.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(RunFormat.kilometers(route.distanceMeters)) km · \(Int(route.ascentMeters)) m climb · \(route.turns.count) turns")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .card(padding: 12)
    }
}

/// The outline of a route, scaled to fit, for small previews.
struct RouteShape: Shape {
    let route: Route

    func path(in rect: CGRect) -> Path {
        let points = route.points
        guard points.count > 1 else { return Path() }
        let latitudes = points.map(\.latitude), longitudes = points.map(\.longitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(), let minLon = longitudes.min(), let maxLon = longitudes.max() else { return Path() }
        let squash = cos((minLat + maxLat) / 2 * .pi / 180)
        let width = max((maxLon - minLon) * squash, 1e-9), height = max(maxLat - minLat, 1e-9)
        let scale = min(rect.width / width, rect.height / height)
        let dx = (rect.width - width * scale) / 2, dy = (rect.height - height * scale) / 2
        var path = Path()
        for (i, p) in points.enumerated() {
            let point = CGPoint(x: rect.minX + dx + (p.longitude - minLon) * squash * scale,
                                y: rect.minY + dy + (maxLat - p.latitude) * scale)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// Height along the route.
struct ElevationChart: View {
    let route: Route
    var height: CGFloat = 120

    var body: some View {
        let profile = route.elevationProfile(samples: 90)
        if profile.isEmpty {
            Text("No height data for this route.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            let low = (profile.map(\.elevation).min() ?? 0) - 5
            Chart(profile.indices, id: \.self) { i in
                AreaMark(x: .value("km", profile[i].distance / 1000), yStart: .value("low", low), yEnd: .value("m", profile[i].elevation))
                    .foregroundStyle(LinearGradient(colors: [Theme.climb.opacity(0.45), Theme.climb.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("km", profile[i].distance / 1000), y: .value("m", profile[i].elevation))
                    .foregroundStyle(Theme.climb)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartYScale(domain: low...((profile.map(\.elevation).max() ?? 0) + 5))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { AxisValueLabel(); AxisGridLine() } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { AxisValueLabel(); AxisGridLine() } }
            .frame(height: height)
        }
    }
}
