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
                    Text(tr("即時字幕", "Live Captions")).font(.title2.bold())
                    Text(recorder.message).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Picker(tr("介面語言", "Language"), selection: $app.uiLanguage) {
                    ForEach(UILanguage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                if active { Image(systemName: "waveform").foregroundStyle(.green) }
            }
            if active {
                HStack {
                    if let peak = app.audioPeak {
                        Text(peak > 0.0001 ? tr("已收到聲音", "Audio detected") : tr("收到靜音", "Silent audio"))
                        ProgressView(value: min(1, peak.squareRoot())).frame(width: 72)
                    } else {
                        Text(tr("尚未收到音訊", "No audio yet"))
                    }
                    if let recognition = app.timing.recognition {
                        Text(String(format: tr("辨識 %.2fs", "Speech %.2fs"), recognition))
                        if let translation = app.timing.translation {
                            Text(String(format: tr("翻譯 %.2fs", "Translation %.2fs"), translation))
                        }
                        Text(String(format: "P95 %.2fs", app.timing.p95 ?? 0))
                    }
                }.font(.caption.monospacedDigit())
            } else if app.retryAvailable {
                Button(tr("重試收音", "Retry capture")) { app.toggleCaptions() }.disabled(locked)
            }
            Picker(tr("模型", "Engine"), selection: $app.engine) {
                ForEach(CaptionEngine.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).disabled(locked)
            if app.engine == .downloaded {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Cohere Transcribe 2.0 Nano · Hy-MT3-1.8B").font(.callout.bold())
                        Text(app.installed
                             ? tr("已安裝 · 本機離線執行", "Installed · runs offline on-device")
                             : tr("首次下載約 1.6 GB", "First download ≈ 1.6 GB")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if app.downloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(app.installed ? tr("重新安裝", "Reinstall") : tr("下載模型", "Download Models")) { app.installModels() }.disabled(locked)
                    }
                }
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 14) {
                GridRow {
                    Label(tr("音訊來源", "Audio Source"), systemImage: "speaker.wave.2")
                    Picker(tr("音訊來源", "Audio Source"), selection: $recorder.audioSource) {
                        ForEach(AudioSource.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Label(tr("原文", "Source"), systemImage: "waveform")
                    languages(tr("原文", "Source"), $app.options.source, choices: CaptionLanguage.sources(for: app.engine))
                }
                GridRow {
                    Label(tr("字幕", "Captions"), systemImage: "character.bubble")
                    languages(tr("字幕", "Captions"), $app.options.target, choices: CaptionLanguage.allCases).disabled(app.options.mode == .original)
                }
                GridRow {
                    Label(tr("顯示", "Display"), systemImage: "rectangle.on.rectangle")
                    Picker(tr("顯示", "Display"), selection: $app.options.mode) {
                        ForEach(CaptionMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
            }.disabled(locked)
            Text(recorder.audioSource.notice ?? tr("原文會依所選模型顯示可辨識語言；字幕可選所有翻譯語言。",
                    "Source languages are limited to what the selected engine can recognize; captions can use any translation language."))
                .font(.caption).foregroundStyle(.secondary)
            Toggle(tr("滑鼠穿透字幕", "Click-through captions"), isOn: Binding(get: { app.passThrough }, set: { _ in app.togglePassThrough() }))
                .toggleStyle(.switch).controlSize(.small)
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                Label(tr("系統設定", "System Settings"), systemImage: "gearshape").font(.headline)
                Text(tr("需要語言包或權限時會自動跳轉；也可以直接開啟對應頁面。",
                        "Opens automatically when language packs or permissions are missing; you can also open each page directly."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 9) {
                    Button(tr("翻譯語言下載", "Translation Languages")) { app.openSystemSettings(.translationLanguages) }
                    Button(tr("音訊錄製權限", "Audio Recording")) { app.openSystemSettings(.systemAudioCapture) }
                    Button(tr("語音辨識權限", "Speech Recognition")) { app.openSystemSettings(.speechRecognition) }
                }.controlSize(.small)
            }
            Divider()
            HStack {
                Button(tr("檢查語言資源", "Check Language Resources")) { app.checkResources() }.disabled(locked)
                Spacer()
                Button { app.toggleCaptions() } label: {
                    Label(active ? tr("停止即時字幕", "Stop Live Captions") : tr("開始即時字幕", "Start Live Captions"),
                          systemImage: active ? "stop.fill" : "play.fill")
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
