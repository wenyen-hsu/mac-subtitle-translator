import SwiftUI
import Translation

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
    @State private var preparation: TranslationSession.Configuration?
    @State private var resources = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(session.status, systemImage: session.active ? "waveform" : "captions.bubble")
                        .font(.headline).foregroundStyle(.teal)
                    SubtitlePreview(video: video).aspectRatio(video.compact ? 960.0 / 180 : 2.4, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .accessibilityLabel(session.original + session.translated)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("字幕大小")
                            Picker("字幕大小", selection: $video.fontSize) {
                                Text("小").tag(-1)
                                Text("標準").tag(0)
                                Text("大").tag(1)
                            }.pickerStyle(.segmented)
                        }
                        HStack {
                            Text("字幕背景")
                            Picker("字幕背景", selection: $video.darkBackground) {
                                Text("霧面玻璃").tag(false)
                                Text("深色").tag(true)
                            }.pickerStyle(.segmented)
                        }
                        Toggle("只顯示繁中（窄版）", isOn: $video.compact)
                            .disabled(!session.translate || session.active)
                        Toggle("關閉浮窗後繼續辨識", isOn: $video.keepListening)
                        Text(video.keepListening ? "請回到 App 按停止擷取。" : "關閉浮窗或系統結束浮窗時會停止擷取。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("子母畫面可用兩指縮放、拖至角落。霧面效果不會透出底下的影片。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    HStack {
                        metric("收到音訊", session.received)
                        metric("有聲片段", session.audible)
                    }
                    HStack {
                        metric("英文定稿", session.timing.recognition)
                        metric("繁中定稿", session.timing.translation)
                        metric("近期 P95", session.timing.p95)
                    }
                    if !session.performance.isEmpty {
                        Text(session.performance).font(.caption.monospacedDigit())
                    }
                    if session.received > 5 && session.audible == 0 {
                        Text("目前只收到靜音。請確認影片正在播放，或換一段非受保護的影片。")
                    }
                    Toggle("英文 → 繁體中文", isOn: $session.translate).disabled(session.active)
                    .onChange(of: session.translate) { _, enabled in
                        if !enabled { video.compact = false }
                    }
                    if session.translate && !session.active {
                        Button("準備翻譯語言包") {
                            resources = "正在檢查語言包…"
                            preparation = .init(source: .init(identifier: "en"), target: .init(identifier: "zh-Hant"))
                        }.disabled(preparation != nil)
                        if !resources.isEmpty { Text(resources).font(.footnote) }
                    }
                    Button {
                        if session.active { session.stop() } else { session.start() }
                    } label: {
                        Label(session.active ? "停止擷取" : "開始擷取", systemImage: session.active ? "stop.fill" : "play.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large).tint(session.active ? .red : .teal)
                    Button { video.toggle() } label: {
                        Label(video.floating ? "關閉子母畫面" : "開啟子母畫面", systemImage: "pip").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).controlSize(.large).disabled(!session.active)
                    if !video.message.isEmpty { Text(video.message).foregroundStyle(.orange) }
                    Text("選擇分享整個螢幕，接著切到 YouTube 播放英文影片。擷取期間會處理其他 App 的音訊。僅在本機辨識，不儲存影音。測試完請停止擷取。")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(20)
            }.navigationTitle("LiveCaptions")
        }
        .translationTask(preparation) { translator in
            do {
                try await translator.prepareTranslation()
                resources = "英文與繁體中文翻譯已就緒"
            } catch { resources = error.localizedDescription }
            preparation = nil
        }
    }

    private func metric(_ title: String, _ value: Double?) -> some View {
        VStack(spacing: 6) {
            Text(value.map { String(format: "%.1f 秒", $0) } ?? "—").font(.headline.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
