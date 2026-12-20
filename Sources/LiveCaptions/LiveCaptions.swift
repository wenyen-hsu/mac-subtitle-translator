import AppKit
import SwiftUI
import AVFoundation
import Speech
import Translation
import CaptureCore

final class Recorder: NSObject, ObservableObject {
    @Published var browser = Browser.chrome
    @Published var message = "請先播放有聲影片"
    @Published var recording = false
    var saved: URL?
    private let capture = Capture()
    private var current: URL?
    private var player: AVAudioPlayer?

    func inspectPlayback() {
        do {
            let names = try playingProcesses().values.sorted()
            message = names.isEmpty ? "目前沒有發聲程序" : names.joined(separator: "、")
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
            try capture.start(browser, url: url)
            current = url
            saved = nil
            recording = true
            message = "正在錄製 \(browser.rawValue)"
        } catch {
            message = error.localizedDescription
            SystemSettings.openIfNeeded(error)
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
            SystemSettings.openIfNeeded(error)
        }
    }

    func replay() {
        guard let saved else { return }
        do {
            player = try AVAudioPlayer(contentsOf: saved)
            if player?.play() != true { throw CaptureError("無法回放") }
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
        recorder.message = SystemSettings.open(pane) ? "已開啟\(pane.title)" : "無法開啟系統設定"
    }

    @objc private func openSettingsPane(_ sender: NSMenuItem) {
        guard let pane = sender.representedObject as? SystemSettingsPane else { return }
        openSystemSettings(pane)
    }

    func installModels() {
        guard !downloading, subtitles == nil, !recorder.recording else { return }
        downloading = true
        recorder.message = "正在下載並驗證模型…"
        Task {
            defer {
                installed = DownloadedModels.installed
                downloading = false
            }
            do {
                try await DownloadedModels.install()
                recorder.message = "模型已安裝，可以離線使用"
            } catch { report(error) }
        }
    }

    @objc private func chooseEngine(_ sender: NSMenuItem) {
        guard let selected = CaptionEngine.allCases.first(where: { $0.title == sender.title }) else { return }
        engine = selected
        if engine == .downloaded && !installed { showControls() }
    }
    private let captionTap = Capture()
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
            recorder.message = "請先下載模型"
            showControls()
            return
        }
        let pipeline = CaptionPipeline(
            source: options.source.rawValue,
            target: options.translationTarget,
            showOriginal: options.mode != .translated || options.translationTarget == nil
        )
        do {
            let stream = try captionTap.stream(recorder.browser)
            panel.ignoresMouseEvents = passThrough
            recorder.message = "即時字幕 · " + recorder.browser.rawValue
            display(useModels ? "載入本機模型…" : "準備 Apple 語音辨識…", "")
            subtitles = Task { [weak self] in
                do {
                    let render: CaptionPipeline.Render = { [weak self] original, translated in
                        guard !Task.isCancelled else { return }
                        guard let self, self.subtitles != nil else { return }
                        self.display(original, translated)
                    }
                    if useModels {
                        try await DownloadedModels.run(stream, options: selection, render: render)
                    } else {
                        try await pipeline.run(stream, render: render)
                    }
                    guard !Task.isCancelled else { return }
                    self?.stopCaptions()
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.stopCaptions()
                    self?.report(error)
                }
            }
            if let button = item?.button { updateIcon(button) }
        } catch { report(error) }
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
        recorder.message = "字幕已停止"
        do { try captionTap.stop() } catch { report(error) }
        if let button = item?.button { updateIcon(button) }
    }

    @objc func checkResources() {
        if engine == .downloaded {
            installed = DownloadedModels.installed
            recorder.message = installed ? "本機模型已安裝" : "請先下載模型"
            showControls()
            return
        }
        options.normalizeSource(for: engine)
        let choice = options
        Task { [weak self] in
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: choice.source.rawValue)) else {
                self?.recorder.message = "不支援此原文語言"
                return
            }
            let ready = await SpeechTranscriber.installedLocales.contains(locale)
            var status = ready ? "語音已安裝" : "開始時下載語音資源"
            var settingsPane: SystemSettingsPane?
            if let target = choice.translationTarget {
                let pair = await LanguageAvailability().status(from: Locale.Language(identifier: choice.source.rawValue), to: Locale.Language(identifier: target))
                switch pair {
                case .installed: status += " · 翻譯已安裝"
                case .supported:
                    status += " · 已開啟翻譯語言下載"
                    settingsPane = .translationLanguages
                default: status += " · 不支援這組翻譯語言"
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
        if !passThrough && subtitles != nil { display("拖曳這裡移動字幕", "") }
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
        if let mode = CaptionMode(rawValue: sender.title) { options.mode = mode }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let mainMenu = NSMenu()
        let appMenu = NSMenu(title: "LiveCaptions")
        let menuRoot = mainMenu.addItem(withTitle: "LiveCaptions", action: nil, keyEquivalent: "")
        menuRoot.submenu = appMenu
        appMenu.addItem(actionItem("開啟控制視窗", #selector(showControls)))
        appMenu.addItem(withTitle: "關閉視窗", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "結束 LiveCaptions", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = mainMenu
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
        menu.addItem(actionItem("開啟控制視窗", #selector(showControls)))
        menu.addItem(choices("模型", CaptionEngine.allCases.map { $0.title }, engine.title, #selector(chooseEngine(_:))))
        if !recorder.recording && !downloading {
            menu.addItem(actionItem(subtitles == nil ? "開始即時字幕" : "停止即時字幕", #selector(toggleCaptions)))
        }
        let sourceLanguages = CaptionLanguage.sources(for: engine).map { $0.title }
        let targetLanguages = CaptionLanguage.allCases.map { $0.title }
        menu.addItem(choices("原文", sourceLanguages, options.source.title, #selector(chooseSource(_:))))
        menu.addItem(choices("字幕", targetLanguages, options.target.title, #selector(chooseTarget(_:))))
        menu.addItem(choices("顯示", CaptionMode.allCases.map { $0.rawValue }, options.mode.rawValue, #selector(chooseMode(_:))))
        if subtitles == nil && !recorder.recording && !downloading {
            menu.addItem(actionItem("檢查語言資源", #selector(checkResources)))
        }
        let settings = NSMenuItem(title: "開啟系統設定", action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu()
        for pane in SystemSettingsPane.allCases {
            let entry = actionItem(pane.title, #selector(openSettingsPane(_:)))
            entry.representedObject = pane
            settingsMenu.addItem(entry)
        }
        settings.submenu = settingsMenu
        menu.addItem(settings)
        let clicks = actionItem("滑鼠穿透", #selector(togglePassThrough))
        clicks.state = passThrough ? .on : .off
        menu.addItem(clicks)
        menu.addItem(.separator())
        for browser in Browser.allCases {
            let entry = NSMenuItem(title: browser.rawValue, action: #selector(pickBrowser(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = browser.rawValue
            entry.state = browser == recorder.browser ? .on : .off
            entry.isEnabled = !recorder.recording && subtitles == nil
            menu.addItem(entry)
        }
        if recorder.browser == .safari {
            let warning = NSMenuItem(title: "可能同時錄到其他 WebKit App，請先暫停其播放", action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
        }

        menu.addItem(.separator())
        if recorder.recording {
            menu.addItem(actionItem("停止並存檔", #selector(stopRecording)))
        } else if subtitles == nil && !downloading {
            menu.addItem(actionItem("查看發聲程序", #selector(inspect)))
            menu.addItem(actionItem("開始錄音", #selector(startRecording)))
            if let url = recorder.saved {
                menu.addItem(actionItem("回放錄音", #selector(replayRecording)))
                let reveal = actionItem("在 Finder 顯示", #selector(reveal(_:)))
                reveal.representedObject = url
                menu.addItem(reveal)
            }
        }

        menu.addItem(.separator())
        menu.addItem(actionItem("結束", #selector(quit)))
    }

    private func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func pickBrowser(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let browser = Browser(rawValue: raw) else { return }
        recorder.browser = browser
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
