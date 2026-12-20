import Foundation

public enum UILanguage: String, CaseIterable {
    case zh = "繁體中文"
    case en = "English"

    public static let key = "LiveCaptions.uiLanguage"

    public static var current: UILanguage {
        get {
            if let stored = UserDefaults.standard.string(forKey: key),
               let language = UILanguage(rawValue: stored) { return language }
            return Locale.preferredLanguages.first?.hasPrefix("zh") == true ? .zh : .en
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

public func tr(_ zh: String, _ en: String) -> String {
    UILanguage.current == .en ? en : zh
}
