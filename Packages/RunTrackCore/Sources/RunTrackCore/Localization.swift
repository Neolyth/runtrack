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

    /// The translated text with `%@` / `%d` style values filled in.
    static func tr(_ key: String, _ args: CVarArg...) -> String {
        String(format: tr(key), locale: Locale.current, arguments: args)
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
