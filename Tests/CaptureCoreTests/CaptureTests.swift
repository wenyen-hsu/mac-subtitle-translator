import Testing
import CaptureCore

@Test func chromePlayback() {
    #expect(Browser.chrome.accepts("com.google.Chrome", playing: true))
    #expect(Browser.chrome.accepts("com.google.Chrome.helper", playing: true))
    #expect(Browser.chrome.accepts("com.google.Chrome.helper.renderer", playing: true))
}

@Test func safariPlayback() {
    #expect(Browser.safari.accepts("com.apple.Safari", playing: true))
    #expect(Browser.safari.accepts("com.apple.Safari.WebContent", playing: true))
}

@Test func ignoreInactive() {
    #expect(!Browser.chrome.accepts("com.google.Chrome", playing: false))
    #expect(!Browser.safari.accepts("com.apple.Safari", playing: false))
}

@Test func isolateBrowser() {
    #expect(!Browser.safari.accepts("com.google.Chrome.helper", playing: true))
    #expect(!Browser.chrome.accepts("com.apple.Safari", playing: true))
    #expect(!Browser.chrome.accepts("com.google.ChromeFake", playing: true))
    #expect(!Browser.safari.accepts("com.apple.WebKit.WebContent", playing: true))
}

@Test func interleavedStereo() {
    #expect(frameCount(bytes: 4096, bytesPerFrame: 8) == 512)
}

@Test func planarStereo() {
    #expect(frameCount(bytes: 2048, bytesPerFrame: 4) == 512)
}

@Test func invalidBuffers() {
    #expect(frameCount(bytes: 0, bytesPerFrame: 4) == nil)
    #expect(frameCount(bytes: 1024, bytesPerFrame: 0) == nil)
    #expect(frameCount(bytes: 1023, bytesPerFrame: 8) == nil)
}

@Test func webKitAudio() {
    #expect(Browser.safari.accepts("com.apple.WebKit.GPU", playing: true))
    #expect(!Browser.chrome.accepts("com.apple.WebKit.GPU", playing: true))
    #expect(!Browser.safari.accepts("com.apple.WebKit.GPU", playing: false))
}

@Test func silentRecording() {
    #expect(!containsSignal([0, -0.00001, Float.nan, Float.infinity]))
    #expect(!containsSignal([Float]()))
}

@Test func audibleRecording() {
    #expect(containsSignal([0, -0.25, 0]))
    #expect(containsSignal([0.25]))
}

@Test func systemSettingsDeepLinks() {
    #expect(SystemSettingsPane.translationLanguages.url.absoluteString ==
        "x-apple.systempreferences:com.apple.Localization-Settings.extension?translation")
    #expect(SystemSettingsPane.systemAudioCapture.url.absoluteString ==
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AudioCapture")
    #expect(SystemSettingsPane.speechRecognition.url.absoluteString ==
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_SpeechRecognition")
}

@Test func systemAudioIsAnExplicitChoice() {
    #expect(AudioSource.allCases == [.browser(.chrome), .browser(.safari), .system])
    #expect(AudioSource.system.notice != nil)
    #expect(AudioSource.browser(.safari).notice != nil)
    #expect(AudioSource.browser(.chrome).notice == nil)
}
