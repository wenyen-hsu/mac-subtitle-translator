import CaptureCore
import AVKit
import SwiftUI

final class Preview: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

struct SubtitlePreview: UIViewRepresentable {
    let video: CaptionVideo
    func makeUIView(context: Context) -> Preview { video.preview }
    func updateUIView(_ view: Preview, context: Context) {}
}

@MainActor
final class CaptionVideo: NSObject, ObservableObject, @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate, @preconcurrency AVPictureInPictureControllerDelegate {
    let preview = Preview()
    private var controller: AVPictureInPictureController?
    @Published var message = ""
    @Published var floating = false
    var onDismiss: (() -> Void)?
    private var sessionStopping = false
    private var restoring = false
    private var refresh: Task<Void, Never>?
    private var pool: CVPixelBufferPool?
    private(set) var frames = 0
    @Published private(set) var landscape = false
    @Published var alwaysWide = UserDefaults.standard.bool(forKey: "alwaysWideCaptions") {
        didSet {
            UserDefaults.standard.set(alwaysWide, forKey: "alwaysWideCaptions")
            resizeFrame()
        }
    }
    private var frameWidth: Int { alwaysWide || landscape ? 1440 : 960 }
    private var frameHeight: Int { compact ? 180 : 400 }
    var aspectRatio: CGFloat { CGFloat(frameWidth) / CGFloat(frameHeight) }

    func updateOrientation() {
        let device = UIDevice.current.orientation
        // Ignore face-up, face-down and unknown readings between rotations.
        guard device.isLandscape || device.isPortrait else { return }
        setLandscape(device.isLandscape)
    }

    func setLandscape(_ value: Bool) {
        guard landscape != value else { return }
        landscape = value
        if !alwaysWide { resizeFrame() }
    }

    private func resizeFrame() {
        pool = nil
        draw(latest.0, latest.1)
    }

    @Published var compact = UserDefaults.standard.bool(forKey: "compactCaptions") {
        didSet {
            UserDefaults.standard.set(compact, forKey: "compactCaptions")
            resizeFrame()
        }
    }
    @Published var keepListening = UserDefaults.standard.bool(forKey: "keepListening") {
        didSet { UserDefaults.standard.set(keepListening, forKey: "keepListening") }
    }
    private var latest = ("LiveCaptions", tr("等待影片播放", "Waiting for playback"))
    @Published var fontSize = UserDefaults.standard.integer(forKey: "captionFontSize") {
        didSet {
            UserDefaults.standard.set(fontSize, forKey: "captionFontSize")
            draw(latest.0, latest.1)
        }
    }
    @Published var darkBackground = UserDefaults.standard.bool(forKey: "darkCaptions") {
        didSet {
            UserDefaults.standard.set(darkBackground, forKey: "darkCaptions")
            draw(latest.0, latest.1)
        }
    }

