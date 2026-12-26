import AppKit
import SwiftUI
import AVFoundation
import Speech
import Translation
import CaptureCore

final class Recorder: NSObject, ObservableObject {
    @Published var audioSource = AudioSource.browser(.chrome)
    @Published var message = tr("請先播放有聲影片", "Play a video with sound first")
    @Published var recording = false
    var saved: URL?
    private let capture = Capture()
    private var current: URL?
    private var player: AVAudioPlayer?

    func inspectPlayback() {
        do {
            let names = try playingProcesses().values.sorted()
            message = names.isEmpty ? tr("目前沒有發聲程序", "No audible processes") : names.joined(separator: "、")
        } catch {
            message = error.localizedDescription
            SystemSettings.openIfNeeded(error)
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
            try capture.start(audioSource, url: url)
            current = url
            saved = nil
            recording = true
            message = tr("正在錄製 \(audioSource.title)", "Recording \(audioSource.title)")
        } catch {
            message = error.localizedDescription
            SystemSettings.openIfNeeded(error)
        }
    }

    private func hasSignal(_ file: AVAudioFile) throws -> Bool {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192),
              let data = buffer.floatChannelData else { throw CaptureError(tr("無法分析錄音", "Cannot analyze the recording")) }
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
            guard file.length > 0 else { throw CaptureError(tr("未收到音訊，請確認播放狀態與系統音訊錄製權限", "No audio received — check playback and the system audio recording permission")) }
            saved = url
            guard try hasSignal(file) else {
                message = tr("錄音接近靜音，請確認音量、錄音權限或影片是否受 DRM 保護", "Recording is nearly silent — check the volume, recording permission, or whether the video is DRM-protected")
                return
            }
            let rate = file.processingFormat.sampleRate
            message = String(format: tr("%.2f 秒 · %.0f Hz · %lld frames", "%.2f s · %.0f Hz · %lld frames"), Double(file.length) / rate, rate, file.length)
        } catch {
            message = error.localizedDescription
            SystemSettings.openIfNeeded(error)
        }
    }

    func replay() {
        guard let saved else { return }
        do {
            player = try AVAudioPlayer(contentsOf: saved)
            if player?.play() != true { throw CaptureError(tr("無法回放", "Cannot play back the recording")) }
        } catch {
            message = error.localizedDescription
            SystemSettings.openIfNeeded(error)
        }
    }
}

// macOS 27 MenuBarAgent drops status items that have no visibility/position
// record yet ("No server elements for status item"), so the icon never renders.
// Seed the same defaults MenuBarAgent looks for before the item is created,
// then create it length-0 first with autosaveName set before sizing.
enum StatusItemPlacement {
    static let autosaveName = "local.LiveCaptions.statusItem"

