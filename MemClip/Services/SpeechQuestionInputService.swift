import AVFoundation
import Combine
import Foundation
import Speech

enum SpeechQuestionInputError: LocalizedError {
    case speechUnavailable
    case speechPermissionDenied
    case microphonePermissionDenied
    case recordingUnavailable(String)
    case transcriptionUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .speechUnavailable:
            "当前设备无法使用语音识别。"
        case .speechPermissionDenied:
            "请在系统设置中允许 MemClip 使用语音识别。"
        case .microphonePermissionDenied:
            "请在系统设置中允许 MemClip 使用麦克风。"
        case .recordingUnavailable(let message), .transcriptionUnavailable(let message):
            message
        }
    }
}

struct VoiceQuestionDraft: Hashable {
    var text: String
    var inputMode: FollowUpInputMode
    var transcriptSource: FollowUpTranscriptSource
    var transcriptConfidence: Double?
    var temporaryAudioURL: URL?
    var shouldUseCloudFallback: Bool
}

struct SpeechRecognitionQuality: Hashable {
    var averageConfidence: Double?
    var lowConfidenceRatio: Double
    var isFinal: Bool
    var text: String
    var duration: TimeInterval

    var shouldUseCloudFallback: Bool {
        let meaningfulText = text
            .replacingOccurrences(of: "嗯", with: "")
            .replacingOccurrences(of: "啊", with: "")
            .replacingOccurrences(of: "呃", with: "")
            .replacingOccurrences(of: "额", with: "")
            .replacingOccurrences(of: "那个", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if meaningfulText.count < 2 {
            return duration > 1.2
        }

        if duration >= 3.0, meaningfulText.count < 4 {
            return true
        }

        guard let averageConfidence else {
            return !isFinal && duration >= 4.0
        }

        if averageConfidence < 0.55 {
            return true
        }

        if averageConfidence < 0.72, lowConfidenceRatio > 0.45 {
            return true
        }

        return !isFinal && averageConfidence < 0.68 && duration >= 4.0
    }

    static func evaluate(result: SFSpeechRecognitionResult?, fallbackText: String, duration: TimeInterval) -> SpeechRecognitionQuality {
        let transcription = result?.bestTranscription
        let text = transcription?.formattedString ?? fallbackText
        let segments = transcription?.segments ?? []
        let confidences = segments
            .map { Double($0.confidence) }
            .filter { $0 > 0 }
        let average = confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count)
        let lowConfidenceCount = confidences.filter { $0 < 0.55 }.count
        let ratio = confidences.isEmpty ? 0 : Double(lowConfidenceCount) / Double(confidences.count)

        return SpeechRecognitionQuality(
            averageConfidence: average,
            lowConfidenceRatio: ratio,
            isFinal: result?.isFinal ?? false,
            text: text,
            duration: duration
        )
    }
}

final class SpeechQuestionInputService: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var liveTranscript = ""
    @Published var errorMessage: String?

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh_CN"))
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var latestRecognitionResult: SFSpeechRecognitionResult?
    private var recordingStartedAt: Date?
    private var temporaryAudioURL: URL?

    @MainActor
    func startRecording() async throws {
        guard !isRecording else { return }
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            throw SpeechQuestionInputError.speechUnavailable
        }

        try await requestPermissions()
        try prepareAudioSession()

        let audioURL = try makeTemporaryAudioURL()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        let audioFile = try AVAudioFile(forWriting: audioURL, settings: format.settings)

        recognitionRequest = request
        latestRecognitionResult = nil
        temporaryAudioURL = audioURL
        liveTranscript = ""
        errorMessage = nil

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            request.append(buffer)
            try? audioFile.write(from: buffer)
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
            cleanupRecording(keepAudio: false)
            throw SpeechQuestionInputError.recordingUnavailable(error.localizedDescription)
        }
    }

    @MainActor
    func stopRecording() async -> VoiceQuestionDraft? {
        guard isRecording || temporaryAudioURL != nil else { return nil }

        let duration = recordingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        let audioURL = temporaryAudioURL

        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        try? await Task.sleep(nanoseconds: 700_000_000)

        let quality = SpeechRecognitionQuality.evaluate(
            result: latestRecognitionResult,
            fallbackText: liveTranscript,
            duration: duration
        )
        let text = quality.text.trimmingCharacters(in: .whitespacesAndNewlines)

        cleanupRecognitionTask()

        return VoiceQuestionDraft(
            text: text,
            inputMode: .voice,
            transcriptSource: .appleSpeech,
            transcriptConfidence: quality.averageConfidence,
            temporaryAudioURL: audioURL,
            shouldUseCloudFallback: quality.shouldUseCloudFallback
        )
    }

    @MainActor
    func cancelRecording() {
        cleanupRecording(keepAudio: false)
    }

    @MainActor
    func discardTemporaryAudio(at url: URL? = nil) {
        let targetURL = url ?? temporaryAudioURL
        if let targetURL {
            try? FileManager.default.removeItem(at: targetURL)
        }
        if targetURL == temporaryAudioURL {
            temporaryAudioURL = nil
        }
    }

    @MainActor
    private func handleRecognition(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            latestRecognitionResult = result
            liveTranscript = result.bestTranscription.formattedString
        }

        if let error, isRecording {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func requestPermissions() async throws {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            throw SpeechQuestionInputError.speechPermissionDenied
        }

        let microphoneAllowed = await requestMicrophonePermission()
        guard microphoneAllowed else {
            throw SpeechQuestionInputError.microphonePermissionDenied
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { allowed in
                continuation.resume(returning: allowed)
            }
        }
    }

    @MainActor
    private func prepareAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func makeTemporaryAudioURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MemClipVoiceFollowUps", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(UUID().uuidString).wav")
    }

    @MainActor
    private func cleanupRecording(keepAudio: Bool) {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        cleanupRecognitionTask()
        isRecording = false
        liveTranscript = ""
        latestRecognitionResult = nil
        recordingStartedAt = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        if !keepAudio {
            discardTemporaryAudio()
        }
    }

    @MainActor
    private func cleanupRecognitionTask() {
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        recordingStartedAt = nil
    }
}

