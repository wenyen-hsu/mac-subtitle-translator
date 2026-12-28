import CaptureCore
import MessageUI
import SwiftUI

enum TestDuration: Int {
    case quick = 60
    case thermal = 1800
}

/// Numeric samples only. Keep the report independent of captions and audio buffers.
struct LatencyTest {
    let start = ProcessInfo.processInfo.systemUptime
    let duration: TestDuration
    let received: Double
    let audible: Double
    let frames: Int
    let battery: Float
    private(set) var samples: [String] = []
    private(set) var delays: [Int] = []
    var elapsed: Double { ProcessInfo.processInfo.systemUptime - start }

    private(set) var readings: [String] = []
    private(set) var peak = 0
    private var nextReading = 0
    private var lastHeat: Int?
    private var lastPower: Int?

    mutating func sample(seconds: Double, heat: Int, level: Float, power: Int,
                         audio: Double, sound: Double, frameCount: Int, final: Bool = false) {
        guard final || Int(seconds) >= nextReading || lastHeat != heat || lastPower != power else { return }
        nextReading = (Int(seconds) / 10 + 1) * 10
        lastHeat = heat
        lastPower = power
        peak = max(peak, heat)
        let percent = level < 0 ? "n/a" : String(Int((level * 100).rounded()))
        let audioMS = Int(((audio - received) * 1000).rounded())
        let soundMS = Int(((sound - audible) * 1000).rounded())
        readings.append("\(Int(seconds * 1000)),\(heat),\(percent),\(power),\(audioMS),\(soundMS),\(frameCount - frames),\(delays.count)")
    }

    mutating func record(_ timing: CaptionTiming, heat: Int) {
        guard let recognition = timing.recognition else { return }
        let original = Int((recognition * 1000).rounded())
        let translation = timing.translation.map { Int(($0 * 1000).rounded()) }
        delays.append(translation ?? original)
        samples.append("\(Int(elapsed * 1000)),\(original),\(translation.map(String.init) ?? ""),\(heat)")
    }

    func summary(options: CaptionOptions, compact: Bool, audio: Double, sound: Double,
                 frameCount: Int, level: Float, heat: Int, completed: Bool) -> String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let sorted = delays.sorted()
        let p95 = sorted.isEmpty ? "n/a" : String(sorted[(sorted.count * 95 - 1) / 100])
        let delta = battery >= 0 && level >= 0 ? String(Int(((level - battery) * 100).rounded())) : "n/a"
        return """
        LiveCaptions build=\(build) source=\(options.spokenLanguages.map(\.rawValue).joined(separator: "+")) recognition=\(options.secondary == nil ? "single" : "dual") target=\(options.translationTarget ?? "original") compact=\(compact)
        completed=\(completed) elapsed_ms=\(Int(elapsed * 1000)) audio_ms=\(Int((audio - received) * 1000)) audible_ms=\(Int((sound - audible) * 1000))
        frames=\(frameCount - frames) battery_delta_pct=\(delta) thermal_end=\(heat) finals=\(sorted.count) p95_ms=\(p95)
        planned_s=\(duration.rawValue) thermal_peak=\(peak) readings=\(readings.count)
        elapsed_ms,recognition_ms,translation_total_ms,thermal
        \(samples.joined(separator: "\n"))
        elapsed_ms,thermal,battery_pct,power,audio_ms,audible_ms,frames,finals
        \(readings.joined(separator: "\n"))
        """
    }
}

struct DiagnosticControls: View {
    @ObservedObject var session: Session
    let ready: Bool
    let start: (TestDuration) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var composing = false
    private var recipient: String {
        let email = (Bundle.main.object(forInfoDictionaryKey: "FeedbackEmail") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.lowercased().hasSuffix("@tahoo.com.tw") else { return "" }
        return email
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let remaining = session.testRemaining {
                Text(String(format: tr("測試剩餘 %02d:%02d", "Testing · %02d:%02d"), remaining / 60, remaining % 60)).monospacedDigit()
            } else {
                Button(tr("一鍵測試（60 秒）", "Run 60-second test")) { start(.quick) }
                    .disabled(session.active ? !session.capturing : !ready)
                Button(tr("發熱測試（30 分鐘）", "Thermal test (30 min)")) { start(.thermal) }
                    .disabled(session.active ? !session.capturing : !ready)
                if !session.report.isEmpty {
                    Text(session.report.components(separatedBy: "\nelapsed_ms,")[0])
                        .font(.caption.monospaced()).textSelection(.enabled)
                    if canMail {
                        Text(tr("收件人：", "To: ") + recipient)
                            .font(.footnote).textSelection(.enabled)
                    }
                    HStack {
                        if canMail {
                            Button(tr("寄送報告", "Email report")) { composing = true }
                        }
                        ShareLink(item: session.report) { Text(tr("分享報告", "Share report")) }
                    }
                }
            }
            Text(tr("測試會保留既有擷取，若由測試啟動則到時停止。每 10 秒記錄熱狀態及電量，分享前請確認內容及收件人。",
                    "An existing capture continues. Capture started by the test stops automatically. Thermal state and battery are sampled every 10 seconds. Review the report and recipient before sharing."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .onChange(of: phase, initial: true) { _, _ in offerMail() }
        .onChange(of: session.reportPending) { _, _ in offerMail() }
        .sheet(isPresented: $composing) { ReportMail(recipient: recipient, report: session.report) }
    }

    private var canMail: Bool { !recipient.isEmpty && MFMailComposeViewController.canSendMail() }

    private func offerMail() {
        guard phase == .active, session.reportPending else { return }
        session.reportPending = false
        composing = canMail
    }
}

private struct ReportMail: UIViewControllerRepresentable {
    let recipient: String
    let report: String
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([recipient])
        mail.setSubject("LiveCaptions latency test")
        mail.setMessageBody(report, isHTML: false)
        return mail
    }
    func updateUIViewController(_ mail: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            dismiss()
        }
    }
}
