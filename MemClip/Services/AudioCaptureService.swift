import AVFoundation
import Combine
import Foundation
import Speech

/// Shared low-level audio capture core: microphone + speech-recognition permissions,
/// the `AVAudioEngine` tap, live (local) transcription, recorded-file management, and
/// level metering. Higher-level services layer their own post-processing on top.
///
/// Per the voice-memo plan (§11, step 2) this is the common kernel extracted from the
/// original recording logic. `VoiceMemoCaptureService` already consumes it; the Q&A
/// `SpeechQuestionInputService` migration onto this core is a separately-verifiable
/// follow-up (it must be compiled and smoke-tested first).
@MainActor
final class AudioCaptureService: NSObject, ObservableObject {
    enum RecordingFormat {
        /// Linear PCM in a `.wav` container (input hardware format passthrough).
        case wav
        /// AAC in an `.m4a` container (~0.5 MB/min), suitable for upload.
        case m4aAAC
    }

    @Published private(set) var isRecording = false
    @Published private(set) var liveTranscript = ""
    /// Normalised microphone level (0...1) for waveform UIs.
    @Published private(set) var audioLevel: Double = 0
    @Published var errorMessage: String?

    private(set) var latestRecognitionResult: SFSpeechRecognitionResult?
    private(set) var recordingStartedAt: Date?
    private(set) var temporaryAudioURL: URL?

    var elapsedTime: TimeInterval {
        recordingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
    }

    private let speechRecognizer: SFSpeechRecognizer?
    private let recordingFormat: RecordingFormat
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var audioFile: AVAudioFile?

    init(
        locale: Locale = Locale(identifier: "zh_CN"),
        recordingFormat: RecordingFormat = .m4aAAC
    ) {
        self.speechRecognizer = SFSpeechRecognizer(locale: locale)
        self.recordingFormat = recordingFormat
        super.init()
    }

    /// Starts the engine and recognition. Returns the temporary recording file URL.
    @discardableResult
    func startRecording() async throws -> URL {
        guard !isRecording else {
            if let temporaryAudioURL { return temporaryAudioURL }
            throw AudioCaptureError.recordingUnavailable("已经在录音中。")
        }
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            throw AudioCaptureError.speechUnavailable
        }

        try await requestPermissions()
        try prepareAudioSession()

        let audioURL = try makeTemporaryAudioURL()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        let file = try AVAudioFile(forWriting: audioURL, settings: fileSettings(for: format))

        recognitionRequest = request
        audioFile = file
        temporaryAudioURL = audioURL
        latestRecognitionResult = nil
        liveTranscript = ""
        audioLevel = 0
        errorMessage = nil

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            try? file.write(from: buffer)
            let level = Self.normalizedLevel(from: buffer)
            Task { @MainActor in
                self?.audioLevel = level
            }
        }

        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                self?.handleRecognition(result: result, error: error)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            recordingStartedAt = Date()
            isRecording = true
        } catch {
            cancel(keepAudio: false)
            throw AudioCaptureError.recordingUnavailable(error.localizedDescription)
        }

        return audioURL
    }

    /// Stops the engine and audio capture but leaves the recognition task running briefly
    /// so callers can read a final `liveTranscript` / `latestRecognitionResult`.
    /// Returns the recorded file URL and the elapsed duration.
    @discardableResult
    func stopEngine() -> (url: URL?, duration: TimeInterval) {
        let duration = elapsedTime
        let url = temporaryAudioURL

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        audioFile = nil
        isRecording = false
        audioLevel = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        return (url, duration)
    }

    /// Tears down the recognition task. Call after reading the final transcript.
    func finalizeRecognitionTask() {
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        recordingStartedAt = nil
    }

    /// Full teardown. Deletes the temporary recording unless `keepAudio` is true.
    func cancel(keepAudio: Bool) {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        finalizeRecognitionTask()
        audioFile = nil
        isRecording = false
        liveTranscript = ""
        latestRecognitionResult = nil
        audioLevel = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        if !keepAudio {
            discardTemporaryAudio(at: temporaryAudioURL)
        }
    }

    func discardTemporaryAudio(at url: URL?) {
        let targetURL = url ?? temporaryAudioURL
        if let targetURL {
            try? FileManager.default.removeItem(at: targetURL)
        }
        if targetURL == temporaryAudioURL {
            temporaryAudioURL = nil
        }
    }

    // MARK: - Internals

    private func handleRecognition(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            latestRecognitionResult = result
            liveTranscript = result.bestTranscription.formattedString
        }
        if let error, isRecording {
            errorMessage = error.localizedDescription
        }
    }

    private func requestPermissions() async throws {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            throw AudioCaptureError.speechPermissionDenied
        }

        let microphoneAllowed = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { allowed in
                continuation.resume(returning: allowed)
            }
        }
        guard microphoneAllowed else {
            throw AudioCaptureError.microphonePermissionDenied
        }
    }

    private func prepareAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func fileSettings(for format: AVAudioFormat) -> [String: Any] {
        switch recordingFormat {
        case .wav:
            return format.settings
        case .m4aAAC:
            // Reuse the tap's PCM channel/sample layout and only swap the codec so that
            // `write(from:)` keeps receiving buffers in a compatible processing format.
            var settings = format.settings
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            return settings
        }
    }

    private func makeTemporaryAudioURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MemClipAudioCaptures", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = recordingFormat == .wav ? "wav" : "m4a"
        return directory.appendingPathComponent("\(UUID().uuidString).\(ext)")
    }

    private static func normalizedLevel(from buffer: AVAudioPCMBuffer) -> Double {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }

        let samples = channelData[0]
        var sumOfSquares: Float = 0
        for index in 0..<frameLength {
            let sample = samples[index]
            sumOfSquares += sample * sample
        }
        let rms = sqrt(sumOfSquares / Float(frameLength))
        let decibels = 20 * log10(max(rms, 0.000_001))
        let clamped = max(-60, min(0, decibels))
        return Double((clamped + 60) / 60)
    }
}

enum AudioCaptureError: LocalizedError {
    case speechUnavailable
    case speechPermissionDenied
    case microphonePermissionDenied
    case recordingUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .speechUnavailable:
            "当前设备无法使用语音识别。"
        case .speechPermissionDenied:
            "请在系统设置中允许 MemClip 使用语音识别。"
        case .microphonePermissionDenied:
            "请在系统设置中允许 MemClip 使用麦克风。"
        case .recordingUnavailable(let message):
            message
        }
    }
}
