import AVFoundation
import Speech
import Translation
import CaptureCore

struct CaptionPipeline {
    let source: String
    let target: String?
    var showOriginal = true
    typealias Render = @MainActor @Sendable (String, String) -> Void

    private func translator() async throws -> TranslationSession? {
        guard let target, source != target else { return nil }
        let from = Locale.Language(identifier: source)
        let to = Locale.Language(identifier: target)
        switch await LanguageAvailability().status(from: from, to: to) {
        case .installed: return TranslationSession(installedSource: from, target: to)
        case .supported: throw CaptureError(tr("缺少翻譯語言包；已開啟下載設定，完成後請重新開始", "Missing translation pack; the download settings page has been opened — restart captions after it finishes"), settings: .translationLanguages)
        default: throw CaptureError(tr("Apple 翻譯不支援此語言組合，請改選只顯示原文", "Apple Translation does not support this language pair; choose original-only display"))
        }
    }

    func run(_ audio: AsyncStream<AVAudioPCMBuffer>, render: @escaping Render) async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: source)) else {
            throw CaptureError(tr("此語音辨識語言不受支援", "This speech recognition language is not supported"))
        }
        let speech = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [speech]) {
            await render(tr("正在下載 Apple 語音資源…", "Downloading Apple speech assets…"), "")
            try await request.downloadAndInstall()
        }
        let translation = try await translator()
        let analyzer = SpeechAnalyzer(modules: [speech])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [speech]) else {
            throw CaptureError(tr("無可用的辨識音訊格式", "No usable recognition audio format"))
        }
        try Task.checkCancellation()
        let (inputs, feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(150))
        let (phrases, pending) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        try await analyzer.start(inputSequence: inputs)
        await render(tr("正在聆聽…", "Listening…"), "")
        defer {
            feed.finish()
            pending.finish()
            Task { await analyzer.cancelAndFinishNow() }
        }
        let caption = await LiveCaption()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                defer { feed.finish() }
                var converter = PCMConverter(format: format)
                for await buffer in audio {
                    let converted = try converter.convert(buffer)
                    if converted.frameLength > 0 { feed.yield(AnalyzerInput(buffer: converted)) }
                }
            }
            group.addTask {
                var submission: Task<Void, Never>?
                defer {
                    submission?.cancel()
                    pending.finish()
                }
                var previous = ""
                var lastRequest = ""
                for try await result in speech.results {
                    var text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    if text != previous {
                        previous = text
                        let transcript = text
                        await MainActor.run {
                            caption.recognize(transcript)
                            if showOriginal { render(transcript, caption.translation) }
                        }
                    }
                    guard translation != nil else { continue }
                    // The last English token may still be part of a longer word.
                    if !result.isFinal, source.hasPrefix("en"),
                       text.last?.isLetter == true, let separator = text.lastIndex(of: " ") {
                        text = String(text[..<separator])
                    }
                    guard !text.isEmpty, text != lastRequest else { continue }
                    lastRequest = text
                    // Speech can emit several revisions of the same audio in one burst.
                    submission?.cancel()
                    if result.isFinal {
                        pending.yield(text)
                    } else {
                        submission = Task { [text] in
                            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
                            pending.yield(text)
                        }
                    }
                }
            }
            if let translation {
                group.addTask {
                    // Prepare the installed pair while speech recognition gathers audio.
                    try await translation.prepareTranslation()
                    for await text in phrases {
                        try Task.checkCancellation()
                        let translated = try await translation.translate(text)
                        try Task.checkCancellation()
                        await MainActor.run {
                            if caption.accept(translated.targetText, for: text) {
                                render(caption.original, caption.translation)
                            }
                        }
                    }
                }
            }
            defer { group.cancelAll() }
            do {
                try await group.next()
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
            await analyzer.cancelAndFinishNow()
        }
    }
}

struct PCMConverter {
    let format: AVAudioFormat
    var converter: AVAudioConverter?

    mutating func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if converter == nil {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter else { throw CaptureError(tr("無法轉換音訊", "Cannot convert audio")) }
        let frames = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(frames) + 32) else {
            throw CaptureError(tr("無法建立音訊緩衝區", "Cannot create audio buffer"))
        }
        var error: NSError?
        var sent = false
        let result = converter.convert(to: converted, error: &error) { _, status in
            if sent { status.pointee = .noDataNow; return nil }
            sent = true
            status.pointee = .haveData
            return buffer
        }
        if let error { throw error }
        if result == .error { throw CaptureError(tr("音訊轉換失敗", "Audio conversion failed")) }
        return converted
    }
}
