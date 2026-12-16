import Foundation

public enum Browser: String, CaseIterable {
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

public func frameCount(bytes: UInt32, bytesPerFrame: UInt32) -> UInt32? {
    guard bytesPerFrame > 0, bytes > 0, bytes % bytesPerFrame == 0 else { return nil }
    return bytes / bytesPerFrame
}

// -80 dBFS. A silent capture alone cannot establish the cause.
public func containsSignal(_ samples: some Sequence<Float>) -> Bool {
    samples.contains { $0.isFinite && abs($0) > 0.0001 }
}
