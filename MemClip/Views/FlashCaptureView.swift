import SwiftUI

struct FlashCaptureView: View {
    @ObservedObject var store: MemoryStore
    @State private var text = ""
    @State private var urlString = ""
    @State private var selectedVideoSummaryMode: VideoSummaryMode = .brief

    @ViewBuilder
    var body: some View {
        if #available(iOS 26.0, *) {
            liquidGlassBody
        } else {
            legacyBody
        }
    }

    @available(iOS 26.0, *)
    private var liquidGlassBody: some View {
        GlassEffectContainer(spacing: 12) {
            captureContent
                .padding(14)
                .glassEffect(
                    .regular.tint(Color.accentColor.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
        }
    }

    private var legacyBody: some View {
        captureContent
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.quaternary)
            }
    }

    private var captureContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("一键 MemClip", systemImage: "bolt.fill")
                    .font(.headline)
                Spacer()
                if store.isProcessing {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            TextEditor(text: $text)
                .frame(minHeight: 88, maxHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("粘贴微博正文、网页摘录、待办或任意想保存的内容")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }

            HStack(spacing: 8) {
                TextField("可选链接，支持有字幕视频", text: $urlString)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)

                saveButton
            }

            if let platformLabel = detectedVideoPlatformLabel {
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(platformLabel) 字幕视频", systemImage: "captions.bubble")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)

                    Picker("视频总结模式", selection: $selectedVideoSummaryMode) {
                        ForEach(VideoSummaryMode.allCases) { mode in
                            Label(mode.label, systemImage: mode.systemImage)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
    }

    @ViewBuilder
    private var saveButton: some View {
        let button = Button {
            Task {
                await store.captureFlash(
                    text: text,
                    urlString: urlString,
                    videoSummaryMode: detectedVideoPlatformLabel == nil ? nil : selectedVideoSummaryMode
                )
                text = ""
                urlString = ""
                selectedVideoSummaryMode = .brief
            }
        } label: {
            Label("保存", systemImage: "tray.and.arrow.down.fill")
        }
        .disabled(!canSave)

        if #available(iOS 26.0, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }

    private var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var detectedVideoPlatformLabel: String? {
        guard let url = normalizedURL(from: urlString) else { return nil }
        return VideoTranscriptService.platformLabel(for: url)
    }

    private func normalizedURL(from value: String) -> URL? {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return URL(string: clean).flatMap { $0.scheme == nil ? URL(string: "https://\(clean)") : $0 }
    }
}
