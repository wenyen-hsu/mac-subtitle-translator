import AVFoundation
import Speech
import Translation
import CaptureCore

struct CaptionPipeline {
    let source: String
    let target: String?
    var showOriginal = true
    var onTiming: @MainActor @Sendable (CaptionTiming) -> Void = { _ in }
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
        let (updates, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let presenter = await CaptionPresenter(render: render, showOriginal: showOriginal, onTiming: onTiming)
        try await analyzer.start(inputSequence: inputs)
        await render(tr("正在聆聽…", "Listening…"), "")
        defer {
            feed.finish()
            signal.finish()
        }
        defer { Task { await analyzer.cancelAndFinishNow() } }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                defer {
                    feed.finish()
                    if Task.isCancelled { Task { await analyzer.cancelAndFinishNow() } }
                }
                var converter = PCMConverter(format: format)
                var first = true
                for await buffer in audio {
                    let converted = try converter.convert(buffer)
                    guard converted.frameLength > 0 else { continue }
                    if first {
                        await presenter.startClock(duration: Double(converted.frameLength) / format.sampleRate)
                        first = false
                    }
                    feed.yield(AnalyzerInput(buffer: converted))
                }
                feed.finish()
                if !Task.isCancelled {
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                }
            }
            group.addTask {
                defer { signal.finish() }
                for try await result in speech.results {
                    try Task.checkCancellation()
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    await presenter.receive(text, final: result.isFinal, end: result.range.end.seconds,
                                            translating: translation != nil, english: source.hasPrefix("en"))
                    if translation != nil { signal.yield(()) }
                }
            }
            if let translation {
                group.addTask {
                    try await translation.prepareTranslation()
                    var draft: (id: Int, text: String, translation: String)?
                    for await _ in updates {
                        // Collapse a burst of partial revisions before taking the latest one.
                        if await !presenter.queue.hasFinals { try await Task.sleep(for: .milliseconds(25)) }
                        while let phrase = await presenter.queue.next() {
                            try Task.checkCancellation()
                            let result: String
                            if let draft, draft.id == phrase.id, draft.text == phrase.text {
                                result = draft.translation
                            } else {
                                result = try await translation.translate(phrase.text).targetText
                            }
                            draft = phrase.final ? nil : (phrase.id, phrase.text, result)
                            try Task.checkCancellation()
                            await presenter.present(result, for: phrase)
                        }
                    }
                }
            }
            while let _ = try await group.next() {}
        }
    }
}

@MainActor
private final class CaptionPresenter {
    let queue = TranslationQueue()
    private let render: CaptionPipeline.Render
    private let showOriginal: Bool
    private let onTiming: @MainActor @Sendable (CaptionTiming) -> Void
    private var timing = CaptionTiming()
    private var clockOrigin = 0.0
    private var preview = LiveCaption()
    private var previewDelay: Task<Void, Never>?

    init(render: @escaping CaptionPipeline.Render, showOriginal: Bool,
         onTiming: @escaping @MainActor @Sendable (CaptionTiming) -> Void) {
        self.render = render
        self.showOriginal = showOriginal
        self.onTiming = onTiming
    }

    func startClock(duration: Double) {
        clockOrigin = ProcessInfo.processInfo.systemUptime - duration
    }

    func receive(_ text: String, final: Bool, end: Double, translating: Bool, english: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let audioEnd = clockOrigin + end
        if text != preview.original {
            preview.recognize(text)
            if showOriginal && previewDelay == nil && !queue.hasFinals { render(text, preview.translation) }
        }
        if translating {
            var request = text
            if !final, english, text.last?.isLetter == true, let space = text.lastIndex(of: " ") {
                request = String(text[..<space])
            }
            queue.submit(request, final: final, audioEnd: audioEnd, now: now)
        } else if final {
            timing.record(audioEnd: audioEnd, recognizedAt: now, translatedAt: nil)
            onTiming(timing)
        }
        if final { preview = LiveCaption() }
    }

    func present(_ translation: String, for phrase: TranslationQueue.Phrase) {
        if phrase.final {
            // Hold back drafts only. The next final can replace this one immediately.
            previewDelay?.cancel()
            previewDelay = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                self?.resumePreview()
            }
            render(phrase.text, translation)
            timing.record(audioEnd: phrase.audioEnd, recognizedAt: phrase.recognizedAt,
                          translatedAt: ProcessInfo.processInfo.systemUptime)
            onTiming(timing)
        } else if queue.currentID == phrase.id && preview.accept(translation, for: phrase.text), previewDelay == nil {
            render(preview.original, translation)
        }
    }

    private func resumePreview() {
        previewDelay = nil
        if (showOriginal || !preview.translation.isEmpty) && !queue.hasFinals && !preview.original.isEmpty {
            render(preview.original, preview.translation)
        }
    }
}

struct PCMConverter {
    let format: AVAudioFormat
    var converter: AVAudioConverter?

    mutating func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if converter?.inputFormat != buffer.format {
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
