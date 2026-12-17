import MapKit
import RunTrackCore
import SwiftUI

// MARK: Route for a session

/// The route picked for a planned session, or buttons to pick or find one.
struct SessionRouteCard: View {
    @EnvironmentObject private var store: PlanStore
    @EnvironmentObject private var routes: RouteStore
    let session: PlannedSession
    @State private var finding = false

    var body: some View {
        let route = session.routeID.flatMap { id in routes.routes.first { $0.id == id } }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Route", systemImage: "map.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.teal)
                Spacer()
                InfoButton(topic: .routeFit)
            }
            if let route {
                let fit = RouteFit.evaluate(route, for: session)
                HStack(spacing: 12) {
                    RouteShape(route: route)
                        .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .padding(6)
                        .frame(width: 54, height: 54)
                        .background(Theme.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(route.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("\(RunFormat.kilometers(route.distanceMeters)) km · \(Int(route.ascentMeters)) m climb")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        FitBadge(fit: fit)
                    }
                    Spacer()
                }
                Text("Your Watch and iPhone guide you along it with spoken turns when you start this session.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Change") { finding = true }
                    Spacer()
                    Button("Remove", role: .destructive) { store.setRoute(nil, for: session) }
                }
                .font(.subheadline.weight(.semibold))
            } else {
                Text("Pick a route for this run and get turn-by-turn directions in your earbuds.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    finding = true
                } label: {
                    Label("Find a route for this run", systemImage: "sparkle.magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.teal)
            }
        }
        .card()
        .sheet(isPresented: $finding) {
            SessionRouteFinder(session: session)
        }
    }
}

/// "82 · Good fit", colored by how well it fits.
struct FitBadge: View {
    let fit: RouteFit