    static func seedDefaults(_ defaults: UserDefaults = .standard) {
        let visibleKey = "NSStatusItem VisibleCC \(autosaveName)"
        let positionKey = "NSStatusItem Preferred Position \(autosaveName)"
        if defaults.object(forKey: visibleKey) == nil {
            defaults.set(true, forKey: visibleKey)
        }
        if defaults.object(forKey: positionKey) == nil {
            defaults.set(450.0, forKey: positionKey)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    let recorder = Recorder()
    var item: NSStatusItem?
    @Published var options = CaptionOptions()
    @Published var engine = CaptionEngine.selected() {
        didSet {
            engine.save()
            options.normalizeSource(for: engine)
        }
    }
    @Published var uiLanguage = UILanguage.current {
        didSet {
            UILanguage.current = uiLanguage
            rebuildMainMenu()
        }
    }
    @Published var downloading = false
    @Published var installed = DownloadedModels.installed
    private var controls: NSWindow?

    @objc func showControls() {
        if controls == nil {
            let view = Controls(app: self, recorder: recorder)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "LiveCaptions"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            controls = window
        }
        NSApp.activate(ignoringOtherApps: true)
        controls?.makeKeyAndOrderFront(nil)
    }

    func openSystemSettings(_ pane: SystemSettingsPane) {
        recorder.message = SystemSettings.open(pane) ? tr("已開啟\(pane.title)", "Opened \(pane.title)") : tr("無法開啟系統設定", "Cannot open System Settings")
    }

    @objc private func openSettingsPane(_ sender: NSMenuItem) {
        guard let pane = sender.representedObject as? SystemSettingsPane else { return }
        openSystemSettings(pane)
    }

    func installModels() {
        guard !downloading, subtitles == nil, !recorder.recording else { return }
        downloading = true
        recorder.message = tr("正在下載並驗證模型…", "Downloading and verifying models…")
        Task {
            defer {
                installed = DownloadedModels.installed
                downloading = false
            }
            do {
                try await DownloadedModels.install()
                recorder.message = tr("模型已安裝，可以離線使用", "Models installed — ready for offline use")
            } catch { report(error) }
        }
    }

    @objc private func chooseEngine(_ sender: NSMenuItem) {
        guard let selected = CaptionEngine.allCases.first(where: { $0.title == sender.title }) else { return }
        engine = selected
        if engine == .downloaded && !installed { showControls() }
    }
    private var captionTap: CaptionTap?
    private var watchdog: Task<Void, Never>?
    @Published var audioPeak: Float?
    @Published var timing = CaptionTiming()
    @Published var retryAvailable = false
    private lazy var panel = CaptionPanel()
    @Published private(set) var subtitles: Task<Void, Never>?
    private var hideTimer: Task<Void, Never>?
    @Published private(set) var passThrough = false

    private func display(_ source: String, _ translation: String) {
        let lines = options.lines(source, translation)
        panel.show(lines[0], lines[1])
        hideTimer?.cancel()
        hideTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            self?.panel.orderOut(nil)
        }
    }

    @objc func toggleCaptions() {
        if subtitles != nil {
            stopCaptions()
            return
        }
        guard !recorder.recording, !downloading else { return }
        let useModels = engine == .downloaded
        options.normalizeSource(for: engine)
        let selection = options
        if useModels && !DownloadedModels.installed {
            installed = false
            recorder.message = tr("請先下載模型", "Download the models first")
            showControls()
            return
        }
        let tap = CaptionTap()
        let source = recorder.audioSource
        captionTap = tap
        audioPeak = nil
        timing = CaptionTiming()
        retryAvailable = false
        panel.ignoresMouseEvents = passThrough
        recorder.message = tr("啟動音訊擷取…", "Starting capture…")
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, self.captionTap === tap else { return }
            self.stopCaptions()
            self.retryAvailable = true
            self.report(CaptureError(tr("收音逾時，請檢查系統音訊錄製權限後重試", "Capture timed out. Check system audio permissions and retry.")))
        }
        subtitles = Task { [weak self, tap] in
            guard let self else { return }
            do {
                let stream = try await tap.open(source) { [weak self, weak tap] peak in
                    Task { @MainActor in
                        guard let self, let tap, self.captionTap === tap else { return }
                        self.audioPeak = peak
                        self.watchdog?.cancel()
                        self.watchdog = nil
                    }
                }
                try Task.checkCancellation()
                self.recorder.message = useModels ? tr("載入本機模型…", "Loading on-device models…") : tr("準備 Apple 語音辨識…", "Preparing speech recognition…")
                self.display(self.recorder.message, "")
                let render: CaptionPipeline.Render = { [weak self] original, translated in
                    guard let self, self.captionTap === tap, !Task.isCancelled else { return }
                    self.recorder.message = source.title + tr(" · 辨識中", " · Listening")
                    self.display(original, translated)
                }
                if useModels {
                    try await DownloadedModels.run(stream, options: selection, render: render)
                } else {
                    let pipeline = CaptionPipeline(
                        source: selection.source.rawValue, target: selection.translationTarget,
                        showOriginal: selection.mode != .translated || selection.translationTarget == nil,
                        onTiming: { [weak self] timing in
                            if self?.captionTap === tap { self?.timing = timing }
                        })
                    try await pipeline.run(stream, render: render)
                }
                if self.captionTap === tap { self.stopCaptions() }
            } catch {
                guard self.captionTap === tap else { return }
                self.stopCaptions()
                self.retryAvailable = true
                self.report(error)
            }
        }
        if let button = item?.button { updateIcon(button) }
    }

    private func report(_ error: Error) {
        recorder.message = error.localizedDescription
        SystemSettings.openIfNeeded(error)
        display(recorder.message, "")
    }

    private func stopCaptions() {
        subtitles?.cancel()
        subtitles = nil
        hideTimer?.cancel()
        panel.orderOut(nil)
        recorder.message = tr("字幕已停止", "Captions stopped")
        watchdog?.cancel()
        watchdog = nil
        captionTap?.close()
        captionTap = nil
        audioPeak = nil
        if let button = item?.button { updateIcon(button) }
    }

