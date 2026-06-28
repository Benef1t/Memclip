import Foundation
import UniformTypeIdentifiers

struct MemoryProcessingPipeline {
    private let enrichmentService = AIEnrichmentService()
    private let webFetcher = WebContentFetcher()
    private let videoSummaryService = VideoSummaryService()
    private let transcriptionService = OpenAIAudioTranscriptionService()
    private let repository = MemoryRepository()
    private let maxWebImageCount = 8
    private let maxWebImageBytes = 10 * 1_024 * 1_024
    private let voiceTranscriptionPromptHint =
        "这是一段用户口述的灵感或备忘语音，可能包含中英文与专有名词。请逐字转写，不要改写或总结。"

    func process(_ item: MemoryItem) async -> MemoryItem {
        var working = item
        working.status = .extracting

        if working.sourceKind == .voice {
            return await processVoiceMemo(working)
        }

        if let url = working.sourceURL {
            if VideoTranscriptService.isSupportedVideoURL(url) {
                return await videoSummaryService.process(working, mode: working.videoSummaryMode ?? .brief)
            }

            let webResult = await webFetcher.extract(from: url)
            let webText = webText(from: webResult)
            if working.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                working.rawText = webText
            } else if !webText.isEmpty {
                working.rawText += "\n\n" + webText
            }

            if let title = webResult.title, shouldReplaceTitle(working.title, for: working.sourceURL) {
                working.title = title
            }

            let imageURLs = Array(webResult.remoteImageURLs.prefix(maxWebImageCount))
            let downloadedAttachments = await downloadWebImages(from: imageURLs, for: working.id)
            working.attachments.append(contentsOf: downloadedAttachments)

            let downloadedURLValues = Set(downloadedAttachments.compactMap { $0.originalURL?.absoluteString })
            let remoteAttachments = imageURLs.filter { !downloadedURLValues.contains($0.absoluteString) }.map { imageURL in
                CaptureAttachment(
                    kind: .remoteImage,
                    filename: imageURL.lastPathComponent.isEmpty ? "remote-image" : imageURL.lastPathComponent,
                    originalURL: imageURL,
                    uniformTypeIdentifier: nil
                )
            }
            working.attachments.append(contentsOf: remoteAttachments)
        }

        return await enrichmentService.enrich(working)
    }

    /// Voice path: upload the recorded m4a to OpenAI for the final transcript (overwriting
    /// the local preview), then run the voice-specific enrichment. On transcription failure
    /// the item is left in `.failed` (待重试) with the local preview preserved. See plan §8.
    private func processVoiceMemo(_ item: MemoryItem) async -> MemoryItem {
        var working = item

        if let audioURL = working.audioAttachment?.localURL,
           FileManager.default.fileExists(atPath: audioURL.path) {
            do {
                let transcript = try await transcriptionService.transcribe(
                    audioURL: audioURL,
                    promptHint: voiceTranscriptionPromptHint
                )
                let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    working.rawText = trimmed
                }
            } catch {
                working.status = .failed
                working.insight.limitations = [voiceFailureMessage(for: error)]
                working.updatedAt = Date()
                return working
            }
        }

        return await enrichmentService.enrich(working)
    }

    /// Re-runs only the enrichment for a voice memo (after the user edits the transcript),
    /// without re-uploading the audio. See plan §9.
    func reEnrichVoiceMemo(_ item: MemoryItem) async -> MemoryItem {
        var working = item
        working.status = .extracting
        return await enrichmentService.enrich(working)
    }

    private func voiceFailureMessage(for error: Error) -> String {
        let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return String(format: String(localized: "语音转写失败：%@"), detail)
    }

    private func webText(from result: WebExtractionResult) -> String {
        var parts: [String] = []
        if let label = result.platform.label {
            parts.append("平台：\(label)")
        }
        if !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(result.text)
        }
        return parts.joined(separator: "\n\n")
    }

    private func shouldReplaceTitle(_ title: String, for url: URL?) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        if trimmed == "未命名记忆" ||
            trimmed == String(localized: "链接导入") ||
            trimmed == MemorySourceKind.url.label {
            return true
        }

        guard let host = url?.host else { return false }
        return trimmed == host
    }

    private func downloadWebImages(from urls: [URL], for itemID: UUID) async -> [CaptureAttachment] {
        var attachments: [CaptureAttachment] = []

        for (index, url) in urls.enumerated() {
            guard let image = await fetchImageData(from: url) else { continue }

            do {
                let attachment = try repository.saveAttachmentData(
                    image.data,
                    filename: filename(for: url, mimeType: image.mimeType, index: index),
                    kind: .image,
                    for: itemID,
                    uniformTypeIdentifier: uniformTypeIdentifier(for: image.mimeType, url: url),
                    originalURL: url
                )
                attachments.append(attachment)
            } catch {
                continue
            }
        }

        return attachments
    }

    private func fetchImageData(from url: URL) async -> (data: Data, mimeType: String?)? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            data.count <= maxWebImageBytes
        else {
            return nil
        }

        let mimeType = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Type")?
            .split(separator: ";")
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        guard isImageResponse(mimeType: mimeType, url: url) else {
            return nil
        }

        return (data, mimeType)
    }

    private func isImageResponse(mimeType: String?, url: URL) -> Bool {
        if mimeType?.hasPrefix("image/") == true {
            return true
        }
        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    private func filename(for url: URL, mimeType: String?, index: Int) -> String {
        let baseName = url.deletingPathExtension().lastPathComponent
        let base = baseName.isEmpty || baseName.count > 80 ? "web-image-\(index + 1)" : baseName
        let ext = preferredExtension(for: mimeType) ?? url.pathExtension.nilIfEmpty ?? "jpg"
        return "\(base).\(ext)"
    }

    private func preferredExtension(for mimeType: String?) -> String? {
        switch mimeType {
        case "image/png": return "png"
        case "image/webp": return "webp"
        case "image/heic": return "heic"
        case "image/gif": return "gif"
        case "image/jpeg", "image/jpg": return "jpg"
        default: return nil
        }
    }

    private func uniformTypeIdentifier(for mimeType: String?, url: URL) -> String? {
        switch mimeType {
        case "image/png": return UTType.png.identifier
        case "image/webp": return UTType(filenameExtension: "webp")?.identifier ?? "org.webmproject.webp"
        case "image/heic": return UTType.heic.identifier
        case "image/gif": return UTType.gif.identifier
        case "image/jpeg", "image/jpg": return UTType.jpeg.identifier
        default: return UTType(filenameExtension: url.pathExtension)?.identifier
        }
    }

}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
