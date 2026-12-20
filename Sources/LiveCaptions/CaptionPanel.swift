import AppKit

private final class PassiveGlassEffectView: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class CaptionPanel: NSPanel {
    private let original = NSTextField(wrappingLabelWithString: "")
    private let translated = NSTextField(wrappingLabelWithString: "")
    private let stack: NSStackView

    init() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
        let width = min(880, screen.width - 48)
        let frame = NSRect(x: screen.midX - width / 2, y: screen.minY + 70, width: width, height: 148)
        let captionStack = NSStackView(views: [original, translated])
        self.stack = captionStack
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        captionStack.orientation = .vertical
        captionStack.alignment = .centerX
        captionStack.spacing = 6
        captionStack.edgeInsets = NSEdgeInsets(top: 12, left: 18, bottom: 12, right: 18)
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
        let glass = PassiveGlassEffectView()
        glass.cornerRadius = 22
        glass.style = .clear
        glass.tintColor = NSColor.black.withAlphaComponent(0.4)
        glass.contentView = captionStack
        contentView = glass
        setFrameAutosaveName("LiveCaptions.overlay")
    }

    func show(_ source: String, _ target: String) {
        original.stringValue = String(source.suffix(110))
        translated.stringValue = String(target.suffix(64))
        original.isHidden = source.isEmpty
        translated.isHidden = target.isEmpty
        let height = max(54, stack.fittingSize.height)
        if abs(height - frame.size.height) > 0.5 {
            var next = frame
            next.size.height = height
            setFrame(next, display: true)
        }
        if !isVisible { orderFrontRegardless() }
    }
}
