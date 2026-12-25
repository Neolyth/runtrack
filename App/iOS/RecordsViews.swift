import Charts
import MapKit
import RunTrackCore
import SwiftUI

// Personal bests, medals, segments and grade-adjusted pace.

extension Theme {
    static let gold = Color(red: 0.96, green: 0.72, blue: 0.10)
    static let silver = Color(red: 0.62, green: 0.66, blue: 0.72)
    static let bronze = Color(red: 0.80, green: 0.50, blue: 0.25)

    static func medal(_ rank: Int) -> Color {
        switch rank {
        case 1: return gold
        case 2: return silver
        default: return bronze
        }
    }
}

struct BestEffortLink: Hashable { let distance: EffortDistance }
struct SegmentLink: Hashable { let id: UUID }

/// A round medal with the place in it, like on a podium.
struct MedalBadge: View {
    let rank: Int
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle().fill(Theme.medal(rank).gradient)
            if rank == 1 {
                Image(systemName: "trophy.fill")
                    .font(.system(size: size * 0.45, weight: .bold))
            } else {
                Text(verbatim: "\(rank)")
                    .font(.system(size: size * 0.5, weight: .heavy, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
    }
}

enum RecordText {
    static func place(_ rank: Int) -> String {
        switch rank {
        case 1: return String(localized: "Personal record")
        case 2: return String(localized: "2nd best time")
        default: return String(localized: "3rd best time")
        }
    }

    /// "12 s faster than before"
    static func improvement(_ seconds: Double?) -> String? {
        guard let seconds, seconds >= 1 else { return nil }
        return String(localized: "\(RunFormat.duration(seconds)) faster than before")
    }

    static func distance(_ meters: Double) -> String {
        meters < 1000 ? "\(Int(meters.rounded())) m" : "\(RunFormat.kilometers(meters)) km"
    }

    static func grade(_ grade: Double) -> String {
        String(format: "%.0f %%", grade * 100)
    }
}

// MARK: Run page

/// Medals the run earned: best times on record distances and segments.
struct RunAchievementsCard: View {
    let achievements: [Achievement]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(achievements.prefix(8).enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().padding(.leading, 58) }
                HStack(spacing: 12) {
                    MedalBadge(rank: item.rankAtTheTime)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(RecordText.improvement(item.improvement).map { "\(RecordText.place(item.rankAtTheTime)) · \($0)" } ?? RecordText.place(item.rankAtTheTime))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(RunFormat.duration(item.effort.seconds))
                        .font(.system(.headline, design: .rounded))
                        .monospacedDigit()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
        .card(padding: 4)
    }
}

/// Grade-adjusted pace and the height profile of the run.
struct HillsCard: View {
    let profile: TrackProfile

    private var samples: [(km: Double, height: Double)] {
        let count = 120
        let total = profile.distanceMeters
        return (0..<count).map { step in
            let meters = total * Double(step) / Double(count - 1)
            return (meters / 1000, profile.elevation(atDistance: meters))
        }
    }

    var body: some View {
        let pace = profile.pace?.secondsPerKilometer ?? 0
        let flat = profile.flatPace?.secondsPerKilometer ?? pace
        let difference = pace - flat
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Metric(value: "\(RunFormat.pace(profile.flatPace)) /km", label: String(localized: "Grade-adjusted pace"))
                Metric(value: "\(Int(profile.gainMeters.rounded())) m", label: String(localized: "Climb"))
            }
            Text(explanation(difference))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let samples = samples
            let low = (samples.map(\.height).min() ?? 0) - 5
            let high = max((samples.map(\.height).max() ?? 0) + 5, low + 30)
            Chart {
                ForEach(samples, id: \.km) { sample in
                    AreaMark(x: .value("km", sample.km), yStart: .value("Low", low), yEnd: .value("Height", sample.height))
                        .foregroundStyle(LinearGradient(colors: [Theme.climb.opacity(0.35), Theme.climb.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("km", sample.km), y: .value("Height", sample.height))
                        .foregroundStyle(Theme.climb)
                }
            }
            .chartYScale(domain: low...high)
            .chartXAxisLabel("km")
            .chartYAxisLabel("m")
            .frame(height: 120)
        }
        .card()
    }

    private func explanation(_ difference: Double) -> String {
        let seconds = Int(abs(difference).rounded())
        if seconds < 3 {
            // Gentle ups and downs can cancel out; that is not a flat run.
            if profile.gainMeters >= 5 * profile.distanceMeters / 1000 {
                return String(localized: "The climbs and descents evened out: your grade-adjusted pace is the same as your pace.")
            }
            return String(localized: "Mostly flat: your grade-adjusted pace is the same as your pace.")
        } else if difference > 0 {
            return String(localized: "The hills cost you \(seconds) s per km. On flat ground the same effort would have been this fast.")
        } else {
            return String(localized: "Downhill helped you by \(seconds) s per km. On flat ground the same effort would have been this pace.")
        }
    }
}

/// Picks a stretch of a run to become a segment.
struct MakeSegmentSheet: View {
    @EnvironmentObject private var records: RecordsStore
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var routes: RouteStore
    @Environment(\.dismiss) private var dismiss
    let profile: TrackProfile

    @State private var start: Double = 0
    @State private var end: Double = 0
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    map
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    LabeledContent("From", value: "\(RunFormat.kilometers(start)) km")
                    Slider(value: $start, in: 0...max(0, profile.distanceMeters - 100), step: 10)
                    LabeledContent("To", value: "\(RunFormat.kilometers(end)) km")
                    Slider(value: $end, in: min(100, profile.distanceMeters)...profile.distanceMeters, step: 10)
                    LabeledContent("Length", value: RecordText.distance(max(0, end - start)))
                } footer: {
                    Text("Every run along this stretch, earlier ones too, gets a time on it, with your best times ranked.")
                }
                Section("Name") {
                    TextField("For example: Hill to the castle", text: $name)
                }
            }
            .navigationTitle("New segment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(end - start < 100 || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard end == 0 else { return }
                start = min(1000, profile.distanceMeters * 0.25)
                end = min(profile.distanceMeters, start + max(500, profile.distanceMeters * 0.25))
            }
            .onChange(of: start) { _, value in if end < value + 100 { end = min(profile.distanceMeters, value + 100) } }
            .onChange(of: end) { _, value in if start > value - 100 { start = max(0, value - 100) } }
        }
    }

    private var map: some View {
        let all = stride(from: 0, through: profile.distanceMeters, by: 20).map { profile.point(atDistance: $0).coordinate }
        let picked = stride(from: start, through: end, by: 10).map { profile.point(atDistance: $0).coordinate }
        return Map(interactionModes: [.pan, .zoom]) {
            MapPolyline(coordinates: all)
                .stroke(Theme.blue.opacity(0.35), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: picked)
                .stroke(Theme.flame, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            if let first = picked.first {
                Annotation("Start", coordinate: first) {
                    Circle().fill(Theme.teal).stroke(.white, lineWidth: 3).frame(width: 14, height: 14)
                }
                .annotationTitles(.hidden)
            }
        }
    }

    private func save() {
        guard let segment = Segment.from(profile, start: start, end: end, name: name.trimmingCharacters(in: .whitespaces), kind: .custom) else { return }
        Task { await records.addSegment(segment, runs: health.runs, routes: routes.routes, health: health) }
        dismiss()
    }
}

