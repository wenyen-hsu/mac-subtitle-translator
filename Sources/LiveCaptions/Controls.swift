import SwiftUI
import CaptureCore

struct Controls: View {
    @ObservedObject var app: AppDelegate
    @ObservedObject var recorder: Recorder

    private var active: Bool { app.subtitles != nil }
    private var locked: Bool { active || recorder.recording || app.downloading }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "captions.bubble.fill")
                    .font(.system(size: 34)).foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 4) {
                    Text("即時字幕").font(.title2.bold())
                    Text(recorder.message).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if active { Image(systemName: "waveform").foregroundStyle(.green) }
            }
            Picker("模型", selection: $app.engine) {
                ForEach(CaptionEngine.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).disabled(locked)
            if app.engine == .downloaded {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Cohere Transcribe 2.0 Nano · Hy-MT3-1.8B").font(.callout.bold())
                        Text(app.installed ? "已安裝 · 本機離線執行" : "首次下載約 1.6 GB").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if app.downloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(app.installed ? "重新安裝" : "下載模型") { app.installModels() }.disabled(locked)
                    }
                }
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 14) {
                GridRow {
                    Label("瀏覽器", systemImage: "globe")
                    Picker("瀏覽器", selection: $recorder.browser) {
                        ForEach(Browser.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Label("原文", systemImage: "waveform")
                    languages("原文", $app.options.source, choices: CaptionLanguage.sources(for: app.engine))
                }
                GridRow {
                    Label("字幕", systemImage: "character.bubble")
                    languages("字幕", $app.options.target, choices: CaptionLanguage.allCases).disabled(app.options.mode == .original)
                }
                GridRow {
                    Label("顯示", systemImage: "rectangle.on.rectangle")
                    Picker("顯示", selection: $app.options.mode) {
                        ForEach(CaptionMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
            }.disabled(locked)
            Text("原文會依所選模型顯示可辨識語言；字幕可選所有翻譯語言。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("滑鼠穿透字幕", isOn: Binding(get: { app.passThrough }, set: { _ in app.togglePassThrough() }))
                .toggleStyle(.switch).controlSize(.small)
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                Label("系統設定", systemImage: "gearshape").font(.headline)
                Text("需要語言包或權限時會自動跳轉；也可以直接開啟對應頁面。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 9) {
                    Button("翻譯語言下載") { app.openSystemSettings(.translationLanguages) }
                    Button("音訊錄製權限") { app.openSystemSettings(.systemAudioCapture) }
                    Button("語音辨識權限") { app.openSystemSettings(.speechRecognition) }
                }.controlSize(.small)
            }
            Divider()
            HStack {
                Button("檢查語言資源") { app.checkResources() }.disabled(locked)
                Spacer()
                Button { app.toggleCaptions() } label: {
                    Label(active ? "停止即時字幕" : "開始即時字幕", systemImage: active ? "stop.fill" : "play.fill")
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(recorder.recording || app.downloading || (app.engine == .downloaded && !app.installed && !active))
            }
        }
        .padding(24).frame(width: 470).fixedSize(horizontal: false, vertical: true)
    }

    private func languages(_ title: String, _ selection: Binding<CaptionLanguage>, choices: [CaptionLanguage]) -> some View {
        Picker(title, selection: selection) {
            ForEach(choices, id: \.self) { Text($0.title).tag($0) }
        }.labelsHidden()
    }
}
