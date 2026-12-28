import Testing
import Foundation

@Test func enginePersistsAndFallsBackToApple() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(CaptionEngine.selected(in: defaults) == .apple)
    CaptionEngine.downloaded.save(in: defaults)
    #expect(CaptionEngine.selected(in: defaults) == .downloaded)
    CaptionEngine.apple.save(in: defaults)
    #expect(CaptionEngine.selected(in: defaults) == .apple)
}
import CaptureCore

@Test @MainActor func translationDoesNotRewindTranscript() {
    let caption = LiveCaption()
    caption.recognize("This is")
    #expect(caption.original == "This is")
    #expect(caption.translation.isEmpty)
    caption.recognize("This is a test")
    #expect(caption.accept("這是", for: "This is"))
    #expect(caption.original == "This is a test")
    caption.recognize("This is a test.")
    #expect(caption.translation == "這是")
}

@Test @MainActor func correctionRejectsStaleTranslation() {
    let caption = LiveCaption()
    caption.recognize("We can go")
    #expect(caption.accept("我們可以去", for: "We can go"))
    caption.recognize("We cannot go")
    #expect(caption.translation.isEmpty)
    #expect(!caption.accept("我們可以去", for: "We can go"))
    #expect(caption.translation.isEmpty)
}

@Test func defaultsToBilingualEnglishToTaiwan() {
    let options = CaptionOptions()
    #expect(options.source.rawValue == "en-US")
    #expect(options.translationTarget == "zh-Hant")
    #expect(options.lines("hello", "你好") == ["hello", "你好"])
}

@Test func sameLanguageUsesTranscript() {
    var options = CaptionOptions()
    options.target = .english
    options.mode = .translated
    #expect(options.translationTarget == nil)
    #expect(options.lines("hello", "") == ["hello", ""])
}

@Test func originalNeedsNoTranslator() {
    var options = CaptionOptions()
    options.mode = .original
    #expect(options.translationTarget == nil)
    #expect(options.lines("hello", "你好") == ["hello", ""])
}

@Test func translatedOnlyKeepsStatusVisible() {
    var options = CaptionOptions()
    options.target = .japanese
    options.mode = .translated
    #expect(options.translationTarget == "ja")
    #expect(options.lines("hello", "こんにちは") == ["", "こんにちは"])
    #expect(options.lines("正在聆聽…", "") == ["正在聆聽…", ""])
}

@Test func expandedTranslationLanguages() {
    #expect(CaptionLanguage.allCases.count == 20)
    #expect(CaptionLanguage.chineseSimplified.translationID == "zh-Hans")
    #expect(CaptionLanguage.portuguese.translationID == "pt-BR")
    #expect(CaptionLanguage.ukrainian.translationID == "uk")
}

@Test func sourceLanguagesFollowEngineSupport() {
    let apple = CaptionLanguage.sources(for: .apple)
    #expect(apple.contains(.hindi))
    #expect(apple.contains(.chineseSimplified))
    #expect(!apple.contains(.arabic))
    #expect(!apple.contains(.dutch))

    let downloaded = CaptionLanguage.sources(for: .downloaded)
    #expect(downloaded.contains(.arabic))
    #expect(downloaded.contains(.dutch))
    #expect(downloaded.contains(.vietnamese))
    #expect(!downloaded.contains(.hindi))
    #expect(!downloaded.contains(.russian))
}

@Test func unsupportedSourceFallsBackWhenEngineChanges() {
    var options = CaptionOptions()
    options.source = .hindi
    #expect(options.source.supportsSource(in: .apple))
    options.normalizeSource(for: .downloaded)
    #expect(options.source == .english)
}

@Test func uiLanguageIsStableWithinSession() {
    let defaults = UserDefaults.standard
    let previous = defaults.string(forKey: UILanguage.key)
    defer { defaults.set(previous, forKey: UILanguage.key) }

    UILanguage.current = .en
    #expect(tr("雙語", "Bilingual") == "Bilingual")
    // An external-looking change underneath must not flip rendering mid-session:
    // the getter serves the in-memory value, not a fresh defaults read.
    UILanguage.current = .zh
    #expect(tr("雙語", "Bilingual") == "雙語")
    #expect(defaults.string(forKey: UILanguage.key) == "繁體中文")
}

@Test @MainActor func finalizedPhrasesSurviveNewDrafts() {
    let queue = TranslationQueue()
    for value in ["Wait", "Wait", "Next"] {
        queue.submit(value, final: false, audioEnd: 1, now: 2)
        queue.submit(value, final: true, audioEnd: 1, now: 2)
    }
    queue.submit("a", final: false, audioEnd: 2, now: 3)
    queue.submit("a revision", final: false, audioEnd: 3, now: 4)
    #expect(queue.next()?.text == "Wait")
    #expect(queue.next()?.id == 1)
    #expect(queue.next()?.text == "Next")
    #expect(queue.next()?.text == "a revision")
    #expect(queue.next() == nil)
}

@Test func timingUsesAudioEndAndRollingPercentile() {
    var timing = CaptionTiming()
    timing.record(audioEnd: .nan, recognizedAt: 10, translatedAt: nil)
    #expect(timing.p95 == nil)
    for delay in 1...101 {
        timing.record(audioEnd: 10, recognizedAt: 10.5, translatedAt: 10 + Double(delay))
    }
    #expect(timing.recognition == 0.5)
    #expect(timing.translation == 101)
    #expect(timing.p95 == 96)
    timing.record(audioEnd: 20, recognizedAt: 21, translatedAt: nil)
    #expect(timing.translation == nil)
}

@Test func dualSpeechKeepsTranslationWhenOneSourceMatchesTarget() {
    var options = CaptionOptions()
    options.target = .english
    options.secondary = .english
    #expect(options.spokenLanguages == [.english])
    #expect(options.translationTarget == nil)
    options.secondary = .japanese
    #expect(options.translationTarget == "en")
    options.mode = .original
    #expect(options.translationTarget == nil)
}

@Test func dualSpeechSelectsOneFinalPerInterval() {
    var selection = SpokenSelection()
    let weak = SpokenSegment(source: "en-US", text: "Asuba", start: 0, end: 2, confidence: 0.4)
    let strong = SpokenSegment(source: "ja-JP", text: "明日は", start: 0.1, end: 2.1, confidence: 0.9)
    selection.offer(weak)
    selection.offer(strong)
    selection.offer(SpokenSegment(source: "en-US", text: "Next", start: 2.2, end: 4, confidence: 0.8))
    #expect(selection.take()?.text == strong.text)
    selection.offer(weak)
    #expect(selection.take()?.text == "Next")
    #expect(selection.take() == nil)
}

@Test @MainActor func draftLanguageCanChangeWithIdenticalText() {
    let queue = TranslationQueue()
    queue.submit("chat", final: false, audioEnd: 1, now: 2, source: "en-US")
    queue.submit("chat", final: false, audioEnd: 1, now: 2, source: "fr-FR")
    #expect(queue.next()?.source == "fr-FR")
}
