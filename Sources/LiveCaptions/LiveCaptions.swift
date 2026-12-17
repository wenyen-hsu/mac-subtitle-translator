import AppKit
import AVFoundation
import CaptureCore

final class Recorder: NSObject {
    var browser = Browser.chrome
    var message = "請先播放有聲影片"
    var recording = false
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
        }
    }

    func replay() {
        guard let saved else { return }
        do {
            player = try AVAudioPlayer(contentsOf: saved)
            if player?.play() != true { throw CaptureError("無法回放") }
        } catch {
            message = error.localizedDescription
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

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let recorder = Recorder()
    var item: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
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
        menu.delegate = self
        item.menu = menu
        self.item = item
    }

    private func updateIcon(_ button: NSStatusBarButton) {
        let name = recorder.recording ? "record.circle.fill" : "waveform"
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: "LiveCaptions") {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.title = "LC"
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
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
        for browser in Browser.allCases {
            let entry = NSMenuItem(title: browser.rawValue, action: #selector(pickBrowser(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = browser.rawValue
            entry.state = browser == recorder.browser ? .on : .off
            entry.isEnabled = !recorder.recording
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
        } else {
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
