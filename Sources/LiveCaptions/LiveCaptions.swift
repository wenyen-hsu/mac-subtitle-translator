import AppKit
import SwiftUI
import AVFoundation
import CaptureCore

@MainActor
final class Recorder: ObservableObject {
    @Published var browser = Browser.chrome
    @Published var message = "請先播放有聲影片"
    @Published var recording = false
    @Published var saved: URL?
    private let capture = Capture()
    private var current: URL?
    private var player: AVAudioPlayer?

    func inspectPlayback() {
        do {
            let names = try playingProcesses().values.sorted()
            message = names.isEmpty ? "目前沒有發聲程序" : names.joined(separator: "、")
        } catch {
            message = error.localizedDescription
        }
    }

    func start() {
        player?.stop()
        do {
            let folder = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("LiveCaptions/Recordings", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(UUID().uuidString).caf")
            try capture.start(browser, url: url)
            current = url
            saved = nil
            recording = true
            message = "正在錄製 \(browser.rawValue)"
        } catch {
            message = error.localizedDescription
        }
    }

    private func hasSignal(_ file: AVAudioFile) throws -> Bool {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192),
              let data = buffer.floatChannelData else { throw CaptureError("無法分析錄音") }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            for channel in 0..<Int(file.processingFormat.channelCount) {
                let samples = UnsafeBufferPointer(start: data[channel], count: Int(buffer.frameLength))
                if containsSignal(samples) { return true }
            }
        }
        return false
    }

    func stop() {
        guard let url = current else { return }
        current = nil
        recording = false
        do {
            try capture.stop()
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0 else { throw CaptureError("未收到音訊，請確認播放狀態與系統音訊錄製權限") }
            saved = url
            guard try hasSignal(file) else {
                message = "錄音接近靜音，請確認音量、錄音權限或影片是否受 DRM 保護"
                return
            }
            let rate = file.processingFormat.sampleRate
            message = String(format: "%.2f 秒 · %.0f Hz · %lld frames", Double(file.length) / rate, rate, file.length)
        } catch {
            message = error.localizedDescription
        }
    }

    func replay() {
        guard let saved else { return }
        do {
            player = try AVAudioPlayer(contentsOf: saved)
            if player?.play() != true { throw CaptureError("無法回放") }
        } catch {
            message = error.localizedDescription
        }
    }
}

@main
struct LiveCaptions: App {
    @StateObject private var recorder = Recorder()

    var body: some Scene {
        MenuBarExtra("LiveCaptions", systemImage: recorder.recording ? "record.circle.fill" : "waveform") {
            Text(recorder.message)
            Picker("瀏覽器", selection: $recorder.browser) {
                ForEach(Browser.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(recorder.recording)
            if recorder.browser == .safari {
                Text("可能同時錄到其他 WebKit App，請先暫停其播放")
            }
            if recorder.recording {
                Button("停止並存檔") { recorder.stop() }
            } else {
                Button("查看發聲程序") { recorder.inspectPlayback() }
                Button("開始錄音") { recorder.start() }
                if let url = recorder.saved {
                    Button("回放錄音") { recorder.replay() }
                    Button("在 Finder 顯示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            Divider()
            Button("結束") {
                recorder.stop()
                NSApp.terminate(nil)
            }
        }
    }
}
