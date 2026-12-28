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
        public let source: String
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
    private var lastSource = ""
    public var hasFinals: Bool { !finals.isEmpty }
    public var currentID: Int { sentence }

    public init() {}

    public func submit(_ text: String, final: Bool, audioEnd: Double, now: Double, source: String = "") {
        let phrase = Phrase(source: source, id: sentence, text: text, final: final, audioEnd: audioEnd, recognizedAt: now)
        if final {
            finals.append(phrase)
            sentence += 1
            draft = nil
            lastDraft = ""
        } else if text != lastDraft || source != lastSource {
            lastSource = source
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

/// Competing recognizers may finalize the same audio at different times.
public struct SpokenSegment: Sendable {
    public let source: String
    public let text: String
    public let start: Double
    public let end: Double
    public let confidence: Double

    public init(source: String, text: String, start: Double, end: Double, confidence: Double) {
        self.source = source
        self.text = text
        self.start = start
        self.end = end
        self.confidence = confidence
    }

    public func overlaps(_ other: Self) -> Bool {
        let common = min(end, other.end) - max(start, other.start)
        return common > 0 && common >= 0.5 * min(end - start, other.end - other.start)
    }
}

public struct SpokenSelection {
    public private(set) var pending: [SpokenSegment] = []
    public private(set) var through: Double = 0
    public init() {}

    public mutating func offer(_ segment: SpokenSegment) {
        guard segment.end > through else { return }
        if let index = pending.firstIndex(where: { $0.overlaps(segment) }) {
            guard segment.confidence > pending[index].confidence else { return }
            pending.remove(at: index)
        }
        pending.append(segment)
        pending.sort { $0.start < $1.start }
    }

    public mutating func take() -> SpokenSegment? {
        guard !pending.isEmpty else { return nil }
        let winner = pending.removeFirst()
        through = winner.end
        pending.removeAll { $0.end <= through || $0.overlaps(winner) }
        return winner
    }
}
