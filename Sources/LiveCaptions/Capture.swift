import Foundation
import CoreAudio
import AudioToolbox
import AVFoundation
import CaptureCore

struct CaptureError: LocalizedError {
    let errorDescription: String?
    let settingsPane: SystemSettingsPane?

    init(_ message: String, settings settingsPane: SystemSettingsPane? = nil) {
        errorDescription = message
        self.settingsPane = settingsPane
    }
}

private func check(_ status: OSStatus, _ operation: String) throws {
    guard status != noErr else { return }
    if status == kAudioHardwareIllegalOperationError {
        throw CaptureError(
            tr("\(operation) 失敗（\(status)），請允許系統音訊錄製；已開啟對應設定", "\(operation) failed (\(status)); allow system audio recording — the settings page has been opened"),
            settings: .systemAudioCapture
        )
    }
    throw CaptureError(tr("\(operation) 失敗（\(status)）", "\(operation) failed (\(status))"))
}

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                               mElement: kAudioObjectPropertyElementMain)
}

private func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         _ initial: T) throws -> T {
    var key = address(selector)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    try withUnsafeMutablePointer(to: &value) {
        try check(AudioObjectGetPropertyData(object, &key, 0, nil, &size, $0), tr("讀取音訊屬性", "Read audio property"))
    }
    return value
}

func playingProcesses() throws -> [AudioObjectID: String] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var key = address(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    try check(AudioObjectGetPropertyDataSize(system, &key, 0, nil, &size), tr("取得音訊程序數", "Get audio process count"))
    guard size > 0 else { return [:] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    try check(AudioObjectGetPropertyData(system, &key, 0, nil, &size, &ids), tr("取得音訊程序", "Get audio processes"))
    var playing: [AudioObjectID: String] = [:]
    for id in ids {
        guard let active = try? property(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)),
              let bundle = try? property(id, kAudioProcessPropertyBundleID, Optional<Unmanaged<CFString>>.none)
        else { continue }
        let name = bundle.takeRetainedValue() as String
        if active != 0 { playing[id] = name }
    }
    return playing
}

// Only the serial IO queue writes this state. Read it after stopping and draining IO.
private final class Writer: @unchecked Sendable {
    let file: ExtAudioFileRef
    let stride: UInt32
    var status: OSStatus = noErr

    init(file: ExtAudioFileRef, stride: UInt32) {
        self.file = file
        self.stride = stride
    }

    func append(_ input: UnsafePointer<AudioBufferList>) {
        guard status == noErr, input.pointee.mNumberBuffers > 0,
              let frames = frameCount(bytes: input.pointee.mBuffers.mDataByteSize,
                                      bytesPerFrame: stride) else { return }
        status = ExtAudioFileWriteAsync(file, frames, input)
    }
}

final class Capture {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    private var writer: Writer?
    private let queue = DispatchQueue(label: "local.LiveCaptions.io")

    typealias Receiver = @Sendable (UnsafePointer<AudioBufferList>) -> Void

