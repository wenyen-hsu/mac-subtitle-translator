import CaptureCore
import SwiftUI
import Translation
import Speech

@main
struct PhoneApp: App {
    @StateObject private var session = Session()
    var body: some Scene {
        WindowGroup { Home(session: session, video: session.video) }
    }
}

struct Home: View {
    @ObservedObject var session: Session
    @ObservedObject var video: CaptionVideo
    @State private var language = UILanguage.current
    @AppStorage("phone.source") private var source = CaptionLanguage.english
    @AppStorage("phone.secondary") private var secondary = ""
    @AppStorage("phone.target") private var target = CaptionLanguage.chinese
    @AppStorage("phone.originalOnly") private var originalOnly = false
    @State private var confirmSharing = false
    @State private var pendingTest: TestDuration?
    private let pages = "https://github.com/wenyen-hsu/mac-subtitle-translator/blob/0b22ba4a2345524bdfca724cd992e25d84ab1545/iOS/"
    @State private var preparing = false
    @State private var readyPair: String?
    private var pair: String { options.spokenLanguages.map(\.rawValue).joined(separator: "+") + "/" + (options.translationTarget ?? "") }

    private var options: CaptionOptions {
        var choice = CaptionOptions()
        choice.source = source
        if let second = CaptionLanguage(rawValue: secondary), second != source, second.supportsSource(in: .apple) {
            choice.secondary = second
        }
        choice.target = target
        choice.mode = originalOnly ? .original : .both
        return choice
    }

