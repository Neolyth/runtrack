import CoreLocation
import Foundation
import RunTrackCore

/// A diary of each run, for finding out afterwards what went wrong: every GPS fix with where
/// guidance thought the runner was, every sentence spoken, each time the route changed, whether
/// the offline paths were there, and audio problems.
///
/// One file per run, one JSON object per line. The Watch sends its files to the iPhone after the
/// run; on the iPhone they are listed in Settings > Run logs, where they can be shared.
/// The newest 20 are kept.
final class RunLog: @unchecked Sendable {
    static let shared = RunLog()

    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("runlogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private static let keep = 20

    private let queue = DispatchQueue(label: "RunLog")
    private var handle: FileHandle?
    private var url: URL?
    private var started = Date()

    #if os(watchOS)
    static let device = "watch"
    #else
    static let device = "iphone"
    #endif

    var isRecording: Bool { queue.sync { handle != nil } }

    /// Starts a new file. With a route, it is written in full so the run can be replayed.
    func begin(route: Route?, paths: PathNetwork?) {
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        let name = "run-\(formatter.string(from: now))-\(Self.device).jsonl"
        queue.sync {
            try? handle?.close()
            let file = Self.folder.appendingPathComponent(name)
            FileManager.default.createFile(atPath: file.path, contents: nil)
            handle = try? FileHandle(forWritingTo: file)
            url = file
            started = now
        }
        let info = Bundle.main.infoDictionary
        var fields: [String: Any] = [
            "device": Self.device,
            "app": "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))",
            "language": AppLanguage.current.rawValue,
            "voice": RouteVoice.isEnabled,
        ]
        if let route {
            fields["routeName"] = route.name
            fields["routeMeters"] = Int(route.distanceMeters)
            fields["routeLoop"] = route.isLoop
            fields["routeSource"] = route.source
            fields["paths"] = paths.map { "\($0.nodeCount) nodes, downloaded \(ISO8601DateFormatter().string(from: $0.createdAt))" }
                ?? "none (\(PathNetworkStore.shared.lastResult(for: route.id) ?? "never downloaded"))"
        }
        event("start", fields)
        if let route { self.route(route, reason: "planned") }
        trim()
    }

    /// Writes a route in full (points and turns).
    func route(_ route: Route, reason: String) {
        guard let data = try? JSONEncoder().encode(route),
              let object = try? JSONSerialization.jsonObject(with: data) else { return }
        event("route", ["reason": reason, "route": object])
    }

    /// A GPS fix and, when following a route, where guidance placed the runner.
    func fix(_ fix: CLLocation, guidance: GuidanceStatus?) {
        var fields: [String: Any] = [
            "lat": (fix.coordinate.latitude * 1_000_000).rounded() / 1_000_000,
            "lon": (fix.coordinate.longitude * 1_000_000).rounded() / 1_000_000,
            "acc": Int(fix.horizontalAccuracy.rounded()),
            "speed": (max(-1, fix.speed) * 10).rounded() / 10,
            "course": Int(fix.course.rounded()),
            "fixTime": fix.timestamp.timeIntervalSince1970,
        ]
        if let g = guidance {
            fields["progress"] = Int(g.progressMeters.rounded())
            fields["remaining"] = Int(g.remainingMeters.rounded())
            fields["fromRoute"] = Int(min(9999, g.metersFromRoute).rounded())
            var state = g.isFinished ? "finished" : g.isApproaching ? "approaching" : g.isFreeRunning ? "ownWay" : g.isOffRoute ? "offRoute" : "onRoute"
            if let turn = g.nextTurn, let meters = g.metersToNextTurn { state += " next \(turn.kind.rawValue) in \(Int(meters))" }
            fields["state"] = state
        }
        event("fix", fields)
    }

    /// Something worth knowing, like a spoken sentence or an audio error.
    func event(_ kind: String, _ fields: [String: Any] = [:]) {
        var line = fields
        line["k"] = kind
        line["t"] = (Date().timeIntervalSince(started) * 10).rounded() / 10
        guard JSONSerialization.isValidJSONObject(line),
              var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        queue.async { [weak self] in
            try? self?.handle?.write(contentsOf: data)
        }
    }

    /// Closes the file and returns it.
    @discardableResult
    func end(_ fields: [String: Any] = [:]) -> URL? {
        event("end", fields)
        return queue.sync {
            try? handle?.close()
            handle = nil
            defer { url = nil }
            return url
        }
    }

    // MARK: The saved logs

    struct Entry: Identifiable, Hashable {
        var url: URL
        var date: Date
        var bytes: Int
        var id: URL { url }
        var isWatch: Bool { url.lastPathComponent.contains("-watch") }
    }

    static func all() -> [Entry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return Entry(url: url, date: values?.contentModificationDate ?? .distantPast, bytes: values?.fileSize ?? 0)
        }
        .sorted { $0.date > $1.date }
    }

    static func delete(_ entry: Entry) {
        try? FileManager.default.removeItem(at: entry.url)
    }

    /// Saves a log the Watch sent.
    static func receive(_ file: URL, name: String) {
        let target = folder.appendingPathComponent((name as NSString).lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.copyItem(at: file, to: target)
    }

    private func trim() {
        for old in Self.all().dropFirst(Self.keep) { Self.delete(old) }
    }
}
