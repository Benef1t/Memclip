import AVFoundation
import Combine
import SwiftUI

/// Collapsible section shown on a voice memo's detail page: the (editable) transcript,
/// an audio player for the original recording, and re-organise / retry controls.
/// The cleaned-up version (title/summary/markdown/tags) stays pinned above this section.
/// See voice-memo plan §9.
struct VoiceMemoSection: View {
    let item: MemoryItem
    var onUpdateTranscript: ((MemoryItem.ID, String) -> Void)?
    var onReEnrich: ((MemoryItem.ID) -> Void)?
    var onRetry: ((MemoryItem.ID) -> Void)?

    @State private var transcriptDraft: String
    @State private var isExpanded = false

    init(
        item: MemoryItem,
        onUpdateTranscript: ((MemoryItem.ID, String) -> Void)? = nil,
        onReEnrich: ((MemoryItem.ID) -> Void)? = nil,
        onRetry: ((MemoryItem.ID) -> Void)? = nil
    ) {
        self.item = item
        self.onUpdateTranscript = onUpdateTranscript
        self.onReEnrich = onReEnrich
        self.onRetry = onRetry
        _transcriptDraft = State(initialValue: item.rawText)
    }

    private var hasUnsavedEdits: Bool {
        transcriptDraft != item.rawText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if item.status == .failed {
                retryBanner
            }

            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 16) {
                    transcriptEditor
                    actionButtons
                    audioPlayer
                }
                .padding(.top, 12)
            } label: {
                Label("转写原文与录音", systemImage: "waveform")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            .tint(.white)
        }
        .padding(18)
        .background(MemoryTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onChange(of: item.rawText) { _, newValue in
            // Resync when the cloud transcript overwrites the local preview (after the
            // background定稿 or a retry). Background updates only land while this section
            // is hidden behind the processing view, so in-progress edits aren't clobbered.
            transcriptDraft = newValue
        }
    }

    private var retryBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("云端转写未完成，当前为本地预览版", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)

            Button {
                onRetry?(item.id)
            } label: {
                Label("重试", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.orange.opacity(0.2))
                    .foregroundStyle(.orange)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var transcriptEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("转写原文")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.5))

            TextEditor(text: $transcriptDraft)
                .frame(minHeight: 120, maxHeight: 260)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(MemoryTheme.elevatedSurface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(.white)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                onUpdateTranscript?(item.id, transcriptDraft)
            } label: {
                Text("保存原文")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .disabled(!hasUnsavedEdits)

            Button {
                if hasUnsavedEdits {
                    onUpdateTranscript?(item.id, transcriptDraft)
                }
                onReEnrich?(item.id)
            } label: {
                Label("重新整理", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var audioPlayer: some View {
        if let url = item.audioAttachment?.localURL,
           FileManager.default.fileExists(atPath: url.path) {
            VoiceAudioPlayerView(url: url)
        } else if item.isVoiceAudioLocalOnly {
            Label("原音频仅在本机（未同步到此设备）", systemImage: "icloud.slash")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
        }
    }
}

/// Minimal AVAudioPlayer-backed player with play/pause and a draggable progress slider.
struct VoiceAudioPlayerView: View {
    let url: URL

    @StateObject private var controller = AudioPlayerController()

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(.white)
                }

                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { controller.currentTime },
                            set: { controller.seek(to: $0) }
                        ),
                        in: 0...max(controller.duration, 0.01)
                    )
                    .tint(.accentColor)

                    HStack {
                        Text(timeString(controller.currentTime))
                        Spacer()
                        Text(timeString(controller.duration))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .padding(12)
        .background(MemoryTheme.elevatedSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { controller.load(url: url) }
        .onDisappear { controller.stop() }
    }

    private func timeString(_ interval: TimeInterval) -> String {
        guard interval.isFinite else { return "00:00" }
        let total = Int(interval)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

@MainActor
final class AudioPlayerController: NSObject, ObservableObject {
    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0

    private var player: AVAudioPlayer?
    private var displayTimer: Timer?
    private var loadedURL: URL?

    func load(url: URL) {
        guard loadedURL != url else { return }
        loadedURL = url
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            self.player = player
            duration = player.duration
            currentTime = 0
        } catch {
            player = nil
            duration = 0
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            stopTimer()
        } else {
            configurePlaybackSession()
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(0, time), player.duration)
        currentTime = player.currentTime
    }

    func stop() {
        player?.stop()
        isPlaying = false
        stopTimer()
        player?.currentTime = 0
        currentTime = 0
    }

    private func configurePlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        displayTimer = timer
    }

    private func stopTimer() {
        displayTimer?.invalidate()
        displayTimer = nil
    }
}

extension AudioPlayerController: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.currentTime = 0
            self.stopTimer()
        }
    }
}
