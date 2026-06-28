import Combine
import Foundation

/// Snapshot produced when a recording stops. The local preview text is only a
/// placeholder so the user can leave immediately; the OpenAI cloud transcription
/// happens later in the processing pipeline and overwrites `rawText`.
struct VoiceMemoDraft: Hashable {
    var localPreviewText: String
    var audioURL: URL
    var duration: TimeInterval
    var reachedMaxDuration: Bool
}

/// Drives voice-memo recording (timer, 10-minute cap, finish funnel) on top of the
/// shared `AudioCaptureService` core. Mirrors the core's recording state so the view
/// observes a single object.
@MainActor
final class VoiceMemoCaptureService: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var liveTranscript = ""
    @Published private(set) var elapsedTime: TimeInterval = 0
    @Published private(set) var audioLevel: Double = 0
    /// Set when a recording finishes (manual stop or 10-minute auto-stop). The view
    /// observes this to ingest the draft and dismiss. Single funnel for both paths.
    @Published private(set) var finishedDraft: VoiceMemoDraft?
    @Published var errorMessage: String?

    /// 10-minute soft cap (plan §10): keeps recordings well under OpenAI's 25 MB
    /// transcription limit (m4a ≈ 0.5 MB/min) and avoids runaway storage use.
    static let maxDuration: TimeInterval = 10 * 60

    private let capture = AudioCaptureService(recordingFormat: .m4aAAC)
    private var tickTimer: Timer?

    init() {
        // Mirror the core's published recording state onto this wrapper.
        capture.$isRecording.assign(to: &$isRecording)
        capture.$liveTranscript.assign(to: &$liveTranscript)
        capture.$audioLevel.assign(to: &$audioLevel)
        capture.$errorMessage.assign(to: &$errorMessage)
    }

    func startRecording() async throws {
        guard !capture.isRecording else { return }
        _ = try await capture.startRecording()
        elapsedTime = 0
        finishedDraft = nil
        startTicking()
    }

    /// Manual stop. Produces a draft and publishes it via `finishedDraft`.
    func stopRecording() async {
        await finish(reachedMax: false)
    }

    func cancelRecording() {
        stopTicking()
        capture.cancel(keepAudio: false)
        finishedDraft = nil
        elapsedTime = 0
    }

    /// Deletes the temporary recording file once the caller has copied it elsewhere.
    func discardTemporaryAudio(at url: URL) {
        capture.discardTemporaryAudio(at: url)
    }

    func acknowledgeFinishedDraft() {
        finishedDraft = nil
    }

    private func finish(reachedMax: Bool) async {
        guard capture.isRecording || capture.temporaryAudioURL != nil else { return }

        stopTicking()
        let result = capture.stopEngine()

        // Allow the recognizer to flush a final partial transcript for the preview.
        try? await Task.sleep(nanoseconds: 500_000_000)

        let previewText = capture.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        capture.finalizeRecognitionTask()

        guard let audioURL = result.url else { return }
        finishedDraft = VoiceMemoDraft(
            localPreviewText: previewText,
            audioURL: audioURL,
            duration: result.duration,
            reachedMaxDuration: reachedMax
        )
    }

    private func startTicking() {
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func tick() {
        guard capture.isRecording else { return }
        elapsedTime = capture.elapsedTime
        if elapsedTime >= Self.maxDuration {
            stopTicking()
            Task { [weak self] in await self?.finish(reachedMax: true) }
        }
    }
}
