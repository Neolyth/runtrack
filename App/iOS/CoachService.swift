import Foundation
import RunTrackCore

/// Talks to Claude through the Anthropic Messages API.
///
/// The API key is entered in Settings and kept in the keychain, or built into the app
/// from the ANTHROPIC_API_KEY build setting. A key built into the app can be pulled out
/// of it by anyone who has the app, so only do that for builds shared with family.
enum CoachService {
    private static let keychainKey = "anthropic.apiKey"

    static var apiKey: String? {
        if let saved = Keychain.string(for: keychainKey), !saved.isEmpty { return saved }
        return builtInKey
    }

    static var builtInKey: String? {
        let key = (Bundle.main.infoDictionary?["AnthropicAPIKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty || key.hasPrefix("$(") ? nil : key
    }

    static var usesOwnKey: Bool { !(Keychain.string(for: keychainKey) ?? "").isEmpty }

    static func setKey(_ key: String) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.setString(key.isEmpty ? nil : key, for: keychainKey)
    }

    /// The language the runner reads, as an English name ("German"), for the coach to answer in.
    static var replyLanguage: String? {
        guard let code = Locale.current.language.languageCode?.identifier else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: code)
    }

    /// Asks the coach to check the runs before a plan is built.
    static func calibrate(context: String) async throws -> PlanCalibration {
        let text = try await send(context: context, conversation: [CoachMessage(role: .user, text: Coach.calibrationRequest)],
                                  schema: Coach.calibrationSchema)
        return try Coach.parseCalibration(text)
    }

    static func send(context: String, conversation: [CoachMessage], schema: [String: Any]? = nil) async throws -> String {
        guard let key = apiKey else { throw Coach.ResponseError.api("Add an Anthropic API key in Settings to talk to the coach.") }
        var request = URLRequest(url: Coach.endpoint, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(Coach.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(Coach.betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try Coach.requestBody(context: context, conversation: conversation,
                                                 replyLanguage: replyLanguage, schema: schema)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            throw Coach.ResponseError.api("The Anthropic API key was not accepted. Check it in Settings.")
        }
        return try Coach.parseResponse(data)
    }
}