    var body: some View {
        Text("\(fit.score) · \(fit.label)")
            .font(.caption.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var color: Color {
        switch fit.score {
        case 70...: return Theme.teal
        case 50..<70: return Theme.energy
        default: return Theme.flame
        }
    }
}

/// New routes made for the session, and saved routes, ranked by how well they fit it.
struct SessionRouteFinder: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: PlanStore
    @EnvironmentObject private var routes: RouteStore
    let session: PlannedSession
    @State private var start: StartPlace? = StartPlaces.chosen
    @State private var choosingStart = false
    @State private var found: [Route] = []
    @State private var isSearching = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        choosingStart = true
                    } label: {
                        HStack {
                            Label(start?.name ?? String(localized: "Current location"), systemImage: start == nil ? "location.fill" : "mappin.circle.fill")
                                .lineLimit(1)
                            Spacer()
                            Text("Change").foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("Start")
                } footer: {
                    Text("Looking for about \(String(format: "%.1f", locale: Locale.current, session.distanceKm)) km, \(RouteFit.terrain(for: session.kind).title.lowercased()) terrain, to suit \(session.title).")
                }

                Section("New routes") {
                    if isSearching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Finding routes that fit…").foregroundStyle(.secondary)
                        }
                    } else if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("Try again") { Task { await search() } }
                    } else if found.isEmpty {
                        Button("Find routes") { Task { await search() } }
                    }
                    ForEach(RouteFit.ranked(found, for: session), id: \.route.id) { option in
                        RouteOption(route: option.route, fit: option.fit, session: session, selected: session.routeID == option.route.id, choose: use)
                    }
                }

                if !routes.routes.isEmpty {
                    Section("Your saved routes") {
                        ForEach(RouteFit.ranked(routes.routes, for: session), id: \.route.id) { option in
                            RouteOption(route: option.route, fit: option.fit, session: session, selected: session.routeID == option.route.id, choose: use)
                        }
                    }
                }
            }
            .navigationTitle("Route for this run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { InfoButton(topic: .routeFit) }
            }
            .sheet(isPresented: $choosingStart) {
                StartPickerView(current: start) { place in
                    start = place
                    StartPlaces.chosen = place
                    found = []
                    Task { await search() }
                }
            }
            .task { if found.isEmpty && !AppMode.isDemo { await search() } }
        }
    }

    /// Keeps the route (a changed one is saved as new) and picks it for the session.
    private func use(_ route: Route) {
        routes.save(route)
        store.setRoute(route.id, for: session)
        dismiss()
    }

    private func search() async {
        isSearching = true
        error = nil
        defer { isSearching = false }
        do {
            let point: GeoPoint
            if let start {
                point = start.point
            } else if let here = await CurrentLocation.fetch() {
                point = GeoPoint(here)
            } else {
                throw CurrentLocation.Failure.unavailable
            }
            let request = RouteRequest(start: point, distanceMeters: session.distanceKm * 1000, terrain: RouteFit.terrain(for: session.kind))
            found = try await RoutePlanner.suggest(request, count: 3)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One route to choose, with its fit and what speaks for and against it.
private struct RouteOption: View {
    let route: Route
    let fit: RouteFit
    let session: PlannedSession
    let selected: Bool
    let choose: (Route) -> Void
    @State private var previewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { previewing = true } label: { header }
                .buttonStyle(.plain)
            ForEach(fit.pros, id: \.self) { text in
                Label(text, systemImage: "plus.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.teal)
            }
            ForEach(fit.cons, id: \.self) { text in
                Label(text, systemImage: "minus.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.flame)
            }
            HStack {
                Button {
                    previewing = true
                } label: {
                    Label("Map", systemImage: "map")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    choose(route)
                } label: {
                    Text(selected ? "Picked for this run" : "Use for this run")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.teal)
                .disabled(selected)
            }
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $previewing) {
            SessionRoutePreview(original: route, session: session, choose: choose)
        }
    }

    private var header: some View {
            HStack(spacing: 12) {
                RouteShape(route: route)
                    .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .padding(6)
                    .frame(width: 58, height: 58)
                    .background(Theme.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(route.name).font(.headline).lineLimit(1)
                    Text("\(RunFormat.kilometers(route.distanceMeters)) km · \(Int(route.ascentMeters)) m climb · \(route.turns.count) turns")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    FitBadge(fit: fit)
                }
                Spacer()
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
    }
}

/// A suggested route on a full map, to look at before picking it. Tap the map to add places the
/// route must pass (or tap a pin to drop it again), and the route is planned again through them.
struct SessionRoutePreview: View {
    @Environment(\.dismiss) private var dismiss
    let original: Route
    let session: PlannedSession
    let choose: (Route) -> Void
    @State private var route: Route?
    @State private var stops: [GeoPoint] = []
    @State private var isPlanning = false
    @State private var error: String?

    private var shown: Route { route ?? original }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                MapReader { proxy in
                    Map(initialPosition: .automatic) {
                        MapPolyline(coordinates: shown.coordinates)
                            .stroke(Theme.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        ForEach(Array(shown.turns.enumerated()), id: \.offset) { _, turn in
                            if turn.pointIndex < shown.coordinates.count {
                                Annotation("", coordinate: shown.coordinates[turn.pointIndex]) {
                                    Image(systemName: turn.kind.symbolName)
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(Theme.teal, in: Circle())
                                }
                            }
                        }
                        if let start = shown.coordinates.first {
                            Annotation("Start", coordinate: start) {
                                Image(systemName: "flag.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(7)
                                    .background(Theme.flame, in: Circle())
                            }
                        }
                        ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                            Annotation("", coordinate: stop.coordinate) {
                                Button {
                                    stops.remove(at: index)
                                } label: {
                                    Text("\(index + 1)")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                        .frame(width: 26, height: 26)
                                        .background(Theme.climb, in: Circle())
                                        .overlay(Circle().stroke(.white, lineWidth: 2))
                                }
                            }
                        }
                    }
                    .onTapGesture { position in
                        guard stops.count < 3, let coordinate = proxy.convert(position, from: .local) else { return }
                        stops.append(GeoPoint(coordinate))
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shown.name).font(.headline).lineLimit(1)
                            Text("\(RunFormat.kilometers(shown.distanceMeters)) km · \(Int(shown.ascentMeters)) m climb · \(shown.turns.count) turns")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        FitBadge(fit: RouteFit.evaluate(shown, for: session))
                    }
                    ElevationChart(route: shown, height: 70)
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    } else {
                        Text(stops.isEmpty
                             ? String(localized: "Tap the map to add up to 3 places the route must pass, for example to take a path you like or avoid a busy road.")
                             : String(localized: "Tap a numbered pin to remove it."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        if !stops.isEmpty || route != nil {
                            Button("Reset") {
                                stops = []
                                route = nil
                                error = nil
                            }
                            .buttonStyle(.bordered)
                        }
                        if !stops.isEmpty {
                            Button {
                                Task { await replan() }
                            } label: {
                                HStack {
                                    if isPlanning { ProgressView() }
                                    Text("Plan through these places")
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.climb)
                            .disabled(isPlanning)
                        }
                    }
                    Button {
                        choose(shown)
                        dismiss()
                    } label: {
                        Text("Use for this run")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding()
                .background(.regularMaterial)
            }
            .navigationTitle("Route")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func replan() async {
        guard let start = original.start else { return }
        isPlanning = true
        error = nil
        defer { isPlanning = false }
        do {
            let request = RouteRequest(start: start, distanceMeters: session.distanceKm * 1000, terrain: RouteFit.terrain(for: session.kind),
                                       stops: stops, returnToStart: original.isLoop)
            if let best = try await RoutePlanner.suggest(request, count: 1).first {
                route = best
                stops = []
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Editing steps

/// Change a session's steps by hand: lengths, paces and repeats.
struct StepEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: PlanStore
    let session: PlannedSession
    @State private var blocks: [StepBlock]

    init(session: PlannedSession) {
        self.session = session
        _blocks = State(initialValue: SessionBuilder.blocks(from: session.steps))
    }

    private var paces: TrainingPaces? { store.plan?.paces }

    var body: some View {
        NavigationStack {
            List {
                ForEach($blocks) { $block in
                    Section {
                        if block.repeats > 1 || block.steps.count > 1 {
                            Stepper(value: $block.repeats, in: 1...30) {
                                Text(block.repeats == 1 ? String(localized: "Once") : String(localized: "\(block.repeats) times"))
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        ForEach($block.steps) { $step in
                            StepEditRow(step: $step, paces: paces)
                        }
                        .onDelete { block.steps.remove(atOffsets: $0) }
                        Menu {
                            Button("Run") { block.steps.append(newStep(.run)) }
                            Button("Recovery") { block.steps.append(newStep(.recover)) }
                        } label: {
                            Label("Add a step here", systemImage: "plus")
                                .font(.subheadline)
                        }
                    } header: {
                        HStack {
                            Text(block.repeats > 1 ? String(localized: "Repeat") : String(localized: "Part"))
                            Spacer()
                            Button(role: .destructive) {
                                blocks.removeAll { $0.id == block.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                }
                Section {
                    Button {
                        let run = newStep(.run)
                        var recover = newStep(.recover)
                        recover.id = run.id + 1
                        blocks.append(StepBlock(repeats: 3, steps: [run, recover]))
                    } label: {
                        Label("Add repeats", systemImage: "repeat")
                    }
                    Button {
                        blocks.append(StepBlock(steps: [newStep(.cooldown)]))
                    } label: {
                        Label("Add a single step", systemImage: "plus.circle")
                    }
                } footer: {
                    Text(previewText)
                }
            }
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let paces { store.update(SessionBuilder.apply(cleaned, to: session, paces: paces)) }
                        dismiss()
                    }
                    .disabled(cleaned.isEmpty || paces == nil)
                }
            }
        }
    }

    private var cleaned: [StepBlock] {
        blocks.filter { !$0.steps.isEmpty }
    }

    private var previewText: String {
        guard let paces else { return "" }
        let steps = SessionBuilder.expand(cleaned)
        return String(localized: "About \(String(format: "%.1f", locale: Locale.current, SessionBuilder.distanceKm(of: steps, paces: paces))) km in \(steps.count) steps. The weekly update keeps your changes.")
    }

    /// A new step with an id no other step uses, so the list can tell them apart.
    private func newStep(_ kind: WorkoutStep.Kind) -> WorkoutStep {
        var step = template(kind)
        step.id = (blocks.flatMap(\.steps).map(\.id).max() ?? -1) + 1
        return step
    }

    private func template(_ kind: WorkoutStep.Kind) -> WorkoutStep {
        switch kind {
        case .recover:
            return WorkoutStep(id: 0, kind: .recover, label: Coach.defaultLabel(.recover), seconds: 60)
        case .run:
            return WorkoutStep(id: 0, kind: .run, label: String(localized: "Fast"), meters: 1000, pace: paces?.threshold)
        case .warmup, .cooldown:
            return WorkoutStep(id: 0, kind: kind, label: Coach.defaultLabel(kind), meters: 1500, pace: paces?.easy)
        }
    }
}

/// One step: its name, how long, and at what pace.
private struct StepEditRow: View {
    @Binding var step: WorkoutStep
    let paces: TrainingPaces?
    @State private var byTime: Bool

    init(step: Binding<WorkoutStep>, paces: TrainingPaces?) {
        _step = step
        self.paces = paces
        _byTime = State(initialValue: step.wrappedValue.meters == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name", text: $step.label)
                    .font(.subheadline.weight(.semibold))
                Picker("Step type", selection: $step.kind) {
                    Text("Warm up").tag(WorkoutStep.Kind.warmup)
                    Text("Run").tag(WorkoutStep.Kind.run)
                    Text("Recovery").tag(WorkoutStep.Kind.recover)
                    Text("Cool down").tag(WorkoutStep.Kind.cooldown)
                }
                .labelsHidden()
            }
            HStack {
                Picker("Length by", selection: $byTime) {
                    Text("Distance").tag(false)
                    Text("Time").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .onChange(of: byTime) { _, time in
                    if time {
                        step.seconds = step.seconds ?? 60
                        step.meters = nil
                    } else {
                        step.meters = step.meters ?? 400
                        step.seconds = nil
                    }
                }
                Spacer()
                if byTime {
                    Stepper(RunFormat.duration(step.seconds ?? 0), value: Binding(get: { step.seconds ?? 60 }, set: { step.seconds = $0 }), in: 10...7200, step: secondsStep)
                        .monospacedDigit()
                } else {
                    Stepper(step.lengthText, value: Binding(get: { step.meters ?? 400 }, set: { step.meters = $0 }), in: 100...50_000, step: metersStep)
                        .monospacedDigit()
                }
            }
            .font(.subheadline)
            if let paces {
                Picker("Pace", selection: Binding(
                    get: { PaceZone.matching(step.pace, in: paces) ?? .none },
                    set: { step.pace = $0.range(in: paces) }
                )) {
                    ForEach(PaceZone.allCases) { zone in
                        Text(zone.range(in: paces).map { "\(zone.title) · \($0.formatted)" } ?? zone.title).tag(zone)
                    }
                }
                .font(.subheadline)
            }
        }
        .padding(.vertical, 4)
    }

    private var metersStep: Double { (step.meters ?? 0) >= 2000 ? 500 : 100 }
    private var secondsStep: Double { (step.seconds ?? 0) >= 300 ? 60 : 15 }
}

// MARK: Coach

/// Tell the coach how to change a session, see its version, and use it or not.
struct CoachSessionEditView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: PlanStore
    @EnvironmentObject private var health: HealthService
    let session: PlannedSession
    @State private var wish = ""
    @State private var proposal: Coach.SessionProposal?
    @State private var isThinking = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("For example: 1 km fast, 60 s pause, 2.5 km steady, 3 times, then cool down", text: $wish, axis: .vertical)
                        .lineLimit(3...6)
                    Button {
                        Task { await ask() }
                    } label: {
                        HStack {
                            if isThinking { ProgressView() }
                            Text(isThinking ? "Your coach is working on it…" : "Ask the coach")
                        }
                    }
                    .disabled(wish.trimmingCharacters(in: .whitespaces).isEmpty || isThinking || !store.hasCoachKey)
                } header: {
                    Text("What should change?")
                } footer: {
                    if !store.hasCoachKey {
                        Text("Add an Anthropic API key in Settings to talk to the coach. You can still edit the steps yourself.")
                    } else if let error {
                        Text(error).foregroundStyle(.red)
                    }
                }

                if let proposal, let paces = store.plan?.paces {
                    let changed = SessionBuilder.apply(proposal.blocks, to: session, paces: paces, title: proposal.title)
                    Section {
                        Text(proposal.note).font(.subheadline)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(changed.title).font(.headline)
                            Text(changed.summary).font(.subheadline).foregroundStyle(.secondary)
                            Text("About \(String(format: "%.1f", locale: Locale.current, changed.distanceKm)) km")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(changed.steps) { step in
                            HStack {
                                Text(step.label).font(.subheadline)
                                Spacer()
                                Text(step.pace.map { "\(step.lengthText) · \($0.formatted)" } ?? step.lengthText)
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("Use this session") {
                            store.update(changed)
                            dismiss()
                        }
                        .font(.headline)
                    } header: {
                        Text("Your coach suggests")
                    }
                }
            }
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func ask() async {
        isThinking = true
        error = nil
        defer { isThinking = false }
        do {
            proposal = try await store.proposeChange(to: session, wish: wish, runs: health.runs)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
