import UIKit
import AVFoundation
import ScreenCaptureKit
import CaptureCore

struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String, settings: SystemSettingsPane? = nil) {
        errorDescription = settings == .translationLanguages ? "請先下載英語與繁體中文翻譯資源，或切換成只顯示原文。" : message
    }
}

final class AudioSink: NSObject, SCStreamOutput {
    let (audio, input) = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .bufferingNewest(160))
    var report: ((Double, Double) -> Void)?
    private var seconds = 0.0
    private var audible = 0.0
    private var nextReport = 0.0

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, sample.numSamples > 0,
              let description = sample.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: asbd),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples)) else { return }
        buffer.frameLength = buffer.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples), into: buffer.mutableAudioBufferList) == noErr else { return }
        let duration = Double(buffer.frameLength) / format.sampleRate
        seconds += duration
        if let channels = buffer.floatChannelData {
            let count = Int(buffer.frameLength)
            if (0..<Int(format.channelCount)).contains(where: { channel in
                stride(from: 0, to: count, by: 8).contains { abs(channels[channel][$0 * buffer.stride]) > 0.0001 }
            }) { audible += duration }
        }
        if seconds >= nextReport {
            nextReport = seconds + 0.25
            report?(seconds, audible)
        }
        input.yield(buffer)
    }
}

@MainActor
final class Session: NSObject, ObservableObject, SCContentSharingPickerObserver, SCStreamDelegate {
    @Published var status = "準備就緒"
    @Published var active = false
    @Published var translate = true
    @Published var original = ""
    @Published var translated = ""
    @Published var received = 0.0
    @Published var audible = 0.0
    @Published var timing = CaptionTiming()
    @Published var performance = ""
    private var initialBattery: Float = -1
    private var initialFrames = 0
    private var startedAt = 0.0
    private var nextReading = 0.0
    private var worstHeat = 0

    private func updatePerformance() {
        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        guard elapsed > 0 else { return }
        let battery = UIDevice.current.batteryLevel
        let change = initialBattery >= 0 && battery >= 0 ? String(format: "%+.0f%%", (battery - initialBattery) * 100) : "—"
        let heat = ProcessInfo.processInfo.thermalState.rawValue
        worstHeat = max(worstHeat, heat)
        let labels = ["正常", "微熱", "高溫", "過熱"]
        let rate = Double(video.frames - initialFrames) / elapsed
        performance = String(format: "%.0f 秒 · 電量 %@ · 熱狀態 %@（最高 %@）· %.2f 畫格/秒", elapsed, change, labels[min(heat, 3)], labels[min(worstHeat, 3)], rate)
    }
    let video = CaptionVideo()
    private var stream: SCStream?
    private var sink: AudioSink?
    private var task: Task<Void, Never>?
    private var waiting = false
    private let picker = SCContentSharingPicker.shared

    override init() {
        super.init()
        picker.add(self)
        video.onDismiss = { [weak self] in
            guard let self, self.active else { return }
            if self.video.keepListening {
                self.status = "浮窗已關閉，仍在擷取"
            } else {
                self.stop("浮窗已關閉，已停止擷取")
            }
        }
    }

    func start() {
        guard !active else { return }
        var config = SCContentSharingPickerConfiguration()
        config.showsMicrophoneControl = false
        config.showsCameraControl = false
        picker.defaultConfiguration = config
        picker.isActive = true
        waiting = true
        active = true
        received = 0
        audible = 0
        timing = CaptionTiming()
        performance = ""
        nextReading = 0
        worstHeat = 0
        if !translate { video.compact = false }
        original = ""
        translated = ""
        status = "請選擇整個螢幕"
        video.draw(status, "")
        picker.present()
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard waiting else { return }
            waiting = false
            await begin(filter)
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in if waiting { stop("已取消擷取") } }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in if waiting { stop(error.localizedDescription) } }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in if self.stream === stream { stop(error.localizedDescription) } }
    }

    private func begin(_ filter: SCContentFilter) async {
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        let capture = SCStream(filter: filter, configuration: config, delegate: self)
        stream = capture
        let output = AudioSink()
        sink = output
        output.report = { [weak self, weak capture] received, audible in
            Task { @MainActor in
                guard let self, let capture, self.stream === capture else { return }
                self.received = received
                self.audible = audible
                if received >= self.nextReading && self.startedAt > 0 {
                    self.updatePerformance()
                    self.nextReading = received + 5
                }
            }
        }
        do {
            try capture.addStreamOutput(output, type: .audio, sampleHandlerQueue: DispatchQueue(label: "LiveCaptions.audio"))
            try await capture.startCapture()
            guard stream === capture else { try? await capture.stopCapture(); return }
            UIDevice.current.isBatteryMonitoringEnabled = true
            initialBattery = UIDevice.current.batteryLevel
            initialFrames = video.frames
            startedAt = ProcessInfo.processInfo.systemUptime
            status = "準備辨識英文…"
            let pipeline = CaptionPipeline(source: "en-US", target: translate ? "zh-Hant" : nil,
                                           showOriginal: !video.compact, onTiming: { [weak self] sample in
                if self?.stream === capture { self?.timing = sample }
            })
            task = Task { [weak self] in
                do {
                    try await pipeline.run(output.audio) { [weak self] text, translation in
                        guard let self, self.stream === capture, !Task.isCancelled else { return }
                        if text.hasSuffix("…") && self.original.isEmpty {
                            self.status = text
                        } else {
                            self.status = "辨識中"
                            self.original = text
                            self.translated = translation
                        }
                        self.video.draw(text, translation)
                    }
                    if self?.stream === capture { self?.stop("辨識已結束") }
                } catch {
                    if self?.stream === capture { self?.stop(error.localizedDescription) }
                }
            }
        } catch { if stream === capture { stop(error.localizedDescription) } }
    }

    func stop(_ message: String = "已停止，保留最後一段字幕") {
        waiting = false
        if startedAt > 0 {
            updatePerformance()
            startedAt = 0
            UIDevice.current.isBatteryMonitoringEnabled = false
        }
        active = false
        status = message
        task?.cancel()
        task = nil
        sink?.input.finish()
        sink = nil
        video.stop()
        let previous = stream
        stream = nil
        picker.isActive = false
        Task { try? await previous?.stopCapture() }
    }
}
