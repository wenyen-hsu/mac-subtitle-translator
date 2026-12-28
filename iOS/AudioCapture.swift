import UIKit
import AVFoundation
import ScreenCaptureKit
import CaptureCore

struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String, settings: SystemSettingsPane? = nil) {
        errorDescription = settings == .translationLanguages ? tr("請先下載所選翻譯語言包，或開啟只顯示原文。", "Download the selected translation languages or enable original only.") : message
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
    @Published var status = tr("準備就緒", "Ready")
    @Published private(set) var active = false
    @Published private(set) var stopping = false
    @Published private(set) var needsStopRetry = false
    @Published private(set) var capturing = false
    private var starting = false
    private var stopMessage = ""
    private var options = CaptionOptions()
    @Published var original = ""
    @Published var translated = ""
    @Published var received = 0.0
    @Published var audible = 0.0
    @Published var timing = CaptionTiming()
    @Published private var reading: (elapsed: Double, change: String, heat: Int, rate: Double)?
    var performance: String {
        guard let reading else { return "" }
        let labels = UILanguage.current == .zh ? ["正常", "微熱", "高溫", "過熱"] : ["Normal", "Fair", "Serious", "Critical"]
        return String(format: tr("%.0f 秒 · 電量 %@ · 熱狀態 %@（最高 %@）· %.2f 畫格/秒",
                                 "%.0fs · Battery %@ · Thermal %@ (peak %@) · %.2f fps"),
                      reading.elapsed, reading.change, labels[min(reading.heat, 3)], labels[min(worstHeat, 3)], reading.rate)
    }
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
        let rate = Double(video.frames - initialFrames) / elapsed
        reading = (elapsed, change, heat, rate)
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
        NotificationCenter.default.addObserver(self, selector: #selector(thermalChanged),
            name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        video.onDismiss = { [weak self] in
            guard let self, self.capturing else { return }
            if self.video.keepListening {
                self.status = tr("浮窗已關閉，仍在擷取", "PiP closed. Capture continues.")
            } else {
                self.stop(tr("浮窗已關閉，已停止擷取", "PiP closed. Capture stopped."))
            }
        }
    }

    @Published private(set) var testRemaining: Int?
    @Published private(set) var report = ""
    @Published var reportPending = false
    private var test: LatencyTest?
    private var testTimer: Task<Void, Never>?
    private var testOwnsCapture = false

    @objc nonisolated private func thermalChanged() {
        let heat = ProcessInfo.processInfo.thermalState.rawValue
        Task { @MainActor [weak self] in self?.sampleTest(heat: heat) }
    }

    private func sampleTest(heat: Int = ProcessInfo.processInfo.thermalState.rawValue, final: Bool = false) {
        guard let elapsed = test?.elapsed else { return }
        let phone = UIDevice.current
        test?.sample(seconds: elapsed, heat: heat, level: phone.batteryLevel, power: phone.batteryState.rawValue,
                     audio: received, sound: audible, frameCount: video.frames, final: final)
    }

    private var testDuration = TestDuration.quick

    func runTest(_ selection: CaptionOptions, duration: TestDuration) {
        guard testRemaining == nil else { return }
        testDuration = duration
        reportPending = false
        testRemaining = duration.rawValue
        testOwnsCapture = !active
        if !active { start(selection) }
        if startedAt > 0 { beginTest() }
    }

    private func beginTest() {
        guard testRemaining != nil, test == nil else { return }
        test = LatencyTest(duration: testDuration, received: received, audible: audible, frames: video.frames, battery: UIDevice.current.batteryLevel)
        sampleTest()
        let limit = testDuration.rawValue
        testTimer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, let elapsed = self.test?.elapsed else { return }
                if elapsed >= Double(limit) {
                    let shouldStop = self.testOwnsCapture
                    self.finishTest(completed: true)
                    if shouldStop { self.stop() }
                    return
                }
                self.sampleTest()
                self.testRemaining = limit - Int(elapsed)
            }
        }
    }

    private func finishTest(completed: Bool) {
        testTimer?.cancel()
        testTimer = nil
        testRemaining = nil
        testOwnsCapture = false
        sampleTest(final: true)
        guard let test else { return }
        report = test.summary(options: options, compact: video.compact, audio: received, sound: audible,
                              frameCount: video.frames, level: UIDevice.current.batteryLevel,
                              heat: ProcessInfo.processInfo.thermalState.rawValue, completed: completed)
        self.test = nil
        reportPending = completed
    }

    func start(_ selection: CaptionOptions) {
        guard !active else { return }
        options = selection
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
        reading = nil
        nextReading = 0
        worstHeat = 0
        if options.translationTarget == nil { video.compact = false }
        original = ""
        translated = ""
        status = tr("請選擇整個螢幕", "Select Entire Screen")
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
        Task { @MainActor in if waiting { stop(tr("已取消擷取", "Capture canceled")) } }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in if waiting { stop(error.localizedDescription) } }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            let reason = stopping ? stopMessage : tr("系統已結束分享。", "System sharing ended. ") + error.localizedDescription
            finishCapture(reason) }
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
                guard let self, let capture, self.stream === capture, self.capturing else { return }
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
            starting = true
            try await capture.startCapture()
            guard stream === capture else { try? await capture.stopCapture(); return }
            starting = false
            if stopping {
                requestStop(capture)
                return
            }
            capturing = true
            UIDevice.current.isBatteryMonitoringEnabled = true
            initialBattery = UIDevice.current.batteryLevel
            initialFrames = video.frames
            startedAt = ProcessInfo.processInfo.systemUptime
            beginTest()
            status = tr("準備辨識…", "Preparing recognition…") + " " + options.spokenLanguages.map(\.title).joined(separator: " + ")
            let pipeline = CaptionPipeline(source: options.source.rawValue, target: options.translationTarget,
                                           secondary: options.secondary?.rawValue,
                                           showOriginal: !video.compact, onTiming: { [weak self] sample in
                guard let self, self.stream === capture, self.capturing else { return }
                self.timing = sample
                self.test?.record(sample, heat: ProcessInfo.processInfo.thermalState.rawValue)
            })
            task = Task { [weak self] in
                do {
                    try await pipeline.run(output.audio) { [weak self] text, translation in
                        guard let self, self.stream === capture, self.capturing, !Task.isCancelled else { return }
                        if text.hasSuffix("…") && self.original.isEmpty {
                            self.status = text
                        } else {
                            self.status = tr("辨識中", "Transcribing")
                            self.original = text
                            self.translated = translation
                        }
                        self.video.draw(text, translation)
                    }
                    if self?.stream === capture, self?.capturing == true { self?.stop(tr("辨識已結束", "Transcription ended")) }
                } catch {
                    if self?.stream === capture, self?.capturing == true { self?.stop(error.localizedDescription) }
                }
            }
        } catch {
            if stream === capture { finishCapture(error.localizedDescription) }
        }
    }

    func stop(_ message: String = tr("已停止，保留最後一段字幕", "Stopped. Last caption retained.")) {
        guard active, !stopping else { return }
        stopMessage = message
        stopping = true
        needsStopRetry = false
        status = tr("正在停止分享…", "Stopping screen sharing…")
        endProcessing()
        guard let stream else { finishCapture(message); return }
        // If the picker just returned, finish starting before requesting a stop.
        if !starting { requestStop(stream) }
    }

    private func requestStop(_ capture: SCStream) {
        Task {
            do {
                try await capture.stopCapture()
                guard stream === capture else { return }
                finishCapture(stopMessage)
            } catch {
                guard stream === capture else { return }
                stopping = false
                needsStopRetry = true
                status = tr("未能確認停止。請重試或點 iOS 分享指示停止。", "Stop not confirmed. Retry or stop via the iOS sharing indicator.")
            }
        }
    }

    private func endProcessing() {
        capturing = false
        waiting = false
        finishTest(completed: false)
        if startedAt > 0 {
            updatePerformance()
            startedAt = 0
            UIDevice.current.isBatteryMonitoringEnabled = false
        }
        task?.cancel()
        task = nil
        sink?.input.finish()
        sink = nil
        video.stop()
    }

    private func finishCapture(_ message: String) {
        if !stopping && !needsStopRetry { endProcessing() }
        stream = nil
        starting = false
        picker.isActive = false
        stopping = false
        needsStopRetry = false
        active = false
        status = message
    }
}
