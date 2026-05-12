import SwiftUI

struct MemoryFollowUpSheet: View {
    let item: MemoryItem
    let onSubmit: (MemoryFollowUpRequest) async throws -> MemoryFollowUp
    let onRemove: (MemoryFollowUp.ID) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var speechInput = SpeechQuestionInputService()
    @State private var entries: [FollowUpEntry]
    @State private var questionText = ""
    @State private var isSubmitting = false
    @State private var isTranscribing = false
    @State private var errorMessage: String?
    @FocusState private var isTextFieldFocused: Bool

    private let transcriptionService = OpenAIAudioTranscriptionService()

    init(
        item: MemoryItem,
        onSubmit: @escaping (MemoryFollowUpRequest) async throws -> MemoryFollowUp,
        onRemove: @escaping (MemoryFollowUp.ID) -> Void
    ) {
        self.item = item
        self.onSubmit = onSubmit
        self.onRemove = onRemove
        _entries = State(initialValue: item.followUps.map { FollowUpEntry(followUp: $0, isSaved: true) })
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MemoryTheme.panel.ignoresSafeArea()

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            memoryHeader

                            if entries.isEmpty {
                                Text("还没有问答记录")
                                    .font(.callout)
                                    .foregroundStyle(Color.white.opacity(0.48))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 24)
                            } else {
                                ForEach(entries) { entry in
                                    followUpRow(entry)
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 22)
                        .padding(.bottom, 18)
                    }
                    .scrollDismissesKeyboard(.interactively)

                    inputBar
                }
            }
            .navigationTitle("问一问")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear {
            Task { @MainActor in
                speechInput.cancelRecording()
                speechInput.discardTemporaryAudio()
            }
        }
    }

    private var memoryHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)

            Text(item.insight.summary.isEmpty ? item.normalizedText : item.insight.summary)
                .font(.subheadline)
                .foregroundStyle(Color.white.opacity(0.58))
                .lineLimit(3)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MemoryTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var inputBar: some View {
        VStack(spacing: 10) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if speechInput.isRecording {
                Text(speechInput.liveTranscript.isEmpty ? "正在听..." : speechInput.liveTranscript)
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.58))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if isTranscribing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在识别...")
                        .font(.footnote)
                }
                .foregroundStyle(Color.white.opacity(0.58))
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if isSubmitting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在回答...")
                        .font(.footnote)
                }
                .foregroundStyle(Color.white.opacity(0.58))
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            questionInputControls
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private var questionInputControls: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                questionInputControlsContent
            }
        } else {
            questionInputControlsContent
        }
    }

    private var questionInputControlsContent: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button {
                toggleRecording()
            } label: {
                Image(systemName: speechInput.isRecording ? "stop.fill" : "mic.fill")
                    .memClipGlassCircle(
                        size: 42,
                        font: .system(size: 17, weight: .semibold),
                        tint: speechInput.isRecording ? Color.red.opacity(0.28) : Color.white.opacity(0.08),
                        fallbackStyle: AnyShapeStyle(speechInput.isRecording ? Color.red.opacity(0.92) : Color.white.opacity(0.10))
                    )
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting || isTranscribing)

            questionTextField

            Button {
                submitTypedQuestion()
            } label: {
                Image(systemName: "arrow.up")
                    .foregroundStyle(canSubmitTypedQuestion ? Color.white : Color.white.opacity(0.36))
                    .memClipGlassCircle(
                        size: 42,
                        font: .system(size: 17, weight: .bold),
                        tint: canSubmitTypedQuestion ? Color.accentColor.opacity(0.24) : Color.white.opacity(0.05),
                        fallbackStyle: AnyShapeStyle(canSubmitTypedQuestion ? Color.accentColor : Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canSubmitTypedQuestion)
        }
    }

    private var questionTextField: some View {
        TextField("问一问这条记忆", text: $questionText, axis: .vertical)
            .lineLimit(1...4)
            .focused($isTextFieldFocused)
            .textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .memClipGlassRounded(
                cornerRadius: 8,
                tint: Color.white.opacity(0.08),
                fallbackStyle: AnyShapeStyle(Color.white.opacity(0.09))
            )
            .disabled(speechInput.isRecording || isSubmitting || isTranscribing)
    }

    private func followUpRow(_ entry: FollowUpEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.followUp.question)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)

                Text(Self.dateFormatter.string(from: entry.followUp.createdAt))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.42))
            }

            Text(entry.followUp.answer)
                .font(.body)
                .foregroundStyle(Color.white.opacity(0.82))
                .lineSpacing(5)
                .textSelection(.enabled)

            if entry.isSaved {
                Button(role: .destructive) {
                    remove(entry)
                } label: {
                    Label("不保存追问至当前记忆", systemImage: "minus.circle")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.white.opacity(0.62))
                .padding(.top, 2)
            } else {
                Label("已从当前记忆移除", systemImage: "checkmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.42))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MemoryTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var canSubmitTypedQuestion: Bool {
        !questionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !speechInput.isRecording &&
        !isSubmitting &&
        !isTranscribing
    }

    private func toggleRecording() {
        Task { @MainActor in
            if speechInput.isRecording {
                await finishVoiceQuestion()
            } else {
                do {
                    errorMessage = nil
                    isTextFieldFocused = false
                    try await speechInput.startRecording()
                } catch {
                    errorMessage = displayMessage(for: error)
                }
            }
        }
    }

    private func submitTypedQuestion() {
        let cleanQuestion = questionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuestion.isEmpty else { return }
        Task { @MainActor in
            await submit(
                MemoryFollowUpRequest(
                    question: cleanQuestion,
                    inputMode: .text,
                    transcriptSource: .manual
                )
            )
        }
    }

    @MainActor
    private func finishVoiceQuestion() async {
        isTranscribing = true
        defer { isTranscribing = false }

        guard let draft = await speechInput.stopRecording() else { return }
        defer {
            speechInput.discardTemporaryAudio(at: draft.temporaryAudioURL)
        }

        var question = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var source = draft.transcriptSource
        var confidence = draft.transcriptConfidence

        if draft.shouldUseCloudFallback, let audioURL = draft.temporaryAudioURL {
            do {
                question = try await transcriptionService.transcribe(audioURL: audioURL)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                source = .openAITranscription
                confidence = nil
            } catch {
                if question.isEmpty {
                    errorMessage = displayMessage(for: error)
                    return
                }
            }
        }

        guard !question.isEmpty else {
            errorMessage = "没有识别到可用内容。"
            return
        }

        questionText = question
        await submit(
            MemoryFollowUpRequest(
                question: question,
                inputMode: draft.inputMode,
                transcriptSource: source,
                transcriptConfidence: confidence
            )
        )
    }

    @MainActor
    private func submit(_ request: MemoryFollowUpRequest) async {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            let followUp = try await onSubmit(request)
            entries.append(FollowUpEntry(followUp: followUp, isSaved: true))
            questionText = ""
        } catch {
            errorMessage = displayMessage(for: error)
        }
    }

    private func remove(_ entry: FollowUpEntry) {
        onRemove(entry.followUp.id)
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index].isSaved = false
        }
    }

    private func displayMessage(for error: Error) -> String {
        if let localizedError = error as? LocalizedError,
           let message = localizedError.errorDescription {
            return message
        }
        return error.localizedDescription
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

private struct FollowUpEntry: Identifiable, Hashable {
    var followUp: MemoryFollowUp
    var isSaved: Bool

    var id: MemoryFollowUp.ID {
        followUp.id
    }
}
