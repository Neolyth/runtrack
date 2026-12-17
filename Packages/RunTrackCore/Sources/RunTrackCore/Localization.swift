import Foundation

/// Translations for the text the shared code makes.
///
/// Keys are the English text, so English needs no table. Other languages live in
/// `Resources/<language>.lproj/Localizable.strings`. The language follows the app's
/// (the iPhone's language, or the one picked for RunTrack in iOS Settings).
enum L10n {
    /// The translated text for an English key.
    static func tr(_ key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: .module, value: key, comment: "")
    }

    /// The translated text with its `%@` (or `%1$@`) placeholders filled in, in order.
    /// Values are passed as text, so numbers are formatted by the caller. `%%` is a percent sign.
    static func tr(_ key: String, _ args: String...) -> String {
        fill(tr(key), args)
    }

    static func fill(_ format: String, _ args: [String]) -> String {
        var result = ""
        var next = 0
        var i = format.startIndex
        while i < format.endIndex {
            let c = format[i]
            guard c == "%", let j = format.index(i, offsetBy: 1, limitedBy: format.endIndex), j < format.endIndex else {
                result.append(c); i = format.index(after: i); continue
            }
            if format[j] == "%" { result.append("%"); i = format.index(after: j); continue }
            if format[j] == "@" {
                if next < args.count { result += args[next] }
                next += 1
                i = format.index(after: j); continue
            }
            // Positional: %2$@
            var k = j, digits = ""
            while k < format.endIndex, format[k].isNumber { digits.append(format[k]); k = format.index(after: k) }
            if !digits.isEmpty, k < format.endIndex, format[k] == "$",
               let at = format.index(k, offsetBy: 1, limitedBy: format.endIndex), at < format.endIndex, format[at] == "@",
               let n = Int(digits), n >= 1 {
                if n <= args.count { result += args[n - 1] }
                i = format.index(after: at); continue
            }
            result.append(c); i = format.index(after: i)
        }
        return result
    }
}

/// Languages the app speaks, for text built in code (spoken directions).
public enum AppLanguage: String, Sendable, CaseIterable {
    case english = "en"
    case german = "de"

    /// The language the app runs in now.
    public static var current: AppLanguage {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return code.hasPrefix("de") ? .german : .english
    }

    /// A BCP 47 code for speech, like "de-DE".
    public var speechCode: String {
        switch self {
        case .english: return "en-GB"
        case .german: return "de-DE"
        }
    }
}
