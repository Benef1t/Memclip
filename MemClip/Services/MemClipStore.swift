import Combine
import Foundation
import UniformTypeIdentifiers

nonisolated struct ImportedPhotoPayload {
    var data: Data
    var filename: String
    var uniformTypeIdentifier: String?
}

nonisolated private struct PhotoAttachmentImportResult {
    var attachments: [CaptureAttachment]
    var failureMessages: [String]
}

enum MemoryStoreDefaultsKey {
    static let cloudKitSyncEnabled = "MemClip.CloudKitSyncEnabled"
}

private actor MemoryRepositoryWorker {
    private let repository = MemoryRepository()

    func loadItems() -> [MemoryItem] {
        repository.loadItems()
    }

    func saveItems(_ items: [MemoryItem]) {
        repository.saveItems(items)
    }

    func copyAttachment(from url: URL, for itemID: UUID, preferredKind: AttachmentKind) throws -> CaptureAttachment {
        try repository.copyAttachment(from: url, for: itemID, preferredKind: preferredKind)
    }

    func readTextAttachment(at url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    func savePhotoAttachments(_ photoPayloads: [ImportedPhotoPayload], for itemID: UUID) -> PhotoAttachmentImportResult {
        var attachments: [CaptureAttachment] = []
        var failureMessages: [String] = []

        for photoPayload in photoPayloads {
            do {
                let attachment = try repository.saveAttachmentData(
                    photoPayload.data,
                    filename: photoPayload.filename,
                    kind: .image,
                    for: itemID,
                    uniformTypeIdentifier: photoPayload.uniformTypeIdentifier
                )
                attachments.append(attachment)
            } catch {
                failureMessages.append(String(format: String(localized: "照片导入失败：%@"), error.localizedDescription))
            }
        }

        return PhotoAttachmentImportResult(attachments: attachments, failureMessages: failureMessages)
    }

    func loadPendingShares() -> [PendingSharePayload] {
        repository.loadPendingShares()
    }

    func importPendingAttachments(_ attachments: [CaptureAttachment], for itemID: UUID) -> [CaptureAttachment] {
        attachments.map { repository.importPendingAttachment($0, for: itemID) }
    }

    func deletePendingShare(id: UUID) {
        repository.deletePendingShare(id: id)
    }

    func deleteAttachments(for itemID: UUID) {
        repository.deleteAttachments(for: itemID)
    }

    func importItemsFromCloudKit(localItems: [MemoryItem]) async throws -> CloudKitImportResult {
        try await repository.importItemsFromCloudKit(localItems: localItems)
    }

    func exportItemsToCloudKit(_ items: [MemoryItem]) async throws {
        try await repository.exportItemsToCloudKit(items)
    }

    func importAppSettingsFromCloudKit() async throws -> AppSettingsCloudPayload? {
        try await repository.importAppSettingsFromCloudKit()
    }

    func exportAppSettingsToCloudKit(_ configuration: AIProviderConfiguration) async throws {
        try await repository.exportAppSettingsToCloudKit(configuration)
    }
}

@MainActor
final class MemoryStore: ObservableObject {
    @Published private(set) var items: [MemoryItem] = []
    @Published var searchText = ""
    @Published var lastQuestion: QAResponse?
    @Published var isProcessing = false
    @Published private(set) var cloudSyncStatus: CloudSyncStatus = .idle
    @Published private(set) var isCloudKitSyncEnabled: Bool =
        (UserDefaults.standard.object(forKey: MemoryStoreDefaultsKey.cloudKitSyncEnabled) as? Bool)
        ?? AppConstants.defaultCloudKitSyncEnabled

    private let repository = MemoryRepository()
    private let persistence = MemoryRepositoryWorker()
    private let pipeline = MemoryProcessingPipeline()
    private let questionAnswering = MemoryQuestionAnswering()
    private let followUpService = MemoryFollowUpService()
    private var activeProcessingTasks = 0
    private var cloudKitSyncTask: Task<Void, Never>?
    private var cloudKitImportTask: Task<Void, Never>?
    private var appSettingsCloudSyncHandler: (() -> Void)?

    var filteredItems: [MemoryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }

        if let matchedIDs = repository.searchItemIDs(matching: query) {
            let matchedIDSet = Set(matchedIDs)
            let rankByID = Dictionary(uniqueKeysWithValues: matchedIDs.enumerated().map { ($0.element, $0.offset) })
            return items
                .filter { matchedIDSet.contains($0.id) }
                .sorted { (rankByID[$0.id] ?? Int.max) < (rankByID[$1.id] ?? Int.max) }
        }

        return items.filter { $0.searchableText.localizedCaseInsensitiveContains(query) }
    }

    var availableTags: [String] {
        let activeTags = Set(items.flatMap(\.insight.tags))
        return MemoryTagTaxonomy.canonicalTags.filter { activeTags.contains($0) }
    }

    func item(withID id: MemoryItem.ID) -> MemoryItem? {
        items.first { $0.id == id }
    }

    func load() async {
        let localItems = await persistence.loadItems()
        // Merge instead of overwrite: an intent handler may have already upserted items
        // while this async disk read was in flight on the MainActor.
        items = localItems.merged(with: items)
        await ingestPendingShares(automaticallyStartProcessing: true)
        guard isCloudKitSyncEnabled else {
            cloudSyncStatus = .disabled
            return
        }
        startCloudKitImport(localItems: items)
    }

    @discardableResult
    func reloadAndIngestPendingShares(automaticallyStartProcessing: Bool = true) async -> [MemoryItem.ID] {
        let diskItems = await persistence.loadItems()
        items = diskItems.merged(with: items)
        return await ingestPendingShares(automaticallyStartProcessing: automaticallyStartProcessing)
    }

    func syncWithCloudKit() {
        guard isCloudKitSyncEnabled else {
            cloudSyncStatus = .disabled
            return
        }
        startCloudKitImport(localItems: items)
    }

    func setAppSettingsCloudSyncHandler(_ handler: @escaping () -> Void) {
        appSettingsCloudSyncHandler = handler
    }

    func setCloudKitSyncEnabled(_ enabled: Bool) {
        guard isCloudKitSyncEnabled != enabled else { return }
        isCloudKitSyncEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: MemoryStoreDefaultsKey.cloudKitSyncEnabled)

        if enabled {
            cloudSyncStatus = .idle
            startCloudKitImport(localItems: items)
        } else {
            cloudKitImportTask?.cancel()
            cloudKitSyncTask?.cancel()
            cloudSyncStatus = .disabled
        }
    }

    func exportArchiveDocument() throws -> MemClipArchiveDocument {
        let data = try repository.exportArchiveData(items: items)
        return MemClipArchiveDocument(data: data)
    }

    @discardableResult
    func importArchiveData(_ data: Data) throws -> MemClipArchiveImportResult {
        let result = try repository.importArchiveData(data, mergingWith: items)
        items = repository.loadItems()
        exportItemsToCloudKit(items, debounce: false)
        return result
    }

    func captureFlash(text: String, urlString: String, videoSummaryMode: VideoSummaryMode? = nil) async {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: cleanURL).flatMap { $0.scheme == nil ? URL(string: "https://\(cleanURL)") : $0 }
        let resolvedVideoSummaryMode = self.videoSummaryMode(for: url, preferred: videoSummaryMode)

        guard !cleanText.isEmpty || url != nil else { return }

        var item = MemoryItem(
            title: String(localized: "MemClip"),
            sourceKind: url == nil ? .text : .url,
            captureQuality: url == nil ? .textOnly : .extractedWebContent,
            sourceURL: url,
            rawText: cleanText,
            videoSummaryMode: resolvedVideoSummaryMode
        )

        beginProcessingTask()
        defer { finishProcessingTask() }
        item = await process(item)
        upsert(item)
    }

    // MARK: - Voice memos

    /// Lands a voice memo instantly with the local preview text + recorded audio, then
    /// kicks off background OpenAI transcription and voice enrichment (plan §8).
    func captureVoiceMemo(_ draft: VoiceMemoDraft) async {
        var item = MemoryItem(
            title: String(localized: "语音速记"),
            sourceKind: .voice,
            captureQuality: .voiceTranscript,
            rawText: draft.localPreviewText,
            status: .extracting
        )

        do {
            let attachment = try await persistence.copyAttachment(
                from: draft.audioURL,
                for: item.id,
                preferredKind: .audio
            )
            item.attachments = [attachment]
        } catch {
            item.insight.limitations.append(
                String(format: String(localized: "录音保存失败：%@"), error.localizedDescription)
            )
        }

        // The original recording lives in a temporary directory; it has been copied into
        // the item's attachment directory, so the temp file can be removed.
        try? FileManager.default.removeItem(at: draft.audioURL)

        upsert(item)
        queueProcessing(item)
    }

    /// Retries a failed voice memo: re-uploads the audio for transcription and re-enriches.
    func retryVoiceMemo(_ itemID: MemoryItem.ID) {
        guard var item = item(withID: itemID), item.sourceKind == .voice else { return }
        item.status = .extracting
        item.updatedAt = Date()
        upsert(item)
        queueProcessing(item)
    }

    /// Persists a user-edited transcript without reprocessing (plan §9).
    func updateVoiceTranscript(_ itemID: MemoryItem.ID, text: String) {
        guard var item = item(withID: itemID), item.sourceKind == .voice else { return }
        item.rawText = text
        item.updatedAt = Date()
        upsert(item)
    }

    /// Re-runs only enrichment for a voice memo (after the user edits the transcript),
    /// leaving the audio untouched (plan §9).
    func reEnrichVoiceMemo(_ itemID: MemoryItem.ID) {
        guard let item = item(withID: itemID), item.sourceKind == .voice else { return }
        var working = item
        working.status = .extracting
        working.updatedAt = Date()
        upsert(working)

        beginProcessingTask()
        Task { [weak self] in
            guard let self else { return }
            let processed = await self.pipeline.reEnrichVoiceMemo(working)
            self.upsert(processed)
            self.finishProcessingTask()
        }
    }

    @discardableResult
    func startImportFiles(_ urls: [URL]) async -> [MemoryItem.ID] {
        guard !urls.isEmpty else { return [] }
        var importedIDs: [MemoryItem.ID] = []

        for url in urls {
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            if let sharedURL = extractSharedURL(from: url) {
                importedIDs.append(startImportURL(sharedURL))
                continue
            }

            var item = MemoryItem(
                title: url.lastPathComponent,
                sourceKind: sourceKind(for: url),
                captureQuality: .originalAttachment,
                status: .awaitingConfirmation
            )

            do {
                let attachment = try await persistence.copyAttachment(
                    from: url,
                    for: item.id,
                    preferredKind: attachmentKind(for: url)
                )
                item.attachments = [attachment]

                if attachment.kind == .text, let localURL = attachment.localURL {
                    item.rawText = await persistence.readTextAttachment(at: localURL)
                }
            } catch {
                item.status = .failed
                item.insight.limitations.append(String(format: String(localized: "文件导入失败：%@"), error.localizedDescription))
            }

            upsert(item)
            importedIDs.append(item.id)
        }

        return importedIDs
    }

    @discardableResult
    func startImportURL(_ url: URL) -> MemoryItem.ID {
        startImportSharedURL(url, id: nil, sourceAppName: nil)
    }

    @discardableResult
    func startImportSharedURL(_ url: URL, id: MemoryItem.ID?, sourceAppName: String? = nil) -> MemoryItem.ID {
        let itemID = id ?? UUID()
        let item = MemoryItem(
            id: itemID,
            title: url.host ?? String(localized: "链接导入"),
            sourceKind: sourceAppName == nil ? .url : .shareExtension,
            captureQuality: .extractedWebContent,
            sourceURL: url,
            sourceAppName: sourceAppName,
            rawText: url.absoluteString,
            status: .awaitingConfirmation,
            videoSummaryMode: VideoTranscriptService.isSupportedVideoURL(url) ? .brief : nil
        )

        upsert(item)
        return item.id
    }

    func discardPendingShare(id: MemoryItem.ID) {
        Task { [persistence] in
            await persistence.deletePendingShare(id: id)
        }
    }

    @discardableResult
    func beginPhotoImport(count: Int) -> MemoryItem.ID? {
        guard count > 0 else { return nil }
        let item = MemoryItem(
            title: count > 1 ? String(localized: "照片组导入") : String(localized: "照片导入"),
            sourceKind: .image,
            captureQuality: .originalAttachment,
            status: .awaitingConfirmation
        )

        upsert(item)
        return item.id
    }

    func finishPhotoImport(_ photoPayloads: [ImportedPhotoPayload], for id: MemoryItem.ID) async {
        let result = await persistence.savePhotoAttachments(photoPayloads, for: id)

        guard var item = item(withID: id) else {
            await persistence.deleteAttachments(for: id)
            return
        }

        guard item.status == .awaitingConfirmation else { return }

        item.attachments.append(contentsOf: result.attachments)
        item.insight.limitations.append(contentsOf: result.failureMessages)
        if item.attachments.isEmpty {
            item.status = .failed
        }
        item.updatedAt = Date()

        upsert(item)
    }

    @discardableResult
    func startImportPhotos(_ photoPayloads: [ImportedPhotoPayload]) async -> [MemoryItem.ID] {
        guard let id = beginPhotoImport(count: photoPayloads.count) else { return [] }
        await finishPhotoImport(photoPayloads, for: id)
        return [id]
    }

    @discardableResult
    func ingestPendingShares(automaticallyStartProcessing: Bool = true) async -> [MemoryItem.ID] {
        let payloads = await persistence.loadPendingShares()
        guard !payloads.isEmpty else { return [] }

        var importedIDs: [MemoryItem.ID] = []
        for payload in payloads {
            let captureQuality: CaptureQuality = if payload.url != nil {
                .extractedWebContent
            } else if payload.attachments.isEmpty {
                .textOnly
            } else {
                .originalAttachment
            }

            var item = MemoryItem(
                id: payload.id,
                title: String(localized: "分享导入"),
                sourceKind: .shareExtension,
                captureQuality: captureQuality,
                sourceURL: payload.url,
                sourceAppName: payload.sourceAppName,
                rawText: payload.text,
                status: .awaitingConfirmation,
                videoSummaryMode: videoSummaryMode(for: payload.url, preferred: nil)
            )

            item.attachments = await persistence.importPendingAttachments(payload.attachments, for: item.id)

            upsert(item)
            importedIDs.append(item.id)
            await persistence.deletePendingShare(id: payload.id)
            if automaticallyStartProcessing, item.status == .awaitingConfirmation {
                confirmPendingImport(item.id)
            }
        }

        return importedIDs
    }

    func confirmPendingImport(_ id: MemoryItem.ID, videoSummaryMode: VideoSummaryMode? = nil) {
        guard var item = item(withID: id), item.status == .awaitingConfirmation else { return }
        guard !isPreparingAttachmentImport(item) else { return }
        if let videoSummaryMode {
            item.videoSummaryMode = videoSummaryMode
        } else if let url = item.sourceURL, VideoTranscriptService.isSupportedVideoURL(url), item.videoSummaryMode == nil {
            item.videoSummaryMode = .brief
        }
        item.status = .extracting
        item.updatedAt = Date()
        upsert(item)
        queueProcessing(item)
    }

    private func isPreparingAttachmentImport(_ item: MemoryItem) -> Bool {
        item.status == .awaitingConfirmation &&
            (item.sourceKind == .image || item.sourceKind == .screenshot) &&
            item.attachments.isEmpty &&
            item.insight.limitations.isEmpty
    }

    func cancelPendingImport(_ id: MemoryItem.ID) {
        guard let item = item(withID: id), item.status == .awaitingConfirmation else { return }
        delete(item)
    }

    func clearFilters() {
        searchText = ""
    }

    func ask(_ question: String) {
        let clean = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lastQuestion = questionAnswering.answer(
            question: clean,
            items: items
        )
    }

    @discardableResult
    func submitFollowUp(for itemID: MemoryItem.ID, request: MemoryFollowUpRequest) async throws -> MemoryFollowUp {
        let cleanQuestion = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuestion.isEmpty else {
            throw MemoryFollowUpError.emptyQuestion
        }
        guard let contextItem = item(withID: itemID) else {
            throw MemoryFollowUpError.itemUnavailable
        }

        let cleanRequest = MemoryFollowUpRequest(
            question: cleanQuestion,
            inputMode: request.inputMode,
            transcriptSource: request.transcriptSource,
            transcriptConfidence: request.transcriptConfidence
        )
        let followUp = try await followUpService.answer(item: contextItem, request: cleanRequest)

        guard var currentItem = item(withID: itemID) else {
            throw MemoryFollowUpError.itemUnavailable
        }
        currentItem.followUps.append(followUp)
        currentItem.updatedAt = Date()
        upsert(currentItem)

        return followUp
    }

    func removeFollowUp(_ followUpID: MemoryFollowUp.ID, from itemID: MemoryItem.ID) {
        guard var item = item(withID: itemID) else { return }
        let originalCount = item.followUps.count
        item.followUps.removeAll { $0.id == followUpID }
        guard item.followUps.count != originalCount else { return }
        item.updatedAt = Date()
        upsert(item)
    }

    func delete(_ item: MemoryItem) {
        items.removeAll { $0.id == item.id }
        Task { [persistence] in
            await persistence.deleteAttachments(for: item.id)
        }
        persistItems(items)
        exportItemsToCloudKit(items, debounce: false)
    }

    private func process(_ item: MemoryItem) async -> MemoryItem {
        await pipeline.process(item)
    }

    private func queueProcessing(_ item: MemoryItem) {
        beginProcessingTask()
        Task { [weak self] in
            await self?.processQueuedItem(item)
        }
    }

    private func processQueuedItem(_ item: MemoryItem) async {
        defer { finishProcessingTask() }
        let processedItem = await process(item)
        upsert(processedItem)
    }

    private func applyingAIPayload(_ payload: AIEnrichmentPayload, to item: MemoryItem) -> MemoryItem {
        guard payload.apiFailureMessage == nil else { return item }
        var updated = item
        if let title = payload.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            updated.title = title
        }
        updated.insight = AIInsight(
            summary: payload.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            structuredMarkdown: payload.structuredMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines),
            entities: (payload.entities ?? []).compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty },
            tags: MemoryTagTaxonomy.normalizedTags(from: payload.tags),
            limitations: (payload.limitations ?? []).compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        )
        updated.status = updated.insight.limitations.isEmpty ? .ready : .needsReview
        updated.updatedAt = Date()
        return updated
    }

    private func upsert(_ item: MemoryItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.insert(item, at: 0)
        }
        items.sort { $0.updatedAt > $1.updatedAt }
        persistItems(items)
        exportItemsToCloudKit(items)
    }

    private func persistItems(_ snapshot: [MemoryItem]) {
        Task(priority: .utility) { [persistence] in
            await persistence.saveItems(snapshot)
        }
    }

    private func startCloudKitImport(localItems: [MemoryItem]) {
        guard isCloudKitSyncEnabled else {
            cloudSyncStatus = .disabled
            return
        }
        cloudKitImportTask?.cancel()
        cloudSyncStatus = .syncing
        appSettingsCloudSyncHandler?()

        cloudKitImportTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await persistence.importItemsFromCloudKit(localItems: localItems)
                guard !Task.isCancelled else { return }
                if result.didUpdateLocalStore {
                    let merged = result.items.merged(with: items)
                    items = merged
                    persistItems(merged)
                }
                cloudSyncStatus = .synced(Date())
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                cloudSyncStatus = cloudSyncStatus(from: error)
            }
        }
    }

    private func exportItemsToCloudKit(_ snapshot: [MemoryItem], debounce: Bool = true) {
        guard isCloudKitSyncEnabled else { return }
        cloudKitSyncTask?.cancel()
        cloudSyncStatus = .syncing
        cloudKitSyncTask = Task { [weak self] in
            guard let self else { return }
            do {
                if debounce {
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
                guard !Task.isCancelled else { return }
                try await persistence.exportItemsToCloudKit(snapshot)
                guard !Task.isCancelled else { return }
                cloudSyncStatus = .synced(Date())
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                cloudSyncStatus = cloudSyncStatus(from: error)
            }
        }
    }

    private func cloudSyncStatus(from error: Error) -> CloudSyncStatus {
        if let error = error as? CloudKitSyncError {
            return .unavailable(error.localizedDescription)
        }
        return .failed(error.localizedDescription)
    }

    private func beginProcessingTask() {
        activeProcessingTasks += 1
        isProcessing = true
    }

    private func finishProcessingTask() {
        activeProcessingTasks = max(activeProcessingTasks - 1, 0)
        isProcessing = activeProcessingTasks > 0
    }

    private func videoSummaryMode(for url: URL?, preferred: VideoSummaryMode?) -> VideoSummaryMode? {
        guard let url, VideoTranscriptService.isSupportedVideoURL(url) else {
            return nil
        }
        return preferred ?? .brief
    }

    private func sourceKind(for url: URL) -> MemorySourceKind {
        if url.isWebURL { return .url }
        switch attachmentKind(for: url) {
        case .image: return .image
        case .screenshot: return .screenshot
        case .pdf, .file, .text, .webArchive: return .file
        case .remoteImage: return .url
        case .audio: return .voice
        }
    }

    private func attachmentKind(for url: URL) -> AttachmentKind {
        if url.isWebURL {
            return .webArchive
        }

        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "webp":
            return url.lastPathComponent.localizedCaseInsensitiveContains("screenshot") ? .screenshot : .image
        case "pdf":
            return .pdf
        case "txt", "md", "json", "csv":
            return .text
        default:
            return .file
        }
    }

    private func extractSharedURL(from fileURL: URL) -> URL? {
        guard !fileURL.isWebURL else { return fileURL }

        let type = try? fileURL.resourceValues(forKeys: [.contentTypeKey]).contentType
        let mayContainURL = type?.conforms(to: .url) == true ||
            type?.conforms(to: .text) == true ||
            ["url", "webloc", "txt"].contains(fileURL.pathExtension.lowercased())

        guard mayContainURL else { return nil }

        if let weblocData = try? Data(contentsOf: fileURL),
           let plist = try? PropertyListSerialization.propertyList(from: weblocData, format: nil) as? [String: Any],
           let value = plist["URL"] as? String,
           let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
           url.isWebURL {
            return url
        }

        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }

        let patterns = [
            #"(?im)^\s*URL\s*=\s*(https?://\S+)\s*$"#,
            #"(https?://[^\s<>"']+)"#
        ]

        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            guard
                let match = expression.firstMatch(in: text, range: range),
                let matchRange = Range(match.range(at: 1), in: text)
            else {
                continue
            }

            let value = String(text[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: " \n\r\t)];,"))
            if let url = URL(string: value), url.isWebURL {
                return url
            }
        }

        return nil
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
