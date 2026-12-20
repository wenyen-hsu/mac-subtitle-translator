import Foundation

public enum CaptionEngine: String, CaseIterable {
    case apple, downloaded

    public var title: String {
        switch self {
        case .apple: tr("Apple 內建", "Apple Built-in")
        case .downloaded: "Cohere Nano + Hy-MT3"
        }
    }

    private static let key = "LiveCaptions.engine"

    public static func selected(in defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: key) ?? "") ?? .apple
    }

    public func save(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.key)
    }
}
