import Foundation

/// The short code that identifies a runner for following, like "K7PQ-2MXD".
/// Whoever knows the code can follow that runner, so it works like an invite.
public enum FriendCode {
    /// Letters and digits that cannot be mixed up when read out or typed (no I, L, O, 0, 1).
    public static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    public static let length = 8

    /// A new random code, without the dash.
    public static func make<G: RandomNumberGenerator>(using generator: inout G) -> String {
        String((0..<length).map { _ in alphabet.randomElement(using: &generator)! })
    }

    public static func make() -> String {
        var generator = SystemRandomNumberGenerator()
        return make(using: &generator)
    }

    /// "K7PQ2MXD" shown as "K7PQ-2MXD".
    public static func display(_ code: String) -> String {
        guard code.count == length else { return code }
        let middle = code.index(code.startIndex, offsetBy: length / 2)
        return "\(code[..<middle])-\(code[middle...])"
    }

    /// The code in what someone typed or pasted: any case, with or without dash or spaces,
    /// or a whole invite link or message. Nil when there is no valid code in it.
    public static func parse(_ text: String) -> String? {
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let code = parse(url: url) {
            return code
        }
        // An invite message: look for the link first, then for a code on its own.
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            if let url = URL(string: String(word)), url.scheme != nil, let code = parse(url: url) { return code }
        }
        let cleaned = text.uppercased().filter { $0.isLetter || $0.isNumber }
        if cleaned.count == length, cleaned.allSatisfy(alphabet.contains) { return cleaned }
        for word in text.uppercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }) {
            let candidate = word.filter { $0 != "-" }
            if candidate.count == length, candidate.allSatisfy(alphabet.contains) { return String(candidate) }
        }
        return nil
    }

    /// The code in an invite link `runtrack://follow/K7PQ2MXD`.
    public static func parse(url: URL) -> String? {
        guard url.scheme?.lowercased() == inviteScheme else { return nil }
        let parts = ([url.host ?? ""] + url.pathComponents).filter { !$0.isEmpty && $0 != "/" }
        guard parts.first?.lowercased() == "follow", parts.count >= 2 else { return nil }
        let code = parts[1].uppercased().filter { $0 != "-" }
        return code.count == length && code.allSatisfy(alphabet.contains) ? code : nil
    }

    public static let inviteScheme = "runtrack"

    public static func inviteURL(for code: String) -> URL {
        URL(string: "\(inviteScheme)://follow/\(code)")!
    }
}