    @objc func checkResources() {
        if engine == .downloaded {
            installed = DownloadedModels.installed
            recorder.message = installed ? tr("本機模型已安裝", "On-device models installed") : tr("請先下載模型", "Download the models first")
            showControls()
            return
        }
        options.normalizeSource(for: engine)
        let choice = options
        Task { [weak self] in
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: choice.source.rawValue)) else {
                self?.recorder.message = tr("不支援此原文語言", "Unsupported source language")
                return
            }
            let ready = await SpeechTranscriber.installedLocales.contains(locale)
            var status = ready ? tr("語音已安裝", "Speech installed") : tr("開始時下載語音資源", "Speech assets will download on start")
            var settingsPane: SystemSettingsPane?
            if let target = choice.translationTarget {
                let pair = await LanguageAvailability().status(from: Locale.Language(identifier: choice.source.rawValue), to: Locale.Language(identifier: target))
                switch pair {
                case .installed: status += tr(" · 翻譯已安裝", " · Translation installed")
                case .supported:
                    status += tr(" · 已開啟翻譯語言下載", " · Opened translation downloads")
                    settingsPane = .translationLanguages
                default: status += tr(" · 不支援這組翻譯語言", " · Unsupported translation pair")
                }
            }
            guard let self, self.engine == .apple, self.subtitles == nil, !self.recorder.recording else { return }
            self.recorder.message = status
            if let settingsPane { SystemSettings.open(settingsPane) }
            self.display(status, "")
        }
    }

    @objc func togglePassThrough() {
        passThrough.toggle()
        panel.ignoresMouseEvents = passThrough
        if !passThrough && subtitles != nil { display(tr("拖曳這裡移動字幕", "Drag here to move captions"), "") }
    }

    private func choices(_ title: String, _ values: [String], _ selected: String, _ action: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: title + " · " + selected, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for value in values {
            let entry = actionItem(value, action)
            entry.state = selected == value ? .on : .off
            submenu.addItem(entry)
        }
        parent.submenu = submenu
        parent.isEnabled = subtitles == nil && !recorder.recording && !downloading
        return parent
    }

    @objc private func chooseSource(_ sender: NSMenuItem) {
        if let language = CaptionLanguage.allCases.first(where: { $0.title == sender.title }) { options.source = language }
    }
    @objc private func chooseTarget(_ sender: NSMenuItem) {
        if let language = CaptionLanguage.allCases.first(where: { $0.title == sender.title }) { options.target = language }
    }
    @objc private func chooseMode(_ sender: NSMenuItem) {
        if let mode = CaptionMode.allCases.first(where: { $0.title == sender.title }) { options.mode = mode }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        rebuildMainMenu()
        StatusItemPlacement.seedDefaults()

        let item = NSStatusBar.system.statusItem(withLength: 0)
        item.autosaveName = StatusItemPlacement.autosaveName
        item.isVisible = true
        if let button = item.button {
            updateIcon(button)
            button.toolTip = "LiveCaptions"
            button.setAccessibilityTitle("LiveCaptions")
        }
        item.length = NSStatusItem.variableLength

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        self.item = item
        showControls()
    }

    private func rebuildMainMenu() {
        let mainMenu = NSMenu()
        let appMenu = NSMenu(title: "LiveCaptions")
        let menuRoot = mainMenu.addItem(withTitle: "LiveCaptions", action: nil, keyEquivalent: "")
        menuRoot.submenu = appMenu
        appMenu.addItem(actionItem(tr("開啟控制視窗", "Open Control Window"), #selector(showControls)))
        appMenu.addItem(withTitle: tr("關閉視窗", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("結束 LiveCaptions", "Quit LiveCaptions"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = mainMenu
    }

    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = UILanguage(rawValue: raw) else { return }
        uiLanguage = language
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showControls()
        return false
    }

    private func updateIcon(_ button: NSStatusBarButton) {
        let name = recorder.recording ? "record.circle.fill" : (subtitles == nil ? "captions.bubble" : "captions.bubble.fill")
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: "LiveCaptions") {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.title = "LC"
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if subtitles != nil { stopCaptions() }
        recorder.stop()
    }

    // Rebuild every time the menu opens so state (recording/saved/message) is current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if let button = item?.button { updateIcon(button) }
        menu.removeAllItems()

        let headline = NSMenuItem(title: recorder.message, action: nil, keyEquivalent: "")
        headline.isEnabled = false
        menu.addItem(headline)

        menu.addItem(.separator())
        menu.addItem(actionItem(tr("開啟控制視窗", "Open Control Window"), #selector(showControls)))
        menu.addItem(choices(tr("模型", "Engine"), CaptionEngine.allCases.map { $0.title }, engine.title, #selector(chooseEngine(_:))))
        if !recorder.recording && !downloading {
            menu.addItem(actionItem(tr(subtitles == nil ? "開始即時字幕" : "停止即時字幕", subtitles == nil ? "Start Live Captions" : "Stop Live Captions"), #selector(toggleCaptions)))
        }
        let sourceLanguages = CaptionLanguage.sources(for: engine).map { $0.title }
        let targetLanguages = CaptionLanguage.allCases.map { $0.title }
        menu.addItem(choices(tr("原文", "Source"), sourceLanguages, options.source.title, #selector(chooseSource(_:))))
        menu.addItem(choices(tr("字幕", "Captions"), targetLanguages, options.target.title, #selector(chooseTarget(_:))))
        menu.addItem(choices(tr("顯示", "Display"), CaptionMode.allCases.map { $0.title }, options.mode.title, #selector(chooseMode(_:))))
        if subtitles == nil && !recorder.recording && !downloading {
            menu.addItem(actionItem(tr("檢查語言資源", "Check Language Resources"), #selector(checkResources)))
        }
        let settings = NSMenuItem(title: tr("開啟系統設定", "Open System Settings"), action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu()
        for pane in SystemSettingsPane.allCases {
            let entry = actionItem(pane.title, #selector(openSettingsPane(_:)))
            entry.representedObject = pane
            settingsMenu.addItem(entry)
        }
        settings.submenu = settingsMenu
        menu.addItem(settings)
        let clicks = actionItem(tr("滑鼠穿透", "Click-Through Captions"), #selector(togglePassThrough))
        clicks.state = passThrough ? .on : .off
        menu.addItem(clicks)
        let languageItem = NSMenuItem(title: tr("介面語言", "Language") + " · " + uiLanguage.rawValue, action: nil, keyEquivalent: "")
        let languageMenu = NSMenu()
        for language in UILanguage.allCases {
            let entry = actionItem(language.rawValue, #selector(chooseLanguage(_:)))
            entry.representedObject = language.rawValue
            entry.state = language == uiLanguage ? .on : .off
            languageMenu.addItem(entry)
        }
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)
        menu.addItem(.separator())
        for source in AudioSource.allCases {
            let entry = NSMenuItem(title: source.title, action: #selector(pickAudioSource(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = source
            entry.state = source == recorder.audioSource ? .on : .off
            entry.isEnabled = !recorder.recording && subtitles == nil
            menu.addItem(entry)
        }
        if let notice = recorder.audioSource.notice {
            let warning = NSMenuItem(title: notice, action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
        }

        menu.addItem(.separator())
        if recorder.recording {
            menu.addItem(actionItem(tr("停止並存檔", "Stop & Save"), #selector(stopRecording)))
        } else if subtitles == nil && !downloading {
            menu.addItem(actionItem(tr("查看發聲程序", "Show Audible Processes"), #selector(inspect)))
            menu.addItem(actionItem(tr("開始錄音", "Start Recording"), #selector(startRecording)))
            if let url = recorder.saved {
                menu.addItem(actionItem(tr("回放錄音", "Play Recording"), #selector(replayRecording)))
                let reveal = actionItem(tr("在 Finder 顯示", "Reveal in Finder"), #selector(reveal(_:)))
                reveal.representedObject = url
                menu.addItem(reveal)
            }
        }

        menu.addItem(.separator())
        menu.addItem(actionItem(tr("結束", "Quit"), #selector(quit)))
    }

    private func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func pickAudioSource(_ sender: NSMenuItem) {
        guard let source = sender.representedObject as? AudioSource else { return }
        recorder.audioSource = source
    }

    @objc private func inspect() { recorder.inspectPlayback() }
    @objc private func startRecording() { recorder.start() }
    @objc private func stopRecording() { recorder.stop() }
    @objc private func replayRecording() { recorder.replay() }

    @objc private func reveal(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func quit() {
        recorder.stop()
        NSApp.terminate(nil)
    }
}
