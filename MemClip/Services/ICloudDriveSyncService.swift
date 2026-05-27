import Foundation

struct ICloudImportResult {
    var items: [MemoryItem]
    var didUpdateLocalStore: Bool
}

enum ICloudDriveSyncError: LocalizedError {
    case notSignedIn
    case containerUnavailable

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            String(localized: "当前设备没有登录 iCloud，或 iCloud Drive 未开启。")
        case .containerUnavailable:
            String(localized: "无法打开 MemClip 的 iCloud Drive 容器，请确认已在 Xcode Signing & Capabilities 中启用 iCloud Documents。")
        }
    }
}

final class ICloudDriveSyncService {
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func importSnapshot(localItems: [MemoryItem], localStoreDirectory: URL) async throws -> ICloudImportResult {
        let cloudStoreDirectory = try await cloudStoreDirectory()
        let cloudStoreFile = cloudStoreDirectory.appendingPathComponent(AppConstants.iCloudSnapshotFileName)

        guard fileManager.fileExists(atPath: cloudStoreFile.path) else {
            try exportSnapshot(
                items: localItems,
                localStoreDirectory: localStoreDirectory,
                cloudStoreDirectory: cloudStoreDirectory
            )
            return ICloudImportResult(items: localItems, didUpdateLocalStore: false)
        }

        try? fileManager.startDownloadingUbiquitousItem(at: cloudStoreFile)

        let cloudModifiedAt = modificationDate(for: cloudStoreFile) ?? .distantPast
        let localModifiedAt = max(
            modificationDate(for: localSnapshotFile(in: localStoreDirectory)) ?? .distantPast,
            latestItemUpdateDate(in: localItems)
        )

        guard cloudModifiedAt > localModifiedAt else {
            try exportSnapshot(
                items: localItems,
                localStoreDirectory: localStoreDirectory,
                cloudStoreDirectory: cloudStoreDirectory
            )
            return ICloudImportResult(items: localItems, didUpdateLocalStore: false)
        }

        let data = try Data(contentsOf: cloudStoreFile)
        let cloudItems = try decoder.decode([MemoryItem].self, from: data)
        let restoredItems = try restoreAttachmentPaths(
            in: cloudItems,
            cloudStoreDirectory: cloudStoreDirectory,
            localStoreDirectory: localStoreDirectory
        )
        try writeSnapshot(restoredItems, to: localSnapshotFile(in: localStoreDirectory))

        return ICloudImportResult(
            items: restoredItems.sorted { $0.updatedAt > $1.updatedAt },
            didUpdateLocalStore: true
        )
    }

    func exportSnapshot(items: [MemoryItem], localStoreDirectory: URL) async throws {
        let cloudStoreDirectory = try await cloudStoreDirectory()
        try exportSnapshot(items: items, localStoreDirectory: localStoreDirectory, cloudStoreDirectory: cloudStoreDirectory)
    }

    private func exportSnapshot(items: [MemoryItem], localStoreDirectory: URL, cloudStoreDirectory: URL) throws {
        try ensureDirectory(cloudStoreDirectory)
        try copyLocalAttachments(items: items, localStoreDirectory: localStoreDirectory, cloudStoreDirectory: cloudStoreDirectory)

        let cloudStoreFile = cloudStoreDirectory.appendingPathComponent(AppConstants.iCloudSnapshotFileName)
        let sortedItems = items.sorted { $0.updatedAt > $1.updatedAt }
        try writeSnapshot(sortedItems, to: cloudStoreFile)
        try writeSnapshot(sortedItems, to: localSnapshotFile(in: localStoreDirectory))
    }

    private func cloudStoreDirectory() async throws -> URL {
        guard fileManager.ubiquityIdentityToken != nil else {
            throw ICloudDriveSyncError.notSignedIn
        }

        let containerURL = await withCheckedContinuation { continuation in
            // Apple recommends avoiding this lookup on the app's main thread.
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(
                    returning: FileManager.default.url(
                        forUbiquityContainerIdentifier: AppConstants.iCloudContainerIdentifier
                    )
                )
            }
        }

