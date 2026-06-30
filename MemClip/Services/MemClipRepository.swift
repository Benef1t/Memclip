import Foundation
import UniformTypeIdentifiers

nonisolated final class MemoryRepository {
    private let fileManager: FileManager
    private lazy var cloudKitSyncService = CloudKitSyncService(fileManager: fileManager)
    private let database: MemorySQLiteStore
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.database = MemorySQLiteStore(
            storeDirectory: Self.databaseStoreDirectory(fileManager: fileManager),
            fileManager: fileManager
        )
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func loadItems() -> [MemoryItem] {
        do {
            return normalizedTagItems(try database.loadItems())
                .sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            print("Failed to load memories: \(error)")
            return []
        }
    }

    func saveItems(_ items: [MemoryItem]) {
        do {
            let normalizedItems = normalizedTagItems(items)
            try database.saveItems(normalizedItems.sorted { $0.updatedAt > $1.updatedAt })
        } catch {
            print("Failed to save memories: \(error)")
        }
    }

    func searchItemIDs(matching query: String) -> [MemoryItem.ID]? {
        searchItemIDs(matching: query, queryEmbedding: nil)
    }

    /// Fused lexical + vector search. Pass a precomputed `queryEmbedding` to enable the
    /// vector pass; `nil` falls back to lexical-only (FTS5/LIKE).
    func searchItemIDs(matching query: String, queryEmbedding: [Float]?) -> [MemoryItem.ID]? {
        do {
            return try database.searchItemIDs(matching: query, queryEmbedding: queryEmbedding)
        } catch {
            print("Failed to search memories: \(error)")
            return nil
        }
    }

    func saveEmbedding(_ embedding: [Float], for id: UUID) {
        do {
            try database.saveEmbedding(embedding, for: id)
        } catch {
            print("Failed to save embedding for \(id): \(error)")
        }
    }

    func embeddedItemIDs() -> Set<UUID> {
        do {
            return Set(try database.loadEmbeddedItemIDs())
        } catch {
            print("Failed to load embedded item ids: \(error)")
            return []
        }
    }

    func exportArchiveData(items: [MemoryItem]) throws -> Data {
        let normalizedItems = normalizedTagItems(items)
        let archive = MemClipArchivePayload(
            version: 1,
            exportedAt: Date(),
            items: normalizedItems.sorted { $0.updatedAt > $1.updatedAt },
            attachments: archiveAttachments(for: normalizedItems)
        )
        return try encoder.encode(archive)
    }

    func importArchiveData(_ data: Data, mergingWith localItems: [MemoryItem]) throws -> MemClipArchiveImportResult {
        let decodedImportedItems: [MemoryItem]
        let archivedAttachments: [MemClipArchiveAttachmentPayload]

        if let archive = try? decoder.decode(MemClipArchivePayload.self, from: data) {
            decodedImportedItems = archive.items
            archivedAttachments = archive.attachments
        } else {
            decodedImportedItems = try decoder.decode([MemoryItem].self, from: data)
            archivedAttachments = []
        }

        let importedItems = normalizedTagItems(decodedImportedItems)
        let attachmentsByItemID = Dictionary(grouping: archivedAttachments, by: \.itemID)
        var mergedByID = Dictionary(uniqueKeysWithValues: normalizedTagItems(localItems).map { ($0.id, $0) })
        var importedIDs: [MemoryItem.ID] = []

        for importedItem in importedItems {
            var restoredItem = importedItem
            if let attachments = attachmentsByItemID[importedItem.id], !attachments.isEmpty {
                restoredItem.attachments = restoreArchivedAttachments(attachments, for: importedItem)
            } else {
                restoredItem.attachments = restoreLegacyAttachments(importedItem.attachments, for: importedItem)
            }

            if let existing = mergedByID[restoredItem.id], existing.updatedAt > restoredItem.updatedAt {
                continue
            }

            mergedByID[restoredItem.id] = restoredItem
            importedIDs.append(restoredItem.id)
        }

        let mergedItems = Array(mergedByID.values).sorted { $0.updatedAt > $1.updatedAt }
        saveItems(mergedItems)
        return MemClipArchiveImportResult(importedIDs: importedIDs, itemCount: importedItems.count)
    }

    func importItemsFromCloudKit(localItems: [MemoryItem]) async throws -> CloudKitImportResult {
        let result = try await cloudKitSyncService.importSnapshot(
            localItems: normalizedTagItems(localItems),
            localStoreDirectory: storeDirectory()
        )
        return CloudKitImportResult(
            items: normalizedTagItems(result.items),
            didUpdateLocalStore: result.didUpdateLocalStore
        )
    }

    func exportItemsToCloudKit(_ items: [MemoryItem]) async throws {
        try await cloudKitSyncService.exportSnapshot(
            items: normalizedTagItems(items),
            localStoreDirectory: storeDirectory()
        )
    }

    func exportAppSettingsToCloudKit(_ configuration: AIProviderConfiguration) async throws {
        try await cloudKitSyncService.exportAppSettings(configuration)
    }

    func importAppSettingsFromCloudKit() async throws -> AppSettingsCloudPayload? {
        try await cloudKitSyncService.importAppSettings()
    }

    func copyAttachment(from sourceURL: URL, for itemID: UUID, preferredKind: AttachmentKind? = nil) throws -> CaptureAttachment {
        let directory = try attachmentDirectory(for: itemID)
        try ensureDirectory(directory)

        let filename = uniqueFilename(for: sourceURL.lastPathComponent.isEmpty ? "attachment" : sourceURL.lastPathComponent, in: directory)
        let destination = directory.appendingPathComponent(filename)

        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: sourceURL, to: destination)

        let values = try? destination.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        return CaptureAttachment(
            kind: preferredKind ?? attachmentKind(for: destination, contentType: values?.contentType),
            filename: filename,
            localPath: MemClipStoragePaths.attachmentRelativePath(itemID: itemID, filename: filename),
            originalURL: sourceURL,
            uniformTypeIdentifier: values?.contentType?.identifier,
            byteCount: values?.fileSize
        )
    }

    func saveAttachmentData(
        _ data: Data,
        filename: String,
        kind: AttachmentKind,
        for itemID: UUID,
        uniformTypeIdentifier: String? = nil,
        originalURL: URL? = nil
    ) throws -> CaptureAttachment {
        let directory = try attachmentDirectory(for: itemID)
        try ensureDirectory(directory)
        let safeName = uniqueFilename(for: filename, in: directory)
        let destination = directory.appendingPathComponent(safeName)
        try data.write(to: destination, options: [.atomic])
        return CaptureAttachment(
            kind: kind,
            filename: safeName,
            localPath: MemClipStoragePaths.attachmentRelativePath(itemID: itemID, filename: safeName),
            originalURL: originalURL,
            uniformTypeIdentifier: uniformTypeIdentifier,
            byteCount: data.count
        )
    }

    func loadPendingShares() -> [PendingSharePayload] {
        do {
            let directory = try pendingShareDirectory()
            print("[MemClip] loadPendingShares: directory=\(directory.path)")
            guard fileManager.fileExists(atPath: directory.path) else {
                print("[MemClip] loadPendingShares: directory does not exist")
                return []
            }
            let files = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "json" }
            print("[MemClip] loadPendingShares: found \(files.count) JSON file(s)")

            return files.compactMap { file in
                do {
                    let data = try Data(contentsOf: file)
                    let payload = try decoder.decode(PendingSharePayload.self, from: data)
                    try? fileManager.removeItem(at: file)
                    return payload
                } catch {
                    print("[MemClip] Failed to ingest pending share \(file.lastPathComponent): \(error)")
                    return nil
                }
            }
            .sorted { $0.createdAt < $1.createdAt }
        } catch {
            print("[MemClip] Failed to load pending shares: \(error)")
            return []
        }
    }

    func deletePendingShare(id: UUID) {
        do {
            let directory = try pendingShareDirectory()
            let fileURL = directory.appendingPathComponent("\(id.uuidString).json")
            let attachmentDirectory = directory.appendingPathComponent(id.uuidString, isDirectory: true)
            if fileManager.fileExists(atPath: fileURL.path) {
                try fileManager.removeItem(at: fileURL)
            }
            if fileManager.fileExists(atPath: attachmentDirectory.path) {
                let contents = (try? fileManager.contentsOfDirectory(at: attachmentDirectory, includingPropertiesForKeys: nil)) ?? []
                if contents.isEmpty {
                    try fileManager.removeItem(at: attachmentDirectory)
                }
            }
        } catch {
            print("Failed to delete pending share \(id): \(error)")
        }
    }

    func importPendingAttachment(_ attachment: CaptureAttachment, for itemID: UUID) -> CaptureAttachment {
        guard let localURL = attachment.localURL else { return attachment }
        do {
            let importedAttachment = try copyAttachment(from: localURL, for: itemID, preferredKind: attachment.kind)
            removePendingAttachmentIfNeeded(at: localURL)
            return importedAttachment
        } catch {
            print("Failed to import pending attachment: \(error)")
            return attachment
        }
    }

    func deleteAttachments(for itemID: UUID) {
        do {
            let directory = try attachmentDirectory(for: itemID)
            if fileManager.fileExists(atPath: directory.path) {
                try fileManager.removeItem(at: directory)
            }
        } catch {
            print("Failed to delete attachments for \(itemID): \(error)")
        }
    }

    private func repairAttachmentPaths(in items: [MemoryItem]) throws -> (items: [MemoryItem], didRepair: Bool) {
        let currentStoreDirectory = try storeDirectory()
        var didRepair = false

        let repairedItems = items.map { item in
            var repairedItem = item
            repairedItem.attachments = item.attachments.map { attachment in
                repairAttachmentPath(
                    attachment,
                    itemID: item.id,
                    currentStoreDirectory: currentStoreDirectory,
                    didRepair: &didRepair
                )
            }
            return repairedItem
        }

        return (repairedItems, didRepair)
    }

    private func repairAttachmentPath(
        _ attachment: CaptureAttachment,
        itemID: UUID,
        currentStoreDirectory: URL,
        didRepair: inout Bool
    ) -> CaptureAttachment {
        var repaired = attachment
        let expectedRelativePath = MemClipStoragePaths.attachmentRelativePath(itemID: itemID, filename: attachment.filename)
        let expectedURL = currentStoreDirectory.appendingPathComponent(expectedRelativePath)

        guard let localPath = attachment.localPath, !localPath.isEmpty else {
            if fileManager.fileExists(atPath: expectedURL.path) {
                repaired.localPath = expectedRelativePath
                didRepair = true
            }
            return repaired
        }

        if !localPath.hasPrefix("/") {
            let resolvedURL = currentStoreDirectory.appendingPathComponent(localPath)
            if fileManager.fileExists(atPath: resolvedURL.path) {
                return repaired
            }

            if fileManager.fileExists(atPath: expectedURL.path) {
                repaired.localPath = expectedRelativePath
                didRepair = true
            }
            return repaired
        }

        if fileManager.fileExists(atPath: expectedURL.path) {
            repaired.localPath = expectedRelativePath
            didRepair = true
            return repaired
        }

        let absoluteURL = URL(fileURLWithPath: localPath)
        guard fileManager.fileExists(atPath: absoluteURL.path) else {
            return repaired
        }

        do {
            try ensureDirectory(expectedURL.deletingLastPathComponent())
            if !fileManager.fileExists(atPath: expectedURL.path) {
                try fileManager.copyItem(at: absoluteURL, to: expectedURL)
            }
            repaired.localPath = expectedRelativePath
            didRepair = true
        } catch {
            print("Failed to repair attachment path for \(attachment.filename): \(error)")
        }

        return repaired
    }

    private func archiveAttachments(for items: [MemoryItem]) -> [MemClipArchiveAttachmentPayload] {
        var payloads: [MemClipArchiveAttachmentPayload] = []

        for item in items {
            for attachment in item.attachments {
                let archivedData = archiveData(for: attachment)
                payloads.append(
                    MemClipArchiveAttachmentPayload(
                        itemID: item.id,
                        attachmentID: attachment.id,
                        kind: attachment.kind,
                        filename: attachment.filename,
                        originalURL: attachment.originalURL,
                        uniformTypeIdentifier: attachment.uniformTypeIdentifier ?? archivedData.uniformTypeIdentifier,
                        extractedText: attachment.extractedText,
                        dataBase64: archivedData.data?.base64EncodedString()
                    )
                )
            }
        }

        return payloads
    }

    private func restoreArchivedAttachments(
        _ attachments: [MemClipArchiveAttachmentPayload],
        for item: MemoryItem
    ) -> [CaptureAttachment] {
        var restoredAttachments: [CaptureAttachment] = []

        for archived in attachments {
            var restored: CaptureAttachment?
            if let dataBase64 = archived.dataBase64, let data = Data(base64Encoded: dataBase64) {
                restored = try? saveAttachmentData(
                    data,
                    filename: archived.filename,
                    kind: archived.kind,
                    for: item.id,
                    uniformTypeIdentifier: archived.uniformTypeIdentifier,
                    originalURL: archived.originalURL
                )
            } else if let original = item.attachments.first(where: { $0.id == archived.attachmentID }) {
                var copy = original
                copy.localPath = nil
                restored = copy
            }

            guard var attachment = restored else { continue }
            attachment.id = archived.attachmentID
            attachment.extractedText = archived.extractedText
            restoredAttachments.append(attachment)
        }

        return restoredAttachments
    }

    private func restoreLegacyAttachments(_ attachments: [CaptureAttachment], for item: MemoryItem) -> [CaptureAttachment] {
        var restoredAttachments: [CaptureAttachment] = []

        for attachment in attachments {
            var restored: CaptureAttachment?
            if let localURL = attachment.localURL,
               fileManager.fileExists(atPath: localURL.path),
               let data = try? Data(contentsOf: localURL) {
                restored = try? saveAttachmentData(
                    data,
                    filename: attachment.filename,
                    kind: storedKind(for: attachment.kind),
                    for: item.id,
                    uniformTypeIdentifier: attachment.uniformTypeIdentifier,
                    originalURL: attachment.originalURL
                )
            } else {
                var copy = attachment
                copy.localPath = nil
                restored = copy
            }

            guard var restoredAttachment = restored else { continue }
            restoredAttachment.id = attachment.id
            restoredAttachment.extractedText = attachment.extractedText
            restoredAttachments.append(restoredAttachment)
        }

        return restoredAttachments
    }

    private func archiveData(for attachment: CaptureAttachment) -> (data: Data?, uniformTypeIdentifier: String?) {
        if let localURL = attachment.localURL,
           fileManager.fileExists(atPath: localURL.path),
           let data = try? Data(contentsOf: localURL) {
            return (data, attachment.uniformTypeIdentifier)
        }

        return (nil, nil)
    }

    private func storedKind(for kind: AttachmentKind) -> AttachmentKind {
        kind == .remoteImage ? .image : kind
    }

    private func storeDirectory() throws -> URL {
        try MemClipStoragePaths.storeDirectory(fileManager: fileManager)
    }

    private func pendingShareDirectory() throws -> URL {
        let base: URL
        if let sharedURL = sharedContainerURL() {
            base = sharedURL
        } else {
            base = try fallbackContainerURL()
        }
        let directory = base.appendingPathComponent(AppConstants.pendingShareDirectoryName, isDirectory: true)
        try ensureDirectory(directory)
        return directory
    }

    private func attachmentDirectory(for itemID: UUID) throws -> URL {
        try MemClipStoragePaths.attachmentDirectory(for: itemID, fileManager: fileManager)
    }

    private func ensureDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func sharedContainerURL() -> URL? {
        guard AppConstants.isAppGroupSharingEnabled else { return nil }
        return fileManager.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier)
    }

    private func removePendingAttachmentIfNeeded(at url: URL) {
        guard
            let directory = try? pendingShareDirectory(),
            url.path.hasPrefix(directory.path + "/"),
            fileManager.fileExists(atPath: url.path)
        else {
            return
        }

        try? fileManager.removeItem(at: url)
    }

    private func fallbackContainerURL() throws -> URL {
        try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    private func uniqueFilename(for filename: String, in directory: URL) -> String {
        let sanitized = filename
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")

        let fileURL = URL(fileURLWithPath: sanitized.isEmpty ? "attachment" : sanitized)
        let base = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension
        var candidate = fileURL.lastPathComponent
        var index = 1

        while fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            index += 1
        }
        return candidate
    }

    private func attachmentKind(for url: URL, contentType: UTType?) -> AttachmentKind {
        if let contentType {
            if contentType.conforms(to: .image) { return .image }
            if contentType.conforms(to: .pdf) { return .pdf }
            if contentType.conforms(to: .text) { return .text }
        }

        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "webp": return .image
        case "pdf": return .pdf
        case "txt", "md", "json", "csv": return .text
        default: return .file
        }
    }

    private func normalizedTagItems(_ items: [MemoryItem]) -> [MemoryItem] {
        items.map { item in
            var normalized = item
            normalized.insight.tags = MemoryTagTaxonomy.normalizedTags(from: item.insight.tags)
            return normalized
        }
    }

    private static func databaseStoreDirectory(fileManager: FileManager) -> URL {
        if let directory = try? MemClipStoragePaths.storeDirectory(fileManager: fileManager) {
            return directory
        }

        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent(AppConstants.storeDirectoryName, isDirectory: true)
    }
}

nonisolated private struct MemClipArchivePayload: Codable {
    var version: Int
    var exportedAt: Date
    var items: [MemoryItem]
    var attachments: [MemClipArchiveAttachmentPayload]
}

private struct MemClipArchiveAttachmentPayload: Codable {
    var itemID: UUID
    var attachmentID: UUID
    var kind: AttachmentKind
    var filename: String
    var originalURL: URL?
    var uniformTypeIdentifier: String?
    var extractedText: String?
    var dataBase64: String?
}