    override init() {
        super.init()
        draw(latest.0, latest.1)
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            message = tr("裝置不支援子母畫面", "Picture in Picture is unavailable on this device.")
            return
        }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: preview.display, playbackDelegate: self)
        controller = AVPictureInPictureController(contentSource: source)
        controller?.delegate = self
        controller?.requiresLinearPlayback = true
    }

    func refreshLanguage() {
        message = controller == nil ? tr("裝置不支援子母畫面", "Picture in Picture is unavailable on this device.") : ""
        if latest.0 == "LiveCaptions" || latest.1.isEmpty && latest.0.hasSuffix("…") {
            draw("LiveCaptions", tr("等待影片播放", "Waiting for playback"))
        } else {
            draw(latest.0, latest.1)
        }
    }

    func toggle() {
        if floating { controller?.stopPictureInPicture(); return }
        guard let controller else { return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
            try audio.setActive(true)
            guard controller.isPictureInPicturePossible else {
                message = tr("子母畫面尚未就緒，請稍後再試", "Picture in Picture is not ready. Try again shortly.")
                releaseAudio()
                return
            }
            message = ""
            sessionStopping = false
            restoring = false
            controller.startPictureInPicture()
        } catch { message = error.localizedDescription; releaseAudio() }
    }

    func stop() {
        sessionStopping = true
        controller?.stopPictureInPicture()
        releaseAudio()
    }

    private func releaseAudio() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func drawBackground(in context: CGContext, bounds: CGRect) {
        context.setFillColor(UIColor(red: 0.05, green: 0.10, blue: 0.17, alpha: 1).cgColor)
        context.fill(bounds)
        guard !darkBackground else { return }
        // PiP composites opaque video. Shade the frame without sampling the user's screen.
        let colors = [UIColor(red: 0.24, green: 0.36, blue: 0.45, alpha: 1).cgColor,
                      UIColor(red: 0.08, green: 0.15, blue: 0.22, alpha: 1).cgColor,
                      UIColor(red: 0.18, green: 0.23, blue: 0.36, alpha: 1).cgColor]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: bounds.maxX, y: bounds.maxY), options: [])
        }
        let edge = UIBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), cornerRadius: 36)
        context.addPath(edge.cgPath)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.28).cgColor)
        context.setLineWidth(3)
        context.strokePath()
    }

    func draw(_ original: String, _ translation: String) {
        latest = (original, translation)
        guard refresh == nil else { return }
        refresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self else { return }
            self.refresh = nil
            self.render(self.latest.0, self.latest.1)
        }
    }

    private func render(_ original: String, _ translation: String) {
        let width = frameWidth, height = frameHeight
        if pool == nil {
            let attributes: [CFString: Any] = [
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        var pixel: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == 0, let pixel else { return }
        CVPixelBufferLockBaseAddress(pixel, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            drawBackground(in: context, bounds: CGRect(x: 0, y: 0, width: width, height: height))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byWordWrapping
            let scale: CGFloat = fontSize < 0 ? 0.85 : (fontSize > 0 ? 1.2 : 1)
            func line(_ text: String, center: CGFloat, size: CGFloat, color: UIColor) {
                guard !text.isEmpty else { return }
                let font = UIFont.systemFont(ofSize: size * scale, weight: .semibold)
                let attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style, .foregroundColor: color, .font: font]
                let limit = CGSize(width: CGFloat(width - 56), height: CGFloat.greatestFiniteMagnitude)
                // Keep the latest words visible when the transcriber extends a sentence.
                let tail = text.suffix(width / 8)
                var low = 1
                var high = tail.count
                while low < high {
                    let count = (low + high + 1) / 2
                    let candidate = String(tail.suffix(count)) as NSString
                    let rect = candidate.boundingRect(with: limit, options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
                    if rect.height <= (compact ? font.lineHeight * 1.4 : 180) { low = count } else { high = count - 1 }
                }
                var suffix = text.suffix(low)
                if suffix.count < text.count, let first = suffix.first, first.isASCII,
                   text[text.index(before: suffix.startIndex)].isLetter,
                   let space = suffix.firstIndex(of: " ") {
                    suffix = suffix[suffix.index(after: space)...]
                }
                let visible = String(suffix) as NSString
                let rect = visible.boundingRect(with: limit, options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
                visible.draw(in: CGRect(x: 28, y: center - ceil(rect.height) / 2, width: limit.width, height: 180), withAttributes: attributes)
            }
            if compact {
                line(translation.isEmpty ? tr("等待譯文…", "Waiting for translation…") : translation, center: 90, size: 58, color: .systemYellow)
            } else {
                line(original, center: translation.isEmpty ? 200 : 105, size: 47, color: .white)
                line(translation, center: 295, size: 58, color: .systemYellow)
            }
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixel, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var frame: CMSampleBuffer?
        guard let format, CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixel, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &frame) == 0, let frame else { return }
        let renderer = preview.display.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(frame)
        frames += 1
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) { floating = true }
    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        restoring = true
        completion(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        floating = false
        releaseAudio()
        if !restoring && !sessionStopping { onDismiss?() }
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) { message = error.localizedDescription; releaseAudio() }
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) { if !playing { controller.stopPictureInPicture() } }
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange { CMTimeRange(start: .zero, duration: .positiveInfinity) }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion completionHandler: @escaping () -> Void) { completionHandler() }
}
