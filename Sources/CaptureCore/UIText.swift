import Foundation

public enum UILanguage: String, CaseIterable {
    case zh = "繁體中文"
    case en = "English"

    public static let key = "LiveCaptions.uiLanguage"

    // In-memory value is the single source of truth while the app runs. It is
    // loaded once from defaults (falling back to the system languages) and every
    // write updates both memory and defaults, so external defaults edits can never
    // flip the UI mid-session.
    private static var cached: UILanguage = {
        if let stored = UserDefaults.standard.string(forKey: key),
           let language = UILanguage(rawValue: stored) { return language }
        return Locale.preferredLanguages.first?.hasPrefix("zh") == true ? .zh : .en
    }()

    public static var current: UILanguage {
        get { cached }
        set {
            cached = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }
}

public func tr(_ zh: String, _ en: String) -> String {
    UILanguage.current == .en ? en : zh
}
