import SwiftUI

/// Full-screen voice-memo recorder: timer, live waveform, local transcription preview,
/// and stop / cancel controls. Stopping lands the memo immediately with zero confirmation
/// (plan §7) and dismisses; background transcription + enrichment happen afterwards.
struct VoiceRecordingView: View {
    /// Called with the finished draft when the user stops (or the 10-minute cap is hit).
    let onComplete: (VoiceMemoDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var service = VoiceMemoCaptureService()

    @State private var levels: [Double] = Array(repeating: 0, count: barCount)
    @State private var startupErrorMessage: String?
    @State private var didStart = false

    private static let barCount = 42

    var body: some View {
        ZStack {
            MemoryTheme.background.ignoresSafeArea()

            VStack(spacing: 28) {
                header
                timerLabel
                waveform
                transcriptPreview
                Spacer(minLength: 0)
                controls
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
        }
        .task {
            guard !didStart else { return }
            didStart = true
            await startRecording()
        }
        .onChange(of: service.audioLevel) { _, newValue in
            pushLevel(newValue)
        }
        .onChange(of: service.finishedDraft) { _, draft in
            guard let draft else { return }
            service.acknowledgeFinishedDraft()
            onComplete(draft)
            dismiss()
        }
        .alert(
            "无法开始录音",
            isPresented: Binding(
                get: { startupErrorMessage != nil },
                set: { if !$0 { startupErrorMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { dismiss() }
        } message: {
            Text(startupErrorMessage ?? "")
        }
    }

    private var header: some View {
        HStack {
            Label("语音速记", systemImage: "waveform")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            recordingIndicator
        }
    }

    private var recordingIndicator: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(service.isRecording ? Color.red : Color.gray)
                .frame(width: 10, height: 10)
                .opacity(service.isRecording ? 1 : 0.4)
            Text(service.isRecording ? "录音中" : "已停止")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var timerLabel: some View {
        VStack(spacing: 4) {
            Text(timeString(service.elapsedTime))
                .font(.system(size: 52, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
            Text("上限 10 分钟，到点自动保存")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    private var waveform: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(Color.accentColor.opacity(0.85))
                    .frame(width: 4, height: barHeight(for: levels[index]))
            }
        }
        .frame(height: 72)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.12), value: levels)
    }

    private var transcriptPreview: some View {
        ScrollView {
            Text(previewText)
                .font(.body)
                .foregroundStyle(previewIsPlaceholder ? .white.opacity(0.4) : .white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .frame(maxHeight: 180)
        .background(MemoryTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topLeading) {
            Text("实时预览（最终以云端转写为准）")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.4))
                .padding(8)
                .opacity(previewIsPlaceholder ? 0 : 1)
        }
    }

    private var controls: some View {
        HStack(spacing: 20) {
            Button(role: .cancel) {
                service.cancelRecording()
                dismiss()
            } label: {
                Text("取消")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(MemoryTheme.elevatedSurface)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            Button {
                Task { await service.stopRecording() }
            } label: {
                Label("停止", systemImage: "stop.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Color.red)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .disabled(!service.isRecording)
        }
    }

    private var previewIsPlaceholder: Bool {
        service.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var previewText: String {
        previewIsPlaceholder ? "开始说话，文字会实时显示在这里…" : service.liveTranscript
    }

    private func startRecording() async {
        do {
            try await service.startRecording()
        } catch {
            startupErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func pushLevel(_ level: Double) {
        var updated = levels
        updated.removeFirst()
        updated.append(level)
        levels = updated
    }

    private func barHeight(for level: Double) -> CGFloat {
        let minHeight: CGFloat = 4
        let maxHeight: CGFloat = 72
        return minHeight + CGFloat(level) * (maxHeight - minHeight)
    }

    private func timeString(_ interval: TimeInterval) -> String {
        let totalSeconds = Int(interval)
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