    func stream(_ source: AudioSource, level: @escaping @Sendable (Float) -> Void = { _ in }) throws -> AsyncStream<AVAudioPCMBuffer> {
        let (stream, continuation) = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .bufferingNewest(100))
        let meter = PeakMeter(report: level)
        try startTap(source) { format in
            let stride = format.mBytesPerFrame
            guard let pcm = AVAudioFormat(streamDescription: &format) else { throw CaptureError(tr("無法讀取 PCM 格式", "Cannot read PCM format")) }
            return { input in
                guard input.pointee.mNumberBuffers > 0,
                      let count = frameCount(bytes: input.pointee.mBuffers.mDataByteSize, bytesPerFrame: stride),
                      let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: count) else { return }
                buffer.frameLength = count
                let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                let dest = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                guard source.count == dest.count else { return }
                // The tap owns its buffers only for the duration of this callback.
                for i in source.indices {
                    guard let from = source[i].mData, let to = dest[i].mData,
                          source[i].mDataByteSize == dest[i].mDataByteSize else { return }
                    to.copyMemory(from: from, byteCount: Int(source[i].mDataByteSize))
                }
                meter.sample(buffer)
                continuation.yield(buffer)
            }
        }
        return stream
    }

    private func startTap(_ source: AudioSource, prepare: (inout AudioStreamBasicDescription) throws -> Receiver) throws {
        guard tap == 0 else { throw CaptureError(tr("正在錄音", "Capture is already active")) }
        let description: CATapDescription
        switch source {
        case .system:
            // Include apps that start playing after capture begins.
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        case .browser(let browser):
            let ids = try playingProcesses().filter { browser.accepts($0.value, playing: true) }.map { $0.key }
            guard !ids.isEmpty else {
                throw CaptureError(tr("請先在 \(browser.rawValue) 播放有聲影片", "Play a video with sound in \(browser.rawValue) first"))
            }
            description = CATapDescription(stereoMixdownOfProcesses: ids)
        }
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.name = "LiveCaptions"
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), tr("建立音訊擷取", "Create audio tap"))
            let config: [String: Any] = [
                kAudioAggregateDeviceNameKey: "LiveCaptions",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]]
            ]
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device), tr("建立音訊裝置", "Create audio device"))
            var format = try property(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription())
            guard format.mFormatID == kAudioFormatLinearPCM, format.mBytesPerFrame > 0,
                  format.mSampleRate > 0 else { throw CaptureError(tr("不支援此音訊格式", "Unsupported audio format")) }
            let receive = try prepare(&format)
            try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, _, _, _ in
                receive(input)
            }, tr("註冊音訊回呼", "Register audio callback"))
            try check(AudioDeviceStart(device, proc), tr("開始錄音", "Start capture"))
        } catch {
            try? stop()
            throw error
        }
    }

    func start(_ source: AudioSource, url: URL) throws {
        try startTap(source) { format in
            var disk = format
            disk.mFormatFlags &= ~kAudioFormatFlagIsNonInterleaved
            if format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 {
                disk.mBytesPerFrame *= disk.mChannelsPerFrame
                disk.mBytesPerPacket *= disk.mChannelsPerFrame
            }
            var output: ExtAudioFileRef?
            try check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, &disk, nil, 0, &output), tr("建立錄音檔", "Create recording file"))
            guard let output else { throw CaptureError(tr("無法開啟錄音檔", "Cannot open recording file")) }
            let sink = Writer(file: output, stride: format.mBytesPerFrame)
            self.writer = sink
            try check(ExtAudioFileSetProperty(output, kExtAudioFileProperty_ClientDataFormat,
                                              UInt32(MemoryLayout.size(ofValue: format)), &format), tr("設定錄音格式", "Set recording format"))
            try check(ExtAudioFileWriteAsync(output, 0, nil), tr("準備寫檔", "Prepare file writing"))
            return { input in sink.append(input) }
        }
    }

    func stop() throws {
        var results: [(OSStatus, String)] = []
        if let proc {
            results.append((AudioDeviceStop(device, proc), tr("停止錄音", "Stop capture")))
            results.append((AudioDeviceDestroyIOProcID(device, proc), tr("移除回呼", "Remove audio callback")))
            self.proc = nil
        }
        queue.sync {}
        if let writer {
            results.append((writer.status, tr("寫入錄音", "Write recording")))
            results.append((ExtAudioFileDispose(writer.file), tr("儲存錄音", "Save recording")))
            self.writer = nil
        }
        if device != 0 {
            results.append((AudioHardwareDestroyAggregateDevice(device), tr("移除裝置", "Remove audio device")))
            device = 0
        }
        if tap != 0 {
            results.append((AudioHardwareDestroyProcessTap(tap), tr("結束擷取", "Destroy audio tap")))
            tap = 0
        }
        for (status, operation) in results { try check(status, operation) }
    }

    deinit { try? stop() }
}

// Accessed only on the serial IO queue. Limit UI notifications to four per second.
private final class PeakMeter: @unchecked Sendable {
    private let report: @Sendable (Float) -> Void
    private var elapsed = 0.0
    private var peak: Float = 0

    init(report: @escaping @Sendable (Float) -> Void) { self.report = report }

    func sample(_ buffer: AVAudioPCMBuffer) {
        if let channels = buffer.floatChannelData {
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in stride(from: 0, to: Int(buffer.frameLength), by: 8) {
                    peak = max(peak, abs(channels[channel][frame * buffer.stride]))
                }
            }
        }
        elapsed += Double(buffer.frameLength) / buffer.format.sampleRate
        if elapsed >= 0.25 {
            report(peak)
            peak = 0
            elapsed = 0
        }
    }
}

/// Each attempt owns a tap and serializes teardown behind any pending HAL call.
final class CaptionTap: @unchecked Sendable {
    private let worker = DispatchQueue(label: "local.LiveCaptions.setup")
    private let capture = Capture()

    func open(_ source: AudioSource, level: @escaping @Sendable (Float) -> Void) async throws -> AsyncStream<AVAudioPCMBuffer> {
        try await withCheckedThrowingContinuation { continuation in
            worker.async { [self] in
                continuation.resume(with: Result { try capture.stream(source, level: level) })
            }
        }
    }

    func close() {
        worker.async { [self] in try? capture.stop() }
    }
}
