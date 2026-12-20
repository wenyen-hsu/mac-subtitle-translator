import AppKit
import CaptureCore

enum SystemSettings {
    @discardableResult
    static func open(_ pane: SystemSettingsPane) -> Bool {
        NSWorkspace.shared.open(pane.url)
    }

    static func openIfNeeded(_ error: Error) {
        guard let captureError = error as? CaptureError,
              let pane = captureError.settingsPane else { return }
        DispatchQueue.main.async { open(pane) }
    }
}
