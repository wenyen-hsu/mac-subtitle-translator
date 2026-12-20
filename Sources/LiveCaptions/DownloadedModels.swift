import AVFoundation
import CaptureCore

struct DownloadedModels {
    static let root = URL.applicationSupportDirectory.appending(path: "LiveCaptions")
    static let python = root.appending(path: "mlx-v1/bin/python")
    static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: python.path) &&
        ["ready", "speech/model.safetensors", "translation/model.safetensors"].allSatisfy {
            FileManager.default.fileExists(atPath: root.appending(path: "models-v1/\($0)").path)
        }
    }

    static func install() async throws {
        guard let setup = Bundle.main.url(forResource: "setup", withExtension: "sh") else {
            throw CaptureError(tr("找不到安裝程式，請重新建置 App", "Installer not found; rebuild the app"))
        }
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [setup.path]
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        guard status == 0, installed else {
            throw CaptureError(tr("安裝失敗，請檢查網路、uv 和可用空間後重試", "Install failed; check the network, uv, and free disk space, then try again"))
        }
    }

    static func run(_ audio: AsyncStream<AVAudioPCMBuffer>, options: CaptionOptions,
                    render: @escaping CaptionPipeline.Render) async throws {
        guard installed, let script = Bundle.main.url(forResource: "worker", withExtension: "py") else {
            throw CaptureError(tr("請在控制視窗下載模型", "Download the models in the control window first"))
        }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        guard options.source.offlineSpeechCode != nil else {
            throw CaptureError(tr("Cohere 模型不支援此原文語言", "The Cohere model does not support this source language"))
        }
        let source = options.source.rawValue
        let translatedOnly = options.mode == .translated && options.translationTarget != nil
        process.executableURL = python
        process.arguments = ["-I", script.path, source, options.translationTarget ?? "", translatedOnly ? "translated" : "both"]
        process.standardInput = input
        process.standardOutput = output
        process.environment = ProcessInfo.processInfo.environment.merging(["HF_HUB_OFFLINE": "1"]) { _, new in new }
        try process.run()
        let writer = input.fileHandleForWriting
        // A model process can exit while the tap is still delivering audio.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer {
            if process.isRunning { process.terminate() }
        }
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    defer { try? writer.close() }
                    guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1) else {
                        throw CaptureError(tr("無法建立 16 kHz 音訊格式", "Cannot create 16 kHz audio format"))
                    }
                    var converter = PCMConverter(format: format)
                    for await buffer in audio {
                        try Task.checkCancellation()
                        let pcm = try converter.convert(buffer)
                        guard let samples = pcm.floatChannelData?[0], pcm.frameLength > 0 else { continue }
                        try writer.write(contentsOf: Data(bytes: samples, count: Int(pcm.frameLength) * MemoryLayout<Float>.size))
                    }
                }
                group.addTask {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        try Task.checkCancellation()
                        guard let lines = try? JSONDecoder().decode([String].self, from: Data(line.utf8)),
                              lines.count == 2 else { continue }
                        await render(lines[0], lines[1])
                    }
                    process.waitUntilExit()
                    if process.terminationStatus != 0 { throw CaptureError(tr("模型執行失敗，請重新下載或切回 Apple", "Model execution failed; reinstall the models or switch back to Apple")) }
                }
                defer { group.cancelAll() }
                do {
                    while let _ = try await group.next() { }
                } catch {
                    if process.isRunning { process.terminate() }
                    throw error
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
