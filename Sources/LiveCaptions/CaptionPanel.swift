import AppKit

@MainActor
final class CaptionPanel: NSPanel {
    private let original = NSTextField(wrappingLabelWithString: "")
    private let translated = NSTextField(wrappingLabelWithString: "")

    init() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
        let width = min(880, screen.width - 48)
        let frame = NSRect(x: screen.midX - width / 2, y: screen.minY + 70, width: width, height: 148)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        let stack = NSStackView(views: [original, translated])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.wantsLayer = true
        stack.layer?.cornerRadius = 16
        stack.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 18, bottom: 12, right: 18)
        for label in [original, translated] {
            label.alignment = .center
            label.textColor = .white
            label.isSelectable = false
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byWordWrapping
            label.preferredMaxLayoutWidth = width - 36
            label.widthAnchor.constraint(equalToConstant: width - 36).isActive = true
        }
        original.font = .systemFont(ofSize: 19, weight: .medium)
        translated.font = .systemFont(ofSize: 24, weight: .semibold)
        translated.textColor = NSColor(red: 1, green: 0.9, blue: 0.57, alpha: 1)
        contentView = stack
        setFrameAutosaveName("LiveCaptions.overlay")
    }

    func show(_ source: String, _ target: String) {
        original.stringValue = String(source.suffix(110))
        translated.stringValue = String(target.suffix(64))
        original.isHidden = source.isEmpty
        translated.isHidden = target.isEmpty
        let height = contentView?.fittingSize.height ?? 100
        var next = frame
        next.size.height = max(54, height)
        setFrame(next, display: true)
        if !isVisible { orderFrontRegardless() }
    }
}
