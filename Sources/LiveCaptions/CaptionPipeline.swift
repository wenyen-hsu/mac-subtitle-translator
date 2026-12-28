import AVFoundation
import Speech
import Translation
import CaptureCore

struct CaptionPipeline {
    let source: String
    let target: String?
    var secondary: String? = nil
    var showOriginal = true
    var onTiming: @MainActor @Sendable (CaptionTiming) -> Void = { _ in }
    typealias Render = @MainActor @Sendable (String, String) -> Void

    private func translator(_ source: String) async throws -> TranslationSession? {
        guard let target, source != target, CaptionLanguage(rawValue: source)?.translationID != target else { return nil }
        let from = Locale.Language(identifier: source)
        let to = Locale.Language(identifier: target)
        switch await LanguageAvailability().status(from: from, to: to) {
        case .installed: return TranslationSession(installedSource: from, target: to)
        case .supported: throw CaptureError(tr("缺少翻譯語言包；已開啟下載設定，完成後請重新開始", "Missing translation pack; the download settings page has been opened — restart captions after it finishes"), settings: .translationLanguages)
        default: throw CaptureError(tr("Apple 翻譯不支援此語言組合，請改選只顯示原文", "Apple Translation does not support this language pair; choose original-only display"))
        }
    }

    private func recognizer(_ language: String, render: Render) async throws -> SpeechTranscriber {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw CaptureError(tr("此語音辨識語言不受支援", "This speech recognition language is not supported"))
        }
        let speech = secondary == nil ? SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            : SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults],
                                attributeOptions: [.transcriptionConfidence, .audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [speech]) {
            await render(tr("正在下載 Apple 語音資源…", "Downloading Apple speech assets…"), "")
            try await request.downloadAndInstall()
        }
        return speech
    }

    func run(_ audio: AsyncStream<AVAudioPCMBuffer>, render: @escaping Render) async throws {
        let languages = [source] + [secondary].compactMap { $0 }
        var modules: [SpeechTranscriber] = []
        var sessions: [String: TranslationSession] = [:]
        for language in languages {
            modules.append(try await recognizer(language, render: render))
            sessions[language] = try await translator(language)
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw CaptureError(tr("無可用的辨識音訊格式", "No usable recognition audio format"))
        }
        let analyzers = modules.map { SpeechAnalyzer(modules: [$0]) }
        let streams = modules.map { _ in AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(150)) }
        let (updates, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let presenter = await CaptionPresenter(render: render, showOriginal: showOriginal, onTiming: onTiming)
        let selection = await DualRecognition(presenter: presenter, translating: target != nil, signal: signal)
        defer {
            for stream in streams { stream.continuation.finish() }
            signal.finish()
            for analyzer in analyzers { Task { await analyzer.cancelAndFinishNow() } }
        }
        for (analyzer, input) in zip(analyzers, streams) {
            try Task.checkCancellation()
            try await analyzer.start(inputSequence: input.stream)
        }
        await render(tr("正在聆聽…", "Listening…"), "")
        try await withThrowingTaskGroup(of: Void.self) { group in
            let (pauses, boundaries) = AsyncStream<CMTime>.makeStream(bufferingPolicy: .bufferingNewest(1))
            if secondary != nil {
                group.addTask {
                    for await time in pauses {
                        for analyzer in analyzers { try await analyzer.finalize(through: time) }
                    }
                }
            }
            group.addTask {
                defer {
                    boundaries.finish()
                    for stream in streams { stream.continuation.finish() }
                    if Task.isCancelled {
                        for analyzer in analyzers { Task { await analyzer.cancelAndFinishNow() } }
                    }
                }
                var converter = PCMConverter(format: format)
                var frames: Int64 = 0
                var pause = SpeechPause()
                for await buffer in audio {
                    let converted = try converter.convert(buffer)
                    guard converted.frameLength > 0 else { continue }
                    if frames == 0 {
                        await presenter.startClock(duration: Double(converted.frameLength) / format.sampleRate)
                    }
                    let time = CMTime(value: frames, timescale: CMTimeScale(format.sampleRate))
                    frames += Int64(converted.frameLength)
                    for stream in streams {
                        stream.continuation.yield(AnalyzerInput(buffer: converted, bufferStartTime: time))
                    }
                    if secondary != nil && pause.boundary(converted) {
                        boundaries.yield(time)
                    }
                }
                boundaries.finish()
                for stream in streams { stream.continuation.finish() }
                if !Task.isCancelled {
                    for analyzer in analyzers { try await analyzer.finalizeAndFinishThroughEndOfInput() }
                }
            }
            group.addTask { [modules] in
                defer { signal.finish() }
                try await withThrowingTaskGroup(of: Void.self) { readers in
                    for (language, speech) in zip(languages, modules) {
                        readers.addTask {
                            for try await result in speech.results {
                                try Task.checkCancellation()
                                if secondary != nil {
                                    await selection.receive(result, language: language)
                                } else {
                                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !text.isEmpty else { continue }
                                    await presenter.receive(text, final: result.isFinal, end: result.range.end.seconds,
                                                            translating: target != nil, source: language)
                                    if target != nil { signal.yield(()) }
                                }
                            }
                        }
                    }
                    try await readers.waitForAll()
                }
                if !Task.isCancelled { await selection.flush() }
            }
            if target != nil {
                group.addTask { [sessions] in
                    for translation in sessions.values { try await translation.prepareTranslation() }
                    var draft: (id: Int, source: String, text: String, translation: String)?
                    for await _ in updates {
                        // Collapse a burst of partial revisions before taking the latest one.
                        if await !presenter.queue.hasFinals { try await Task.sleep(for: .milliseconds(25)) }
                        while let phrase = await presenter.queue.next() {
                            try Task.checkCancellation()
                            let result: String
                            if let draft, draft.id == phrase.id, draft.source == phrase.source, draft.text == phrase.text {
                                result = draft.translation
                            } else {
                                result = try await sessions[phrase.source]?.translate(phrase.text).targetText ?? phrase.text
                            }
                            draft = phrase.final ? nil : (phrase.id, phrase.source, phrase.text, result)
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

// Ask both analyzers to close the same utterance during a pause. Otherwise a
// recognizer hearing a foreign language can keep its result open for seconds.
private struct SpeechPause {
    private var heardSpeech = false
    private var quiet = 0.0

    mutating func boundary(_ buffer: AVAudioPCMBuffer) -> Bool {
        let count = Int(buffer.frameLength)
        let audible: Bool
        if let samples = buffer.int16ChannelData?[0] {
            audible = UnsafeBufferPointer(start: samples, count: count).contains { $0.magnitude > 320 }
        } else if let samples = buffer.floatChannelData?[0] {
            audible = UnsafeBufferPointer(start: samples, count: count).contains { abs($0) > 0.01 }
        } else { return false }
        if audible {
            heardSpeech = true
            quiet = 0
        } else if heardSpeech {
            quiet += Double(count) / buffer.format.sampleRate
            if quiet >= 0.42 {
                heardSpeech = false
                return true
            }
        }
        return false
    }
}

@MainActor
private final class DualRecognition {
    private let presenter: CaptionPresenter
    private let translating: Bool
    private let signal: AsyncStream<Void>.Continuation
    private var selection = SpokenSelection()
    private var draftSource: String?
    private var timer: Task<Void, Never>?

    init(presenter: CaptionPresenter, translating: Bool, signal: AsyncStream<Void>.Continuation) {
        self.presenter = presenter
        self.translating = translating
        self.signal = signal
    }

    func receive(_ result: SpeechTranscriber.Result, language: String) {
        let runs = result.text.runs.filter { ($0.audioTimeRange?.end.seconds ?? result.range.end.seconds) > selection.through }
        guard let first = runs.first, let last = runs.last else { return }
        let text = String(result.text[first.range.lowerBound..<last.range.upperBound].characters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        // Japanese recognition can transliterate an entire English sentence
        // into Latin characters with high confidence.
        if language.hasPrefix("ja"), !text.unicodeScalars.contains(where: {
            (0x3040...0x30ff).contains($0.value) || (0x3400...0x9fff).contains($0.value)
        }) { return }
        let end = last.audioTimeRange?.end.seconds ?? result.range.end.seconds
        if !result.isFinal {
            // Volatile results lack confidence. Stick to the first draft until
            // final confidence arrives so competing revisions don't flicker.
            guard selection.pending.isEmpty, draftSource == nil || draftSource == language else { return }
            draftSource = language
            display(text, source: language, final: false, end: end)
            return
        }
        let scores = runs.compactMap { $0.transcriptionConfidence }
        let confidence = scores.reduce(0, +) / Double(max(1, scores.count))
        selection.offer(SpokenSegment(source: language, text: text,
                                      start: first.audioTimeRange?.start.seconds ?? result.range.start.seconds,
                                      end: end, confidence: confidence))
        if timer == nil {
            timer = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                if !Task.isCancelled { self?.flush() }
            }
        }
    }

    func flush() {
        timer?.cancel()
        timer = nil
        draftSource = nil
        while let winner = selection.take() {
            display(winner.text, source: winner.source, final: true, end: winner.end)
        }
    }

    private func display(_ text: String, source: String, final: Bool, end: Double) {
        presenter.receive(text, final: final, end: end, translating: translating, source: source)
        if translating { signal.yield(()) }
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
    private var previewSource = ""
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

    func receive(_ text: String, final: Bool, end: Double, translating: Bool, source: String) {
        if previewSource != source {
            preview = LiveCaption()
            previewSource = source
        }
        let now = ProcessInfo.processInfo.systemUptime
        let audioEnd = clockOrigin + end
        if text != preview.original {
            preview.recognize(text)
            if showOriginal && previewDelay == nil && !queue.hasFinals { render(text, preview.translation) }
        }
        if translating {
            var request = text
            if !final, source.hasPrefix("en"), text.last?.isLetter == true, let space = text.lastIndex(of: " ") {
                request = String(text[..<space])
            }
            queue.submit(request, final: final, audioEnd: audioEnd, now: now, source: source)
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
        } else if phrase.source == previewSource && queue.currentID == phrase.id && preview.accept(translation, for: phrase.text), previewDelay == nil {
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
