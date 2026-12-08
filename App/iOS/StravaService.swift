import Foundation
import RunTrackCore

/// Connects the app to the runner's Strava account and uploads runs to it.
@MainActor
final class StravaService: ObservableObject {
    enum UploadState: Equatable {
        case uploading
        /// Strava accepted the file. `activityID` is known once Strava has finished processing it.
        case uploaded(activityID: Int?)
        case failed(String)
    }

    enum StravaError: LocalizedError {
        case notConfigured
        case notConnected
        case server(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured: return "No Strava API application is set up."
            case .notConnected: return "Strava is not connected."
            case .server(let message): return message
            }
        }
    }

    @Published private(set) var isConnected = false
    @Published private(set) var uploads: [UUID: UploadState] = [:]
    @Published private(set) var customCredentialsInUse = false

    private var token: StravaToken? {
        didSet { isConnected = token != nil }
    }

    private static let tokenKey = "strava.token"
    private static let customIDKey = "strava.custom.clientID"
    private static let customSecretKey = "strava.custom.clientSecret"
    private static let uploadedKey = "strava.uploadedActivities"

    init() {
        if let data = Keychain.data(for: Self.tokenKey) {
            token = try? JSONDecoder().decode(StravaToken.self, from: data)
        }
        isConnected = token != nil
        customCredentialsInUse = Self.customCredentials != nil
        // Remember what was uploaded before, so the button does not offer it twice.
        let saved = UserDefaults.standard.dictionary(forKey: Self.uploadedKey) as? [String: Int] ?? [:]
        for (key, activityID) in saved {
            if let id = UUID(uuidString: key) {
                uploads[id] = .uploaded(activityID: activityID > 0 ? activityID : nil)
            }
        }
    }

    // MARK: Credentials

    /// Built into the app at build time.
    private static var builtInCredentials: StravaCredentials? {
        let info = Bundle.main.infoDictionary
        let credentials = StravaCredentials(
            clientID: info?["StravaClientID"] as? String ?? "",
            clientSecret: info?["StravaClientSecret"] as? String ?? ""
        )
        return credentials.isUsable ? credentials : nil
    }

    /// Entered in Settings by a runner who uses their own Strava API application.
    private static var customCredentials: StravaCredentials? {
        let credentials = StravaCredentials(
            clientID: Keychain.string(for: customIDKey) ?? "",
            clientSecret: Keychain.string(for: customSecretKey) ?? ""
        )
        return credentials.isUsable ? credentials : nil
    }

    private var credentials: StravaCredentials? {
        Self.customCredentials ?? Self.builtInCredentials
    }

    var isConfigured: Bool { credentials != nil }

    var customClientID: String { Keychain.string(for: Self.customIDKey) ?? "" }

    /// Switches to the runner's own Strava API application, or back to the built-in one
    /// when both values are empty. Either way the current connection is dropped,
    /// because a sign-in only works with the application that issued it.
    func setCustomCredentials(clientID: String, clientSecret: String) {
        let credentials = StravaCredentials(clientID: clientID, clientSecret: clientSecret)
        Keychain.setString(credentials.isUsable ? credentials.clientID : nil, for: Self.customIDKey)
        Keychain.setString(credentials.isUsable ? credentials.clientSecret : nil, for: Self.customSecretKey)
        customCredentialsInUse = credentials.isUsable
        disconnect()
        objectWillChange.send()
    }

    // MARK: Connecting

    var authorizationURL: URL? {
        guard let credentials else { return nil }
        return StravaAPI.authorizationURL(clientID: credentials.clientID)
    }

    /// Finishes connecting with the address Strava sent the runner back to.
    func completeAuthorization(callback: URL) async throws {
        guard let credentials else { throw StravaError.notConfigured }
        let code = try StravaAPI.authorizationCode(fromCallback: callback)
        let data = try await post(path: "/oauth/token", form: [
            ("client_id", credentials.clientID),
            ("client_secret", credentials.clientSecret),
            ("code", code),
            ("grant_type", "authorization_code"),
        ])
        store(try StravaToken.decode(tokenResponse: data))
    }

    func disconnect() {
        token = nil
        Keychain.set(nil, for: Self.tokenKey)
    }

    private func store(_ newToken: StravaToken) {
        token = newToken
        Keychain.set(try? JSONEncoder().encode(newToken), for: Self.tokenKey)
    }

    private func validAccessToken() async throws -> String {
        guard let credentials else { throw StravaError.notConfigured }
        guard let token else { throw StravaError.notConnected }
        guard token.needsRefresh(at: Date()) else { return token.accessToken }
        let data = try await post(path: "/oauth/token", form: [
            ("client_id", credentials.clientID),
            ("client_secret", credentials.clientSecret),
            ("grant_type", "refresh_token"),
            ("refresh_token", token.refreshToken),
        ])
        let refreshed = try StravaToken.decode(tokenResponse: data)
        store(refreshed)
        return refreshed.accessToken
    }

    // MARK: Uploading

    /// Sends a run to Strava as a GPX file and follows it until Strava has processed it.
    func upload(run: RunSummary, points: [TrackPoint], heartRates: [HeartRateSample]) async {
        guard uploads[run.id] != .uploading else { return }
        guard !points.isEmpty else {
            uploads[run.id] = .failed("This run has no GPS route, so there is nothing to upload.")
            return
        }
        uploads[run.id] = .uploading
        do {
            let accessToken = try await validAccessToken()
            let name = Self.activityName(for: run.startDate)
            let gpx = GPXWriter.document(name: name, points: points, heartRates: heartRates)

            var form = MultipartForm()
            form.addField(name: "data_type", value: "gpx")
            form.addField(name: "sport_type", value: "Run")
            form.addField(name: "name", value: name)
            // Lets Strava recognise a repeat of the same run.
            form.addField(name: "external_id", value: "runtrack-\(run.id.uuidString)")
            form.addFile(name: "file", filename: "run.gpx", mimeType: "application/gpx+xml", data: Data(gpx.utf8))

            var request = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
            let data = try await send(request, body: form.data)
            var status = try JSONDecoder().decode(UploadStatus.self, from: data)

            // Strava processes uploads in the background. Check a few times, a little slower each time.
            var delay: UInt64 = 2
            for _ in 0..<6 where status.activity_id == nil && status.error == nil {
                try await Task.sleep(nanoseconds: delay * 1_000_000_000)
                delay += 2
                var check = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads/\(status.id)")!)
                check.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                status = try JSONDecoder().decode(UploadStatus.self, from: try await send(check, body: nil))
            }

            if let error = status.error, !error.isEmpty {
                // A duplicate means the run is already on Strava, which is the outcome the runner wanted.
                if error.localizedCaseInsensitiveContains("duplicate") {
                    markUploaded(run.id, activityID: nil)
                } else {
                    uploads[run.id] = .failed(error)
                }
            } else {
                markUploaded(run.id, activityID: status.activity_id)
            }
        } catch {
            uploads[run.id] = .failed(error.localizedDescription)
        }
    }

    private struct UploadStatus: Decodable {
        let id: Int
        let error: String?
        let status: String?
        let activity_id: Int?
    }

    private func markUploaded(_ id: UUID, activityID: Int?) {
        uploads[id] = .uploaded(activityID: activityID)
        var saved = UserDefaults.standard.dictionary(forKey: Self.uploadedKey) as? [String: Int] ?? [:]
        saved[id.uuidString] = activityID ?? 0
        UserDefaults.standard.set(saved, forKey: Self.uploadedKey)
    }

    private static func activityName(for date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<11: return "Morning Run"
        case 11..<14: return "Lunch Run"
        case 14..<18: return "Afternoon Run"
        case 18..<22: return "Evening Run"
        default: return "Night Run"
        }
    }

    // MARK: Networking

    private func post(path: String, form: [(String, String)]) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://www.strava.com\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return try await send(request, body: StravaAPI.formBody(form))
    }

    private func send(_ request: URLRequest, body: Data?) async throws -> Data {
        var request = request
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StravaError.server("No answer from Strava.") }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { disconnect() }
            throw StravaError.server(Self.message(for: http.statusCode, data: data))
        }
        return data
    }

    private static func message(for statusCode: Int, data: Data) -> String {
        struct Fault: Decodable {
            let message: String?
            let error: String?
        }
        let fault = try? JSONDecoder().decode(Fault.self, from: data)
        switch statusCode {
        case 401: return "Strava no longer accepts this sign-in. Connect again in Settings."
        case 403: return "Strava refused this account. A new Strava API application only accepts its owner until Strava raises its athlete limit."
        case 429: return "Strava's request limit is reached for now. Try again in 15 minutes."
        default: return fault?.error ?? fault?.message ?? "Strava answered with error \(statusCode)."
        }
    }
}
