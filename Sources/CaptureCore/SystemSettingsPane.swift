import Foundation

public enum SystemSettingsPane: String, CaseIterable, Sendable {
    case translationLanguages
    case systemAudioCapture
    case speechRecognition

    public var url: URL {
        switch self {
        case .translationLanguages:
            URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension?translation")!
        case .systemAudioCapture:
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AudioCapture")!
        case .speechRecognition:
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_SpeechRecognition")!
        }
    }

    public var title: String {
        switch self {
        case .translationLanguages: tr("翻譯語言下載", "Translation Languages")
        case .systemAudioCapture: tr("系統音訊錄製權限", "System Audio Recording")
        case .speechRecognition: tr("語音辨識權限", "Speech Recognition")
        }
    }
}
