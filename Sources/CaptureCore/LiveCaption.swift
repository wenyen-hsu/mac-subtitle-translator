/// A translation may finish after recognition has extended or corrected the phrase.
@MainActor
public final class LiveCaption {
    public private(set) var original = ""
    public private(set) var translation = ""
    private var translatedPrefix = ""

    public init() {}

    public func recognize(_ text: String) {
        original = text
        if !text.hasPrefix(translatedPrefix) {
            translatedPrefix = ""
            translation = ""
        }
    }

    public func accept(_ result: String, for prefix: String) -> Bool {
        guard original.hasPrefix(prefix) else { return false }
        translatedPrefix = prefix
        translation = result
        return true
    }
}

/// The wakeup stream can coalesce events, but each finalized utterance has its own slot.
@MainActor
public final class TranslationQueue {
    public struct Phrase: Sendable {
        public let id: Int
        public let text: String
        public let final: Bool
        public let audioEnd: Double
        public let recognizedAt: Double
    }

    private var finals: [Phrase] = []
    private var draft: Phrase?
    private var sentence = 0
    private var lastDraft = ""
    public var hasFinals: Bool { !finals.isEmpty }
    public var currentID: Int { sentence }

    public init() {}

    public func submit(_ text: String, final: Bool, audioEnd: Double, now: Double) {
        let phrase = Phrase(id: sentence, text: text, final: final, audioEnd: audioEnd, recognizedAt: now)
        if final {
            finals.append(phrase)
            sentence += 1
            draft = nil
            lastDraft = ""
        } else if text != lastDraft {
            lastDraft = text
            draft = phrase
        }
    }

    public func next() -> Phrase? {
        if !finals.isEmpty { return finals.removeFirst() }
        defer { draft = nil }
        return draft
    }
}

public struct CaptionTiming: Sendable {
    public private(set) var recognition: Double?
    public private(set) var translation: Double?
    private var recent: [Double] = []
    public init() {}

    public mutating func record(audioEnd: Double, recognizedAt: Double, translatedAt: Double?) {
        guard audioEnd.isFinite, recognizedAt >= audioEnd else { return }
        recognition = recognizedAt - audioEnd
        translation = translatedAt.map { max(0, $0 - audioEnd) }
        let delay = translation ?? (recognizedAt - audioEnd)
        recent.append(delay)
        if recent.count > 100 { recent.removeFirst() }
    }

    public var p95: Double? {
        guard !recent.isEmpty else { return nil }
        return recent.sorted()[(recent.count * 95 - 1) / 100]
    }
}
