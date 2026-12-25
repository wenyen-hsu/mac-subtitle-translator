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
    private var latest = ("LiveCaptions", "等待影片播放")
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
            message = "裝置不支援子母畫面"
            return
        }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: preview.display, playbackDelegate: self)
        controller = AVPictureInPictureController(contentSource: source)
        controller?.delegate = self
        controller?.requiresLinearPlayback = true
    }

    func toggle() {
        if floating { stop(); return }
        guard let controller else { return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
            try audio.setActive(true)
            guard controller.isPictureInPicturePossible else {
                message = "子母畫面尚未就緒，請稍後再試"
                releaseAudio()
                return
            }
            message = ""
            controller.startPictureInPicture()
        } catch { message = error.localizedDescription; releaseAudio() }
    }

    func stop() {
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
        let width = 960, height = 400
        var pixel: CVPixelBuffer?
        let settings = [kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, settings, &pixel) == 0, let pixel else { return }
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
                let limit = CGSize(width: 904, height: CGFloat.greatestFiniteMagnitude)
                // Keep the latest words visible when the transcriber extends a sentence.
                let tail = text.suffix(120)
                var low = 1
                var high = tail.count
                while low < high {
                    let count = (low + high + 1) / 2
                    let candidate = String(tail.suffix(count)) as NSString
                    let rect = candidate.boundingRect(with: limit, options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
                    if rect.height <= 180 { low = count } else { high = count - 1 }
                }
                let visible = String(tail.suffix(low)) as NSString
                let rect = visible.boundingRect(with: limit, options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
                visible.draw(in: CGRect(x: 28, y: center - ceil(rect.height) / 2, width: 904, height: 180), withAttributes: attributes)
            }
            line(original, center: translation.isEmpty ? 200 : 105, size: 47, color: .white)
            line(translation, center: 295, size: 58, color: .systemYellow)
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
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) { floating = true }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) { floating = false; releaseAudio() }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) { message = error.localizedDescription; releaseAudio() }
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) { if !playing { stop() } }
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange { CMTimeRange(start: .zero, duration: .positiveInfinity) }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion completionHandler: @escaping () -> Void) { completionHandler() }
}