enum OpenAIAudioTranscriptionError: LocalizedError {
    case missingAPIKey
    case fileTooLarge
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "请先在 AI 设置中填写 OpenAI API Key。"
        case .fileTooLarge:
            "录音文件超过 OpenAI 转写接口的 25 MB 限制。"
        case .invalidResponse(let message):
            message
        }
    }
}

struct OpenAIAudioTranscriptionService {
    private let endpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    private let model = "gpt-4o-mini-transcribe"
    private let maxUploadBytes = 25 * 1_024 * 1_024

    /// Default prompt hint biases the model toward verbatim transcription. Callers
    /// (e.g. voice memos) may pass their own hint.
    nonisolated static let defaultPromptHint = "这是一段用户对当前记忆内容进行追问的语音，可能包含中英文技术词汇。请只转写原话。"

    func transcribe(audioURL: URL, promptHint: String = OpenAIAudioTranscriptionService.defaultPromptHint) async throws -> String {
        let audioData = try Data(contentsOf: audioURL)
        guard audioData.count <= maxUploadBytes else {
            throw OpenAIAudioTranscriptionError.fileTooLarge
        }

        let configuration = await MainActor.run {
            AIProviderSettingsStore.currentConfiguration()
        }
        let apiKey = configuration.voiceTranscriptionKey()
        guard !apiKey.isEmpty else {
            throw OpenAIAudioTranscriptionError.missingAPIKey
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = multipartBody(
            boundary: boundary,
            audioData: audioData,
            filename: audioURL.lastPathComponent,
            mimeType: Self.mimeType(forPathExtension: audioURL.pathExtension),
            promptHint: promptHint
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw OpenAIAudioTranscriptionError.invalidResponse("语音转写响应无效：服务器没有返回 HTTP 响应。")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw OpenAIAudioTranscriptionError.invalidResponse(apiFailureMessage(statusCode: httpResponse.statusCode, data: data))
        }

        let text = transcriptionText(from: data).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw OpenAIAudioTranscriptionError.invalidResponse("语音转写响应中没有可用文本。")
        }
        return text
    }

    private func multipartBody(
        boundary: String,
        audioData: Data,
        filename: String,
        mimeType: String,
        promptHint: String
    ) -> Data {
        var body = Data()
        appendFormField(name: "model", value: model, boundary: boundary, to: &body)
        appendFormField(name: "response_format", value: "text", boundary: boundary, to: &body)
        appendFormField(
            name: "prompt",
            value: promptHint,
            boundary: boundary,
            to: &body
        )
        appendFileField(
            name: "file",
            filename: filename.isEmpty ? "audio.wav" : filename,
            mimeType: mimeType,
            data: audioData,
            boundary: boundary,
            to: &body
        )
        appendString("--\(boundary)--\r\n", to: &body)
        return body
    }

    private static func mimeType(forPathExtension pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "m4a", "mp4", "aac": return "audio/m4a"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "caf": return "audio/x-caf"
        default: return "audio/wav"
        }
    }

    private func appendFormField(name: String, value: String, boundary: String, to body: inout Data) {
        appendString("--\(boundary)\r\n", to: &body)
        appendString("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n", to: &body)
        appendString("\(value)\r\n", to: &body)
    }

    private func appendFileField(name: String, filename: String, mimeType: String, data: Data, boundary: String, to body: inout Data) {
        appendString("--\(boundary)\r\n", to: &body)
        appendString("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n", to: &body)
        appendString("Content-Type: \(mimeType)\r\n\r\n", to: &body)
        body.append(data)
        appendString("\r\n", to: &body)
    }

    private func appendString(_ string: String, to body: inout Data) {
        body.append(Data(string.utf8))
    }

    private func transcriptionText(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = object["text"] as? String {
            return text
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func apiFailureMessage(statusCode: Int, data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = object["error"] as? [String: Any],
           let message = error["message"] as? String,
           !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "语音转写请求失败（HTTP \(statusCode)）：\(message)"
        }

        let raw = String(String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(240) ?? "")
        return raw.isEmpty ? "语音转写请求失败（HTTP \(statusCode)）。" : "语音转写请求失败（HTTP \(statusCode)）：\(raw)"
    }
}
