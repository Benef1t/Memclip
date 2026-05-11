import Combine
import Foundation
import UniformTypeIdentifiers

struct ImportedPhotoPayload {
    var data: Data
    var filename: String
    var uniformTypeIdentifier: String?
}

@MainActor
final class MemoryStore: ObservableObject {
    @Published private(set) var items: [MemoryItem] = []
    @Published var searchText = ""
    @Published var selectedCollectionName: String?
    @Published var lastQuestion: QAResponse?
    @Published var isProcessing = false

    private let repository = MemoryRepository()
    private let pipeline = MemoryProcessingPipeline()
    private let questionAnswering = MemoryQuestionAnswering()
    private var activeProcessingTasks = 0

    var filteredItems: [MemoryItem] {
        var result = items

        if let selectedCollectionName {
            result = result.filter { collectionNames(for: $0).contains(selectedCollectionName) }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return result }

        return result.filter {
            ($0.insight.tags + $0.insight.suggestedCollections)
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var collections: [MemoryCollection] {
        var collectionItems: [String: [MemoryItem]] = [:]
        for item in items {
            for name in collectionNames(for: item) {
                collectionItems[name, default: []].append(item)
            }
        }

        return collectionItems.map { name, items in
            let tags = Array(Set(items.flatMap(\.insight.tags))).sorted()
            return MemoryCollection(
                name: name,
                itemCount: items.count,
                tags: tags,
                latestDate: items.map(\.updatedAt).max()
            )
        }
        .sorted {
            if $0.itemCount == $1.itemCount {
                return $0.name < $1.name
            }
            return $0.itemCount > $1.itemCount
        }
    }

    func item(withID id: MemoryItem.ID) -> MemoryItem? {
        items.first { $0.id == id }
    }

    func load() async {
        items = repository.loadItems()
        await ingestPendingShares()
    }

    @discardableResult
    func reloadAndIngestPendingShares() async -> [MemoryItem.ID] {
        items = repository.loadItems()
        return await ingestPendingShares()
    }

    func captureFlash(text: String, urlString: String) async {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: cleanURL).flatMap { $0.scheme == nil ? URL(string: "https://\(cleanURL)") : $0 }

        guard !cleanText.isEmpty || url != nil else { return }

        var item = MemoryItem(
            title: String(localized: "MemClip"),
            sourceKind: url == nil ? .text : .url,
            captureQuality: url == nil ? .textOnly : .extractedWebContent,
            sourceURL: url,
            rawText: cleanText
        )

        item = await process(item)
        upsert(item)
    }

    @discardableResult
    func startImportFiles(_ urls: [URL]) -> [MemoryItem.ID] {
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
                let attachment = try repository.copyAttachment(
                    from: url,
                    for: item.id,
                    preferredKind: attachmentKind(for: url)
                )
                item.attachments = [attachment]

                if attachment.kind == .text, let localURL = attachment.localURL {
                    item.rawText = (try? String(contentsOf: localURL, encoding: .utf8)) ?? ""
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
            status: .awaitingConfirmation
        )

        upsert(item)
        return item.id
    }

    func discardPendingShare(id: MemoryItem.ID) {
        repository.deletePendingShare(id: id)
    }

    @discardableResult
    func startImportPhotos(_ photoPayloads: [ImportedPhotoPayload]) -> [MemoryItem.ID] {
        guard !photoPayloads.isEmpty else { return [] }
        var importedIDs: [MemoryItem.ID] = []

        for photoPayload in photoPayloads {
            var item = MemoryItem(
                title: String(localized: "照片导入"),
                sourceKind: .image,
                captureQuality: .originalAttachment,
                status: .awaitingConfirmation
            )

            do {
                let attachment = try repository.saveAttachmentData(
                    photoPayload.data,
                    filename: photoPayload.filename,
                    kind: .image,
                    for: item.id,
                    uniformTypeIdentifier: photoPayload.uniformTypeIdentifier
                )
                item.attachments = [attachment]
            } catch {
                item.status = .failed
                item.insight.limitations.append(String(format: String(localized: "照片导入失败：%@"), error.localizedDescription))
            }

            upsert(item)
            importedIDs.append(item.id)
        }

        return importedIDs
    }

    @discardableResult
    func ingestPendingShares() async -> [MemoryItem.ID] {
        let payloads = repository.loadPendingShares()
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
                status: .awaitingConfirmation
            )

            item.attachments = payload.attachments.map {
                repository.importPendingAttachment($0, for: item.id)
            }

            upsert(item)
            importedIDs.append(item.id)
        }

        return importedIDs
    }

    func confirmPendingImport(_ id: MemoryItem.ID) {
        guard var item = item(withID: id), item.status == .awaitingConfirmation else { return }
        item.status = .extracting
        item.updatedAt = Date()
        upsert(item)
        queueProcessing(item)
    }

    func cancelPendingImport(_ id: MemoryItem.ID) {
        guard let item = item(withID: id), item.status == .awaitingConfirmation else { return }
        delete(item)
    }

    func clearCollectionFilter() {
        selectedCollectionName = nil
        searchText = ""
    }

    func selectCollection(_ collection: MemoryCollection) {
        selectedCollectionName = selectedCollectionName == collection.name ? nil : collection.name
        searchText = ""
    }

    private func collectionNames(for item: MemoryItem) -> [String] {
        item.insight.suggestedCollections.isEmpty ? [String(localized: "未分类")] : item.insight.suggestedCollections
    }

    func ask(_ question: String) {
        let clean = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lastQuestion = questionAnswering.answer(
            question: clean,
            in: selectedCollectionName,
            items: items
        )
    }

    func delete(_ item: MemoryItem) {
        items.removeAll { $0.id == item.id }
        repository.deleteAttachments(for: item.id)
        repository.saveItems(items)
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

    private func upsert(_ item: MemoryItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.insert(item, at: 0)
        }
        items.sort { $0.updatedAt > $1.updatedAt }
        repository.saveItems(items)
    }

    private func beginProcessingTask() {
        activeProcessingTasks += 1
        isProcessing = true
    }

    private func finishProcessingTask() {
        activeProcessingTasks = max(activeProcessingTasks - 1, 0)
        isProcessing = activeProcessingTasks > 0
    }

    private func sourceKind(for url: URL) -> MemorySourceKind {
        if url.isWebURL { return .url }
        switch attachmentKind(for: url) {
        case .image: return .image
        case .screenshot: return .screenshot
        case .pdf, .file, .text, .webArchive: return .file
        case .remoteImage: return .url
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
