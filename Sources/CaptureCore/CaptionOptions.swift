public enum CaptionLanguage: String, CaseIterable {
    case english = "en-US"
    case chinese = "zh-TW"
    case chineseSimplified = "zh-CN"
    case japanese = "ja-JP"
    case korean = "ko-KR"
    case french = "fr-FR"
    case german = "de-DE"
    case spanish = "es-ES"
    case italian = "it-IT"
    case portuguese = "pt-BR"
    case hindi = "hi-IN"
    case arabic = "ar-SA"
    case dutch = "nl-NL"
    case polish = "pl-PL"
    case vietnamese = "vi-VN"
    case indonesian = "id-ID"
    case russian = "ru-RU"
    case thai = "th-TH"
    case turkish = "tr-TR"
    case ukrainian = "uk-UA"

    public var title: String {
        switch self {
        case .english: "English"
        case .chinese: "繁體中文"
        case .chineseSimplified: "简体中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        case .french: "Français"
        case .german: "Deutsch"
        case .spanish: "Español"
        case .italian: "Italiano"
        case .portuguese: "Português (Brasil)"
        case .hindi: "हिन्दी"
        case .arabic: "العربية"
        case .dutch: "Nederlands"
        case .polish: "Polski"
        case .vietnamese: "Tiếng Việt"
        case .indonesian: "Bahasa Indonesia"
        case .russian: "Русский"
        case .thai: "ไทย"
        case .turkish: "Türkçe"
        case .ukrainian: "Українська"
        }
    }

    public var translationID: String {
        switch self {
        case .english: "en"
        case .chinese: "zh-Hant"
        case .chineseSimplified: "zh-Hans"
        case .japanese: "ja"
        case .korean: "ko"
        case .french: "fr"
        case .german: "de"
        case .spanish: "es"
        case .italian: "it"
        case .portuguese: "pt-BR"
        case .hindi: "hi"
        case .arabic: "ar"
        case .dutch: "nl"
        case .polish: "pl"
        case .vietnamese: "vi"
        case .indonesian: "id"
        case .russian: "ru"
        case .thai: "th"
        case .turkish: "tr"
        case .ukrainian: "uk"
        }
    }

    public var appleSpeechLocale: String? {
        switch self {
        case .english, .chinese, .chineseSimplified, .japanese, .korean, .french, .german,
             .spanish, .italian, .portuguese, .hindi:
            rawValue
        default:
            nil
        }
    }

    public var offlineSpeechCode: String? {
        switch self {
        case .english, .chinese, .chineseSimplified, .japanese, .korean, .french, .german,
             .spanish, .italian, .portuguese, .arabic, .dutch, .polish, .vietnamese:
            String(rawValue.prefix(2))
        default:
            nil
        }
    }

    public func supportsSource(in engine: CaptionEngine) -> Bool {
        switch engine {
        case .apple: appleSpeechLocale != nil
        case .downloaded: offlineSpeechCode != nil
        }
    }

    public static func sources(for engine: CaptionEngine) -> [Self] {
        allCases.filter { $0.supportsSource(in: engine) }
    }
}

public enum CaptionMode: String, CaseIterable {
    case both
    case original
    case translated

    public var title: String {
        switch self {
        case .both: tr("雙語", "Bilingual")
        case .original: tr("只顯示原文", "Original only")
        case .translated: tr("只顯示譯文", "Translation only")
        }
    }
}

public struct CaptionOptions {
    public var source = CaptionLanguage.english
    public var secondary: CaptionLanguage?
    public var spokenLanguages: [CaptionLanguage] {
        guard let secondary, secondary != source else { return [source] }
        return [source, secondary]
    }
    public var target = CaptionLanguage.chinese
    public var mode = CaptionMode.both
    public init() {}

    public var translationTarget: String? {
        mode == .original || spokenLanguages.allSatisfy { $0 == target } ? nil : target.translationID
    }

    public mutating func normalizeSource(for engine: CaptionEngine) {
        guard !source.supportsSource(in: engine),
              let fallback = CaptionLanguage.sources(for: engine).first else { return }
        source = fallback
    }

    public func lines(_ original: String, _ translation: String) -> [String] {
        guard translationTarget != nil, !translation.isEmpty else { return [original, ""] }
        return [mode == .translated ? "" : original, translation]
    }
}
