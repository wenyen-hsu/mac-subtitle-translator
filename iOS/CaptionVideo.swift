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

    override init() {
        super.init()
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            message = "裝置不支援子母畫面"
            return
        }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: preview.display, playbackDelegate: self)
        controller = AVPictureInPictureController(contentSource: source)
        controller?.delegate = self
        controller?.requiresLinearPlayback = true
        draw("LiveCaptions", "等待影片播放")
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

    func draw(_ original: String, _ translation: String) {
        let width = 960, height = 400
        var pixel: CVPixelBuffer?
        let settings = [kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, settings, &pixel) == 0, let pixel else { return }
        CVPixelBufferLockBaseAddress(pixel, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.setFillColor(UIColor(red: 0.05, green: 0.10, blue: 0.17, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byWordWrapping
            func line(_ text: String, y: CGFloat, size: CGFloat, color: UIColor) {
                (text as NSString).draw(in: CGRect(x: 28, y: y, width: 904, height: 168), withAttributes: [.paragraphStyle: style, .foregroundColor: color, .font: UIFont.systemFont(ofSize: size, weight: .semibold)])
            }
            line(String(original.suffix(62)), y: translation.isEmpty ? 120 : 30, size: 47, color: .white)
            line(String(translation.suffix(28)), y: 204, size: 58, color: .systemYellow)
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
