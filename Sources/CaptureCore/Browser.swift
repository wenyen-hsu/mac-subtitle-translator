import Foundation

public enum Browser: String, CaseIterable, Sendable {
    case chrome = "Google Chrome"
    case safari = "Safari"

    public func accepts(_ bundle: String, playing: Bool) -> Bool {
        guard playing else { return false }
        switch self {
        case .chrome:
            return bundle == "com.google.Chrome" || bundle == "com.google.Chrome.helper"
                || bundle.hasPrefix("com.google.Chrome.helper.")
        case .safari:
            return bundle == "com.apple.Safari" || bundle == "com.apple.Safari.WebContent"
                || bundle == "com.apple.WebKit.GPU"
        }
    }
}

public enum AudioSource: CaseIterable, Hashable, Sendable {
    case browser(Browser)
    case system

    public static let allCases = Browser.allCases.map(AudioSource.browser) + [.system]

    public var title: String {
        switch self {
        case .browser(let browser): return browser.rawValue
        case .system: return tr("整台 Mac 音訊", "All Mac Audio")
        }
    }

    public var notice: String? {
        switch self {
        case .system:
            return tr("包含其他 App 與通知的播放聲音。", "Includes playback from other apps and notifications.")
        case .browser(.safari):
            return tr("可能同時錄到其他 WebKit App，請先暫停其播放", "May also capture other WebKit apps — pause their playback first")
        case .browser(.chrome): return nil
        }
    }
}

public func frameCount(bytes: UInt32, bytesPerFrame: UInt32) -> UInt32? {
    guard bytesPerFrame > 0, bytes > 0, bytes % bytesPerFrame == 0 else { return nil }
    return bytes / bytesPerFrame
}

// -80 dBFS. A silent capture alone cannot establish the cause.
public func containsSignal(_ samples: some Sequence<Float>) -> Bool {
    samples.contains { $0.isFinite && abs($0) > 0.0001 }
}