        guard let containerURL else {
            throw ICloudDriveSyncError.containerUnavailable
        }

        let documentsDirectory = containerURL.appendingPathComponent(AppConstants.iCloudDocumentsDirectoryName, isDirectory: true)
        let storeDirectory = documentsDirectory.appendingPathComponent(AppConstants.storeDirectoryName, isDirectory: true)
        try ensureDirectory(storeDirectory)
        return storeDirectory
    }

    private func copyLocalAttachments(items: [MemoryItem], localStoreDirectory: URL, cloudStoreDirectory: URL) throws {
        for item in items {
            for attachment in item.attachments {
                guard let source = attachment.localURL, fileManager.fileExists(atPath: source.path) else { continue }
                let destination = cloudAttachmentURL(
                    itemID: item.id,
                    filename: attachment.filename,
                    storeDirectory: cloudStoreDirectory
                )
                try ensureDirectory(destination.deletingLastPathComponent())
                try replaceItem(at: destination, with: source)
            }
        }
    }

    private func restoreAttachmentPaths(
        in items: [MemoryItem],
        cloudStoreDirectory: URL,
        localStoreDirectory: URL
    ) throws -> [MemoryItem] {
        try items.map { item in
            var restoredItem = item
            restoredItem.attachments = try item.attachments.map { attachment in
                var restoredAttachment = attachment
                let cloudURL = cloudAttachmentURL(
                    itemID: item.id,
                    filename: attachment.filename,
                    storeDirectory: cloudStoreDirectory
                )
                let localURL = cloudAttachmentURL(
                    itemID: item.id,
                    filename: attachment.filename,
                    storeDirectory: localStoreDirectory
                )

                if fileManager.fileExists(atPath: cloudURL.path) {
                    try? fileManager.startDownloadingUbiquitousItem(at: cloudURL)
                    try ensureDirectory(localURL.deletingLastPathComponent())
                    try replaceItem(at: localURL, with: cloudURL)
                    restoredAttachment.localPath = MemClipStoragePaths.attachmentRelativePath(
                        itemID: item.id,
                        filename: attachment.filename
                    )
                } else if fileManager.fileExists(atPath: localURL.path) {
                    restoredAttachment.localPath = MemClipStoragePaths.attachmentRelativePath(
                        itemID: item.id,
                        filename: attachment.filename
                    )
                } else if let existingLocalURL = attachment.localURL,
                          fileManager.fileExists(atPath: existingLocalURL.path) {
                    try ensureDirectory(localURL.deletingLastPathComponent())
                    try replaceItem(at: localURL, with: existingLocalURL)
                    restoredAttachment.localPath = MemClipStoragePaths.attachmentRelativePath(
                        itemID: item.id,
                        filename: attachment.filename
                    )
                } else {
                    restoredAttachment.localPath = nil
                }

                return restoredAttachment
            }
            return restoredItem
        }
    }

    private func cloudAttachmentURL(itemID: UUID, filename: String, storeDirectory: URL) -> URL {
        storeDirectory
            .appendingPathComponent(AppConstants.attachmentDirectoryName, isDirectory: true)
            .appendingPathComponent(itemID.uuidString, isDirectory: true)
            .appendingPathComponent(filename)
    }

    private func modificationDate(for url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func localSnapshotFile(in localStoreDirectory: URL) -> URL {
        localStoreDirectory.appendingPathComponent(AppConstants.iCloudSnapshotFileName)
    }

    private func latestItemUpdateDate(in items: [MemoryItem]) -> Date {
        items.map(\.updatedAt).max() ?? .distantPast
    }

    private func writeSnapshot(_ items: [MemoryItem], to url: URL) throws {
        try ensureDirectory(url.deletingLastPathComponent())
        let data = try encoder.encode(items.sorted { $0.updatedAt > $1.updatedAt })
        try data.write(to: url, options: [.atomic])
    }

    private func replaceItem(at destination: URL, with source: URL) throws {
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    private func ensureDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}