    private func languagePicker(_ title: String, _ selection: Binding<CaptionLanguage>, _ languages: [CaptionLanguage]) -> some View {
        LabeledContent(title) {
            Picker(title, selection: selection) {
                ForEach(languages, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden()
        }
    }

    private var interfaceSelection: Binding<UILanguage> {
        Binding(get: { language }, set: { value in
            UILanguage.current = value
            language = value
            session.status = tr("準備就緒", "Ready")
            video.refreshLanguage()
        })
    }

    private var languageControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(tr("介面語言", "Interface")) {
                Picker(tr("介面語言", "Interface"), selection: interfaceSelection) {
                    ForEach(UILanguage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
            }
            languagePicker(tr("影片原文", "Spoken language"), $source, CaptionLanguage.sources(for: .apple))
            Picker(tr("第二原文（測試）", "Second language (beta)"), selection: $secondary) {
                Text(tr("關閉", "Off")).tag("")
                ForEach(CaptionLanguage.sources(for: .apple).filter { $0 != source }, id: \.self) {
                    Text($0.title).tag($0.rawValue)
                }
            }
            .onChange(of: source, initial: true) { _, _ in
                if options.secondary == nil { secondary = "" }
            }
            if options.secondary != nil {
                Text(tr("適合兩種語言輪流說話。暫稿可能修正，耗電量可能增加。", "For alternating speakers. Drafts may change and battery use may increase."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle(tr("只顯示原文", "Original only"), isOn: $originalOnly)
            if !originalOnly {
                languagePicker(tr("字幕語言", "Translate to"), $target, CaptionLanguage.allCases)
                if options.translationTarget == nil {
                    Text(tr("語言相同，只顯示原文。", "Matching languages show only the original.")).font(.footnote)
                }
            }
        }
        .pickerStyle(.menu)
        .disabled(session.active || preparing)
        .onChange(of: options.translationTarget, initial: true) { _, value in
            if value == nil { video.compact = false }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    languageControls
                    if !session.active {
                        LanguageResources(options: options, preparing: $preparing, readyPair: $readyPair, pair: pair)
                            .id(language.rawValue + pair)
                    }
                    Label(session.status, systemImage: session.active ? "waveform" : "captions.bubble")
                        .font(.headline).foregroundStyle(.teal)
                    SubtitlePreview(video: video).aspectRatio(video.aspectRatio, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .accessibilityLabel(session.original + session.translated)
                    Button {
                        if session.active {
                            session.stop()
                        } else {
                            pendingTest = nil
                            confirmSharing = true
                        }
                    } label: {
                        Label(captureTitle, systemImage: session.active ? "stop.fill" : "play.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large).tint(session.active ? .red : .teal).disabled(session.stopping || (!session.active && (preparing || readyPair != pair)))
                    DiagnosticControls(session: session, ready: !preparing && readyPair == pair) { duration in
                        if session.capturing {
                            session.runTest(options, duration: duration)
                        } else {
                            pendingTest = duration
                            confirmSharing = true
                        }
                    }
                    Button { video.toggle() } label: {
                        Label(video.floating ? tr("關閉子母畫面", "Close Picture in Picture") : tr("開啟子母畫面", "Start Picture in Picture"), systemImage: "pip").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).controlSize(.large).disabled(!session.capturing)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(tr("字幕大小", "Text size"))
                            Picker(tr("字幕大小", "Text size"), selection: $video.fontSize) {
                                Text(tr("小", "Small")).tag(-1)
                                Text(tr("標準", "Default")).tag(0)
                                Text(tr("大", "Large")).tag(1)
                            }.pickerStyle(.segmented)
                        }
                        HStack {
                            Text(tr("字幕背景", "Background"))
                            Picker(tr("字幕背景", "Background"), selection: $video.darkBackground) {
                                Text(tr("霧面玻璃", "Frosted")).tag(false)
                                Text(tr("深色", "Dark")).tag(true)
                            }.pickerStyle(.segmented)
                        }
                        Toggle(tr("固定寬版字幕", "Always use wide captions"), isOn: $video.alwaysWide)
                        Text(tr("預設隨手機轉橫加寬。若浮窗沒有跟著變寬，請在開啟前選固定寬版。", "Captions widen in landscape. If the window stays narrow, enable wide captions before starting PiP."))
                            .font(.footnote).foregroundStyle(.secondary)
                        Toggle(tr("只顯示譯文（窄版）", "Translation only (compact)"), isOn: $video.compact)
                            .disabled(options.translationTarget == nil || session.active)
                        Toggle(tr("關閉浮窗後繼續辨識", "Keep listening after closing PiP"), isOn: $video.keepListening)
                        Text(video.keepListening ? tr("請回到 App 按停止擷取。", "Return to the app and tap Stop Capture to finish.") : tr("關閉浮窗或系統結束浮窗時會停止擷取。", "Capture stops when you or the system close PiP."))
                            .font(.footnote).foregroundStyle(.secondary)
                        Text(tr("子母畫面可用兩指縮放、拖至角落。霧面效果不會透出底下的影片。", "Pinch to resize PiP or drag it to a corner. The frosted background is opaque."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    HStack {
                        metric(tr("收到音訊", "Audio received"), session.received)
                        metric(tr("有聲片段", "Audible"), session.audible)
                    }
                    HStack {
                        metric(tr("原文定稿", "Original"), session.timing.recognition)
                        metric(tr("譯文定稿", "Translation"), session.timing.translation)
                        metric(tr("近期 P95", "Recent P95"), session.timing.p95)
                    }
                    if !session.performance.isEmpty {
                        Text(session.performance).font(.caption.monospacedDigit())
                    }
                    if session.received > 5 && session.audible == 0 {
                        Text(tr("目前只收到靜音。請確認影片正在播放，或換一段非受保護的影片。", "Only silence detected. Check playback or try an unprotected video."))
                    }
                    if !video.message.isEmpty { Text(video.message).foregroundStyle(.orange) }
                    Text(tr("選擇分享整個螢幕，接著播放你有權處理的影片。擷取期間會處理其他 App 的音訊。僅在本機辨識，不儲存影音。測試完請停止擷取。", "Share the entire screen and play a video you have permission to process. Audio from other apps may be included. Processing stays on device. Stop capture when finished."))
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Link(tr("隱私權政策", "Privacy Policy"), destination: URL(string: pages + "Privacy.md")!)
                        Spacer()
                        Link(tr("使用支援", "Support"), destination: URL(string: pages + "Support.md")!)
                    }
                }.padding(20)
            }.navigationTitle("LiveCaptions")
        }
        .alert(tr("分享播放音訊", "Share playback audio"), isPresented: $confirmSharing) {
            Button(tr("取消", "Cancel"), role: .cancel) {}
            Button(tr("繼續分享", "Continue")) {
                guard !preparing, readyPair == pair else { return }
                if let duration = pendingTest { session.runTest(options, duration: duration) } else { session.start(options) }
            }
        } message: {
            Text(tr("分享整個螢幕期間，其他 App 的聲音也可能被即時轉成字幕。請先暫停私人內容。只在本機處理音訊，不保存影音。可在這裡或點 iOS 分享指示停止。", "While sharing your entire screen, audio from other apps may be captioned. Pause private playback first. Audio is processed on this device. No recordings are saved. Stop here or via the iOS sharing indicator."))
        }
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.size.width > geometry.size.height
        } action: { landscape in
            video.setLandscape(landscape)
        }
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            video.updateOrientation()
        }
        .onDisappear { UIDevice.current.endGeneratingDeviceOrientationNotifications() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            video.updateOrientation()
        }
    }

    private var captureTitle: String {
        if session.stopping { return tr("正在停止…", "Stopping…") }
        if session.needsStopRetry { return tr("重試停止分享", "Retry Stop") }
        return session.active ? tr("停止擷取", "Stop Capture") : tr("開始擷取", "Start Capture")
    }

    private func metric(_ title: String, _ value: Double?) -> some View {
        VStack(spacing: 6) {
            Text(value.map { String(format: tr("%.1f 秒", "%.1f s"), $0) } ?? "—").font(.headline.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct LanguageResources: View {
    let options: CaptionOptions
    @Binding var preparing: Bool
    @Binding var readyPair: String?
    let pair: String
    @State private var preparation: TranslationSession.Configuration?
    @State private var status = tr("檢查語言包…", "Checking languages…")
    @State private var needsDownload = false
    @State private var failure = ""
    @Environment(\.scenePhase) private var phase
    @State private var refresh = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(status).font(.footnote).foregroundStyle(.secondary)
            if !failure.isEmpty { Text(failure).font(.footnote).foregroundStyle(.orange) }
            if needsDownload || !failure.isEmpty {
                Button(tr("下載語言包", "Download languages")) {
                    preparing = true
                    Task { await check(download: true) }
                }.disabled(preparing)
            }
        }
        .task(id: refresh) { await check(download: false) }
        .onChange(of: phase) { _, value in
            if value == .active && !preparing { refresh += 1 }
        }
        .translationTask(preparation) { translator in
            do {
                try await translator.prepareTranslation()
                await check(download: false)
                preparation = nil
            } catch {
                preparation = nil
                failure = error.localizedDescription
            }
            preparing = false
        }
    }

    private func check(download: Bool) async {
        guard !Task.isCancelled else { return }
        readyPair = nil
        failure = ""
        needsDownload = false
        defer { if download && preparation == nil { preparing = false } }
        for language in options.spokenLanguages {
            guard await check(language, download: download) else {
                status = language.title + " · " + status
                return
            }
        }
        guard !Task.isCancelled else { return }
        if options.secondary != nil { status = tr("兩種原文資源已就緒", "Both languages ready") }
        readyPair = pair
    }

    private func check(_ language: CaptionLanguage, download: Bool) async -> Bool {
        let source = Locale(identifier: language.rawValue)
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: source) else {
            status = tr("此裝置不支援所選語音，請換一種原文語言。", "Choose another spoken language. Recognition is unavailable on this device for this language.")
            return false
        }
        guard !Task.isCancelled else { return false }
        let speech = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let speechStatus = await AssetInventory.status(forModules: [speech])
        guard !Task.isCancelled else { return false }
        guard speechStatus != .unsupported else {
            status = tr("請換一種支援語音辨識的語言。", "Select a supported spoken language.")
            return false
        }
        var speechInstalled = speechStatus == .installed
        if download && !speechInstalled {
            status = tr("下載語音辨識資源…", "Downloading speech recognition…")
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [speech]) {
                    try await request.downloadAndInstall()
                }
                speechInstalled = await AssetInventory.status(forModules: [speech]) == .installed
            } catch {
                status = tr("語音資源尚未安裝", "Speech resources not installed")
                failure = error.localizedDescription
                return false
            }
        }
        guard !Task.isCancelled else { return false }
        status = speechInstalled ? tr("語音已安裝", "Speech installed") : tr("語音待下載", "Speech download needed")
        if let target = options.translationTarget, language != options.target {
            let from = Locale.Language(identifier: language.rawValue)
            let to = Locale.Language(identifier: target)
            let availability = await LanguageAvailability().status(from: from, to: to)
            guard !Task.isCancelled else { return false }
            switch availability {
            case .installed:
                status += tr(" · 翻譯已安裝", " · Translation installed")
            case .supported:
                status += tr(" · 翻譯待下載", " · Translation download needed")
                needsDownload = true
                if download && speechInstalled {
                    status = tr("準備翻譯語言包…", "Preparing translation languages…")
                    preparation = .init(source: from, target: to)
                }
                return false
            default:
                status += tr(" · 不支援此語言組合，請更換字幕語言或只顯示原文。", " · Unsupported pair. Change the target or select original only.")
                return false
            }
        }
        needsDownload = !speechInstalled
        return speechInstalled
    }
}
