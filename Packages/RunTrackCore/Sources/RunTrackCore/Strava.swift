import Foundation

/// The sign-in Strava hands out after the runner approves the connection.
public struct StravaToken: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// Access tokens last a few hours. Refresh a little early so an upload never starts with one about to lapse.
    public func needsRefresh(at date: Date, margin: Double = 300) -> Bool {
        date.addingTimeInterval(margin) >= expiresAt
    }

    /// Reads the answer of Strava's `/oauth/token` endpoint.
    public static func decode(tokenResponse data: Data) throws -> StravaToken {
        struct Response: Decodable {
            let access_token: String
            let refresh_token: String
            let expires_at: Double
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return StravaToken(accessToken: response.access_token, refreshToken: response.refresh_token, expiresAt: Date(timeIntervalSince1970: response.expires_at))
    }
}

/// The Strava API application the app talks through.
public struct StravaCredentials: Equatable, Sendable {
    public var clientID: String
    public var clientSecret: String

    public init(clientID: String, clientSecret: String) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.clientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// False for blanks and for build placeholders that were never filled in.
    public var isUsable: Bool {
        !clientID.isEmpty && !clientSecret.isEmpty && !clientID.contains("$(") && !clientSecret.contains("$(")
    }
}

public enum StravaAPI {
    public static let redirectScheme = "runtrack"
    public static let redirectURI = "runtrack://localhost/strava"

    /// The page where the runner approves the connection.
    public static func authorizationURL(clientID: String) -> URL? {
        var components = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "activity:write"),
        ]
        return components?.url
    }

    public enum CallbackError: Error, Equatable {
        case denied
        case missingWritePermission
        case malformed
    }

    /// Pulls the one-time code out of the address Strava sends the runner back to.
    public static func authorizationCode(fromCallback url: URL) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if value("error") != nil { throw CallbackError.denied }
        guard let code = value("code"), !code.isEmpty else { throw CallbackError.malformed }
        // The runner can untick the upload permission on Strava's page.
        if let scope = value("scope"), !scope.contains("activity:write") { throw CallbackError.missingWritePermission }
        return code
    }

    /// Body for `/oauth/token`, as form fields.
    public static func formBody(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let pairs = fields.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }
        return Data(pairs.joined(separator: "&").utf8)
    }
}

/// A `multipart/form-data` body, used to upload the route file.
public struct MultipartForm: Sendable {
    public let boundary: String
    private var body = Data()

    public init(boundary: String = "RunTrack-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    public mutating func addField(name: String, value: String) {
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
    }

    public mutating func addFile(name: String, filename: String, mimeType: String, data: Data) {
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n".utf8))
    }

    /// The finished body, including the closing boundary.
    public var data: Data {
        body + Data("--\(boundary)--\r\n".utf8)
    }
}
