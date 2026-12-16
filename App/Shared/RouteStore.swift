import Foundation
import RunTrackCore

/// Saved routes, kept in a file on this device. On the iPhone every change is sent to the
/// Watch; on the Watch the list is whatever the iPhone sent last.
@MainActor
final class RouteStore: ObservableObject {
    @Published private(set) var routes: [Route] = []

    private let fileURL: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("routes.json")
    }()

    init(demo: Bool = false) {
        if demo {
            routes = DemoRoutes.saved
            return
        }
        if let data = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([Route].self, from: data) {
            routes = saved
        }
        RouteSync.shared.onReceiveRoutes = { [weak self] routes in
            Task { @MainActor in self?.replaceAll(with: routes) }
        }
        RouteSync.shared.activate()
    }

    func isSaved(_ route: Route) -> Bool { routes.contains { $0.id == route.id } }

    func save(_ route: Route) {
        if let index = routes.firstIndex(where: { $0.id == route.id }) {
            routes[index] = route
        } else {
            routes.insert(route, at: 0)
        }
        persist()
    }

    func delete(_ route: Route) {
        routes.removeAll { $0.id == route.id }
        persist()
    }

    func rename(_ route: Route, to name: String) {
        guard let index = routes.firstIndex(where: { $0.id == route.id }), !name.isEmpty else { return }
        routes[index].name = name
        persist()
    }

    private func replaceAll(with newRoutes: [Route]) {
        routes = newRoutes
        persist(send: false)
    }

    private func persist(send: Bool = true) {
        if let data = try? JSONEncoder().encode(routes) {
            try? data.write(to: fileURL, options: .atomic)
        }
        #if os(iOS)
        if send { RouteSync.shared.send(routes) }
        #endif
    }
}