// MARK: Progress tab

/// Records on the Progress tab: records this year, best times per distance, and segments.
struct RecordsSection: View {
    @EnvironmentObject private var records: RecordsStore
    @EnvironmentObject private var health: HealthService
    @State private var flat = false

    var body: some View {
        let book = records.book(for: health.runs)
        let thisYear = book.recordCount(inYearOf: Date())
        let distances = EffortDistance.allCases.compactMap { d in book.ranking(for: d, flat: flat, limit: 1).first.map { (d, $0) } }
        let segments = book.activeSegments

        VStack(alignment: .leading, spacing: 16) {
            if let progress = records.progress, progress.total > 0 {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for records in your runs: \(progress.done) of \(progress.total)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .card(padding: 12)
            }

            if !distances.isEmpty {
                HStack(spacing: 14) {
                    MedalBadge(rank: 1, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(thisYear) personal records this year")
                            .font(.headline)
                        Text("Every time you beat a best time on a distance or a segment.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .card()

                SectionTitle(text: String(localized: "Best times"))
                Picker("Times", selection: $flat) {
                    Text("Actual").tag(false)
                    Text("Grade-adjusted").tag(true)
                }
                .pickerStyle(.segmented)
                VStack(spacing: 0) {
                    ForEach(Array(distances.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider().padding(.leading, 58) }
                        NavigationLink(value: BestEffortLink(distance: item.0)) {
                            EffortRow(title: item.0.title, entry: item.1, flat: flat, showMedal: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .card(padding: 4)
                if flat {
                    Text("Grade-adjusted: what the same effort would have given on flat ground, so hilly and flat runs compare fairly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !segments.isEmpty {
                SectionTitle(text: String(localized: "Segments"), detail: String(localized: "\(segments.count) stretches"))
                VStack(spacing: 0) {
                    ForEach(Array(segments.prefix(20).enumerated()), id: \.element.id) { index, segment in
                        if index > 0 { Divider().padding(.leading, 58) }
                        NavigationLink(value: SegmentLink(id: segment.id)) {
                            SegmentRow(segment: segment, best: book.ranking(for: segment, flat: flat, limit: 1).first, count: book.effortCount(on: segment), flat: flat)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .card(padding: 4)
            } else if !distances.isEmpty {
                Text("Climbs in your runs and your saved routes become segments by themselves. To time yourself on any other stretch, open a run and tap “Make a segment”.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .card()
            }
        }
    }
}

private struct EffortRow: View {
    let title: String
    let entry: RankedEffort
    let flat: Bool
    var showMedal = true

    var body: some View {
        let seconds = flat ? entry.effort.flatSeconds : entry.effort.seconds
        HStack(spacing: 12) {
            if showMedal && entry.rank <= 3 {
                MedalBadge(rank: entry.rank)
            } else {
                Text(verbatim: showMedal ? "\(entry.rank)" : "")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(showMedal ? Color.clear : Theme.gold.opacity(0.18), in: Circle())
                    .overlay {
                        if !showMedal {
                            Image(systemName: "stopwatch.fill").foregroundStyle(Theme.gold)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(RunFormat.duration(seconds))
                    .font(.system(.headline, design: .rounded))
                    .monospacedDigit()
                Text("\(RunFormat.pace(Pace(meters: entry.effort.meters, seconds: seconds))) /km")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

private struct SegmentRow: View {
    let segment: Segment
    let best: RankedEffort?
    let count: Int
    let flat: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(segment.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(RecordText.distance(segment.distanceMeters)) · \(RecordText.grade(segment.grade)) · run \(count) times")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let best {
                Text(RunFormat.duration(flat ? best.effort.flatSeconds : best.effort.seconds))
                    .font(.system(.headline, design: .rounded))
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch segment.kind {
        case .climb: return "mountain.2.fill"
        case .route: return "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .custom: return "flag.checkered"
        }
    }

    private var tint: Color {
        switch segment.kind {
        case .climb: return Theme.climb
        case .route: return Theme.teal
        case .custom: return Theme.flame
        }
    }
}

/// Your 10 best times on a record distance.
struct BestEffortsView: View {
    @EnvironmentObject private var records: RecordsStore
    @EnvironmentObject private var health: HealthService
    let distance: EffortDistance
    @State private var flat = false

    var body: some View {
        let list = records.book(for: health.runs).ranking(for: distance, flat: flat)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Times", selection: $flat) {
                    Text("Actual").tag(false)
                    Text("Grade-adjusted").tag(true)
                }
                .pickerStyle(.segmented)
                Leaderboard(entries: list, flat: flat)
                Text("Best \(distance.title) within any of your runs, not only runs of exactly that length.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .navigationTitle(distance.title)
    }
}

/// One segment: where it is and your best times on it.
struct SegmentDetailView: View {
    @EnvironmentObject private var records: RecordsStore
    @EnvironmentObject private var health: HealthService
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var flat = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    var body: some View {
        if let segment = records.segment(id) {
            let book = records.book(for: health.runs)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Map(interactionModes: [.pan, .zoom]) {
                        MapPolyline(coordinates: segment.points.map(\.coordinate))
                            .stroke(Theme.flame, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        if let start = segment.start {
                            Annotation("Start", coordinate: start.coordinate) {
                                Circle().fill(Theme.teal).stroke(.white, lineWidth: 3).frame(width: 14, height: 14)
                            }
                            .annotationTitles(.hidden)
                        }
                    }
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                    HStack {
                        Metric(value: RecordText.distance(segment.distanceMeters), label: String(localized: "Length"))
                        Metric(value: RecordText.grade(segment.grade), label: String(localized: "Average grade"))
                        Metric(value: "\(Int(segment.gainMeters.rounded())) m", label: String(localized: "Climb"))
                        Metric(value: "\(book.effortCount(on: segment))", label: String(localized: "Times run"))
                    }
                    .card()

                    Picker("Times", selection: $flat) {
                        Text("Actual").tag(false)
                        Text("Grade-adjusted").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Leaderboard(entries: book.ranking(for: segment, flat: flat), flat: flat)
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .navigationTitle(segment.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu {
                    Button("Rename", systemImage: "pencil") {
                        newName = segment.name
                        renaming = true
                    }
                    Button("Delete segment", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
            .alert("Rename segment", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Save") { records.rename(segment, to: newName) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete this segment and its times?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete segment", role: .destructive) {
                    records.delete(segment)
                    dismiss()
                }
            }
        }
    }
}

/// Best times, best first, with medals for the top three. Tap a time to open its run.
private struct Leaderboard: View {
    let entries: [RankedEffort]
    let flat: Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider().padding(.leading, 58) }
                NavigationLink(value: entry.runID) {
                    EffortRow(title: RunFormat.title(for: entry.date), entry: entry, flat: flat)
                }
                .buttonStyle(.plain)
            }
            if entries.isEmpty {
                Text("No times yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .card(padding: 4)
    }
}

// MARK: Home

/// "New personal record!" on the home screen for a few days after a run that set one.
struct NewRecordsCard: View {
    let records: [Achievement]

    var body: some View {
        if let top = records.first {
            NavigationLink(value: top.runID) {
                HStack(spacing: 14) {
                    MedalBadge(rank: 1, size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(records.count == 1 ? String(localized: "New personal record!") : String(localized: "\(records.count) new personal records!"))
                            .font(.headline)
                        Text("\(top.title): \(RunFormat.duration(top.effort.seconds))")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        if let text = RecordText.improvement(top.improvement) {
                            Text(text)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(colors: [Theme.gold.opacity(0.22), Theme.flame.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }
}
