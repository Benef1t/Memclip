import CloudKit
import Foundation

nonisolated struct CloudKitImportResult {
    var items: [MemoryItem]
    var didUpdateLocalStore: Bool
}

nonisolated struct AppSettingsCloudPayload: Codable {
    var version: Int
    var updatedAt: Date
    var aiProviderConfiguration: AIProviderConfiguration
}

nonisolated enum CloudKitSyncError: LocalizedError {
    case simulatorUnavailable
    case notSignedIn
    case restricted
    case temporarilyUnavailable
    case accountUnavailable

    var errorDescription: String? {
        switch self {
        case .simulatorUnavailable:
            String(localized: "模拟器构建无法验证 CloudKit 同步，请在已登录 iCloud 的真机上测试。")
        case .notSignedIn:
            String(localized: "当前设备没有登录 iCloud，CloudKit 私有数据库不可用。")
        case .restricted:
            String(localized: "系统限制了当前 iCloud 账户的 CloudKit 访问。")
        case .temporarilyUnavailable:
            String(localized: "CloudKit 暂时不可用，请稍后重试。")
        case .accountUnavailable:
            String(localized: "无法确认当前 iCloud 账户状态。")
        }
    }
}

nonisolated final class CloudKitSyncService {
    private enum Schema {
        static let memoryRecordType = "MemoryItem"
        static let attachmentRecordType = "MemoryAttachment"
        static let manifestRecordType = "MemoryManifest"
        static let appSettingsRecordType = "AppSettings"
        static let manifestRecordName = "memory-manifest"
        static let appSettingsRecordName = "app-settings"
        static let itemID = "itemID"
        static let attachmentID = "attachmentID"
        static let title = "title"
        static let summary = "summary"
        static let tags = "tags"
        static let filename = "filename"
        static let updatedAt = "updatedAt"
        static let payload = "payload"
        static let asset = "asset"
    }

    nonisolated private struct ManifestPayload: Codable {
        var version: Int
        var updatedAt: Date
        var memoryRecordNames: [String]
        var attachmentRecordNames: [String]
    }

    private let fileManager: FileManager
    private let container: CKContainer?
    private let database: CKDatabase?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileManager: FileManager = .default, containerIdentifier: String = AppConstants.cloudKitContainerIdentifier) {
        self.fileManager = fileManager
        #if targetEnvironment(simulator)
        self.container = nil
        self.database = nil
        #else
        let container = CKContainer(identifier: containerIdentifier)
        self.container = container
        self.database = container.privateCloudDatabase
        #endif
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func importSnapshot(localItems: [MemoryItem], localStoreDirectory: URL) async throws -> CloudKitImportResult {
        try await ensureAccountAvailable()

        let remoteItems = try await fetchRemoteItems(localStoreDirectory: localStoreDirectory)
        let mergedItems = remoteItems.merged(with: localItems)
        let didUpdateLocalStore = itemVersions(mergedItems) != itemVersions(localItems)
        let shouldUpdateCloud = itemVersions(mergedItems) != itemVersions(remoteItems)

        if shouldUpdateCloud {
            try await exportSnapshot(items: mergedItems, localStoreDirectory: localStoreDirectory)
        }

        return CloudKitImportResult(
            items: mergedItems.sorted { $0.updatedAt > $1.updatedAt },
            didUpdateLocalStore: didUpdateLocalStore
        )
    }

    func exportSnapshot(items: [MemoryItem], localStoreDirectory: URL) async throws {
        try await ensureAccountAvailable()

        var temporaryFiles: [URL] = []
        defer {
            for url in temporaryFiles {
                try? fileManager.removeItem(at: url)
            }
        }

        let memoryRecordNames = items.map { memoryRecordName(itemID: $0.id) }
        let attachmentRecordNames = items.flatMap { item in
            item.attachments.map { attachmentRecordName(itemID: item.id, attachmentID: $0.id) }
        }
        let currentRecordNames = Set(memoryRecordNames + attachmentRecordNames)
        let remoteManifest = try await fetchManifest()

        let remoteMemoryRecords = try await fetchRecords(
            recordIDs: memoryRecordNames.map { CKRecord.ID(recordName: $0) },
            desiredKeys: [Schema.itemID]
        )
        let remoteAttachmentRecords = try await fetchRecords(
            recordIDs: attachmentRecordNames.map { CKRecord.ID(recordName: $0) },
            desiredKeys: [Schema.itemID, Schema.attachmentID]
        )

        let remoteMemoryRecordsByItemID = Dictionary(
            uniqueKeysWithValues: remoteMemoryRecords.compactMap { record in
                itemID(from: record).map { ($0, record) }
            }
        )
        let remoteAttachmentRecordsByName = Dictionary(
            uniqueKeysWithValues: remoteAttachmentRecords.map { ($0.recordID.recordName, $0) }
        )

        let recordsToSave = try items.flatMap { item -> [CKRecord] in
            var records = [
                try memoryRecord(
                    for: item,
                    existingRecord: remoteMemoryRecordsByItemID[item.id],
                    temporaryFiles: &temporaryFiles
                )
            ]
            records.append(contentsOf: attachmentRecords(for: item, existingRecords: remoteAttachmentRecordsByName))
            return records
        }

        let manifestRecord = try manifestRecord(
            memoryRecordNames: memoryRecordNames,
            attachmentRecordNames: attachmentRecordNames,
            temporaryFiles: &temporaryFiles
        )
        let oldRecordNames = Set((remoteManifest?.memoryRecordNames ?? []) + (remoteManifest?.attachmentRecordNames ?? []))
        let recordIDsToDelete = oldRecordNames
            .subtracting(currentRecordNames)
            .map { CKRecord.ID(recordName: $0) }

        try await modifyRecords(
            saving: recordsToSave + [manifestRecord],
            deleting: recordIDsToDelete
        )
    }

    func exportAppSettings(_ configuration: AIProviderConfiguration) async throws {
        try await ensureAccountAvailable()

        var temporaryFiles: [URL] = []
        defer {
            for url in temporaryFiles {
                try? fileManager.removeItem(at: url)
            }
        }

        let payload = AppSettingsCloudPayload(
            version: 1,
            updatedAt: Date(),
            aiProviderConfiguration: configuration
        )
        let record = try appSettingsRecord(payload: payload, temporaryFiles: &temporaryFiles)
        try await modifyRecords(saving: [record], deleting: [])
    }

    func importAppSettings() async throws -> AppSettingsCloudPayload? {
        try await ensureAccountAvailable()

        guard
            let record = try await fetchRecord(
                recordID: CKRecord.ID(recordName: Schema.appSettingsRecordName),
                desiredKeys: [Schema.payload]
            ),
            let payloadAsset = record[Schema.payload] as? CKAsset,
            let payloadURL = payloadAsset.fileURL
        else {
            return nil
        }

        return try decoder.decode(AppSettingsCloudPayload.self, from: Data(contentsOf: payloadURL))
    }

    private func ensureAccountAvailable() async throws {
        let status = try await cloudContainer().accountStatus()
        switch status {
        case .available:
            return
        case .noAccount:
            throw CloudKitSyncError.notSignedIn
        case .restricted:
            throw CloudKitSyncError.restricted
        case .temporarilyUnavailable:
            throw CloudKitSyncError.temporarilyUnavailable
        case .couldNotDetermine:
            throw CloudKitSyncError.accountUnavailable
        @unknown default:
            throw CloudKitSyncError.accountUnavailable
        }
    }

    private func fetchRemoteItems(localStoreDirectory: URL) async throws -> [MemoryItem] {
        guard let manifest = try await fetchManifest() else { return [] }

        let itemRecords = try await fetchRecords(
            recordIDs: manifest.memoryRecordNames.map { CKRecord.ID(recordName: $0) },
            desiredKeys: nil
        )
        guard !itemRecords.isEmpty else { return [] }

        let attachmentRecords = Dictionary(
            uniqueKeysWithValues: try await fetchRecords(
                recordIDs: manifest.attachmentRecordNames.map { CKRecord.ID(recordName: $0) },
                desiredKeys: nil
            )
                .map { ($0.recordID.recordName, $0) }
        )

        return try itemRecords.compactMap { record in
            guard
                let payloadAsset = record[Schema.payload] as? CKAsset,
                let payloadURL = payloadAsset.fileURL,
                var item = try? decoder.decode(MemoryItem.self, from: Data(contentsOf: payloadURL))
            else {
                return nil
            }

            item.attachments = try restoreAttachmentPaths(
                item.attachments,
                itemID: item.id,
                attachmentRecords: attachmentRecords,
                localStoreDirectory: localStoreDirectory
            )
            return item
        }
    }

    private func restoreAttachmentPaths(
        _ attachments: [CaptureAttachment],
        itemID: UUID,
        attachmentRecords: [String: CKRecord],
        localStoreDirectory: URL
    ) throws -> [CaptureAttachment] {
        try attachments.map { attachment in
            var restored = attachment
            let relativePath = MemClipStoragePaths.attachmentRelativePath(itemID: itemID, filename: attachment.filename)
            let localURL = localStoreDirectory.appendingPathComponent(relativePath)
            let recordName = attachmentRecordName(itemID: itemID, attachmentID: attachment.id)

            if let record = attachmentRecords[recordName],
               let asset = record[Schema.asset] as? CKAsset,
               let assetURL = asset.fileURL {
                try ensureDirectory(localURL.deletingLastPathComponent())
                try replaceItem(at: localURL, with: assetURL)
                restored.localPath = relativePath
            } else if fileManager.fileExists(atPath: localURL.path) {
                restored.localPath = relativePath
            } else if let existingLocalURL = attachment.localURL,
                      fileManager.fileExists(atPath: existingLocalURL.path) {
                try ensureDirectory(localURL.deletingLastPathComponent())
                try replaceItem(at: localURL, with: existingLocalURL)
                restored.localPath = relativePath
            } else {
                restored.localPath = nil
            }

            return restored
        }
    }

    private func fetchManifest() async throws -> ManifestPayload? {
        guard
            let record = try await fetchRecord(
                recordID: CKRecord.ID(recordName: Schema.manifestRecordName),
                desiredKeys: [Schema.payload]
            ),
            let payloadAsset = record[Schema.payload] as? CKAsset,
            let payloadURL = payloadAsset.fileURL
        else {
            return nil
        }

        return try decoder.decode(ManifestPayload.self, from: Data(contentsOf: payloadURL))
    }

    private func manifestRecord(
        memoryRecordNames: [String],
        attachmentRecordNames: [String],
        temporaryFiles: inout [URL]
    ) throws -> CKRecord {
        let record = CKRecord(
            recordType: Schema.manifestRecordType,
            recordID: CKRecord.ID(recordName: Schema.manifestRecordName)
        )
        let payload = ManifestPayload(
            version: 1,
            updatedAt: Date(),
            memoryRecordNames: memoryRecordNames.sorted(),
            attachmentRecordNames: attachmentRecordNames.sorted()
        )
        let payloadURL = try temporaryAssetURL(pathExtension: "json")
        try encoder.encode(payload).write(to: payloadURL, options: [.atomic])
        temporaryFiles.append(payloadURL)
        record[Schema.updatedAt] = payload.updatedAt as NSDate
        record[Schema.payload] = CKAsset(fileURL: payloadURL)
        return record
    }

    private func appSettingsRecord(
        payload: AppSettingsCloudPayload,
        temporaryFiles: inout [URL]
    ) throws -> CKRecord {
        let record = CKRecord(
            recordType: Schema.appSettingsRecordType,
            recordID: CKRecord.ID(recordName: Schema.appSettingsRecordName)
        )
        let payloadURL = try temporaryAssetURL(pathExtension: "json")
        try encoder.encode(payload).write(to: payloadURL, options: [.atomic])
        temporaryFiles.append(payloadURL)
        record[Schema.updatedAt] = payload.updatedAt as NSDate
        record[Schema.payload] = CKAsset(fileURL: payloadURL)
        return record
    }

    private func memoryRecord(
        for item: MemoryItem,
        existingRecord: CKRecord?,
        temporaryFiles: inout [URL]
    ) throws -> CKRecord {
        let record = existingRecord ?? CKRecord(
            recordType: Schema.memoryRecordType,
            recordID: CKRecord.ID(recordName: memoryRecordName(itemID: item.id))
        )
        record[Schema.itemID] = item.id.uuidString
        record[Schema.title] = item.title
        record[Schema.summary] = item.insight.summary
        record[Schema.tags] = item.insight.tags.joined(separator: " ")
        record[Schema.updatedAt] = item.updatedAt as NSDate

        let payloadURL = try temporaryAssetURL(pathExtension: "json")
        try encoder.encode(item).write(to: payloadURL, options: [.atomic])
        temporaryFiles.append(payloadURL)
        record[Schema.payload] = CKAsset(fileURL: payloadURL)
        return record
    }

    /// Per voice-memo plan §4: recordings larger than this stay on the origin device and
    /// only the transcript text syncs (m4a ≈ 0.5 MB/min, so the 10-minute cap keeps audio
    /// well under this; the guard is a safety net for imported or legacy audio).
    private static let maxAttachmentSyncBytes = 50 * 1_024 * 1_024

    private func attachmentRecords(for item: MemoryItem, existingRecords: [String: CKRecord]) -> [CKRecord] {
        item.attachments.compactMap { attachment in
            guard let localURL = attachment.localURL, fileManager.fileExists(atPath: localURL.path) else {
                return nil
            }

            if attachment.kind == .audio, attachmentByteCount(of: attachment, at: localURL) > Self.maxAttachmentSyncBytes {
                return nil
            }

            let recordName = attachmentRecordName(itemID: item.id, attachmentID: attachment.id)
            let record = existingRecords[recordName] ?? CKRecord(
                recordType: Schema.attachmentRecordType,
                recordID: CKRecord.ID(recordName: recordName)
            )
            record[Schema.itemID] = item.id.uuidString
            record[Schema.attachmentID] = attachment.id.uuidString
            record[Schema.filename] = attachment.filename
            record[Schema.updatedAt] = item.updatedAt as NSDate
            record[Schema.asset] = CKAsset(fileURL: localURL)
            return record
        }
    }

    private func attachmentByteCount(of attachment: CaptureAttachment, at url: URL) -> Int {
        if let byteCount = attachment.byteCount {
            return byteCount
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize ?? 0
    }

    private func fetchRecord(recordID: CKRecord.ID, desiredKeys: [String]?) async throws -> CKRecord? {
        try await fetchRecords(recordIDs: [recordID], desiredKeys: desiredKeys).first
    }

    private func fetchRecords(recordIDs: [CKRecord.ID], desiredKeys: [String]?) async throws -> [CKRecord] {
        guard !recordIDs.isEmpty else { return [] }

        let database = try privateDatabase()
        var records: [CKRecord] = []
        for batch in recordIDs.chunked(into: 200) {
            let results = try await database.records(for: batch, desiredKeys: desiredKeys)
            for result in results.values {
                switch result {
                case .success(let record):
                    records.append(record)
                case .failure(let error):
                    if let ckError = error as? CKError, ckError.code == .unknownItem {
                        continue
                    }
                    throw error
                }
            }
        }
        return records
    }

    private func modifyRecords(saving recordsToSave: [CKRecord], deleting recordIDsToDelete: [CKRecord.ID]) async throws {
        guard !recordsToSave.isEmpty || !recordIDsToDelete.isEmpty else { return }

        let database = try privateDatabase()
        let saveBatches = recordsToSave.chunked(into: 200)
        let deleteBatches = recordIDsToDelete.chunked(into: 200)
        let batchCount = max(saveBatches.count, deleteBatches.count)

        for index in 0..<batchCount {
            let saving = index < saveBatches.count ? saveBatches[index] : []
            let deleting = index < deleteBatches.count ? deleteBatches[index] : []
            guard !saving.isEmpty || !deleting.isEmpty else { continue }

            let result = try await database.modifyRecords(
                saving: saving,
                deleting: deleting,
                savePolicy: .changedKeys,
                atomically: false
            )

            if let error = firstError(in: result.saveResults) ?? firstError(in: result.deleteResults) {
                throw error
            }
        }
    }

    private func cloudContainer() throws -> CKContainer {
        guard let container else {
            throw CloudKitSyncError.simulatorUnavailable
        }
        return container
    }

    private func privateDatabase() throws -> CKDatabase {
        guard let database else {
            throw CloudKitSyncError.simulatorUnavailable
        }
        return database
    }

    private func firstError<T>(in results: [CKRecord.ID: Result<T, any Error>]) -> (any Error)? {
        results.values.compactMap { result in
            if case let .failure(error) = result {
                return error
            }
            return nil
        }.first
    }

    private func memoryRecordName(itemID: UUID) -> String {
        "memory-\(itemID.uuidString)"
    }

    private func attachmentRecordName(itemID: UUID, attachmentID: UUID) -> String {
        "attachment-\(itemID.uuidString)-\(attachmentID.uuidString)"
    }

    private func itemID(from record: CKRecord) -> UUID? {
        (record[Schema.itemID] as? String).flatMap(UUID.init(uuidString:))
    }

    private func temporaryAssetURL(pathExtension: String) throws -> URL {
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("MemClipCloudKitAssets", isDirectory: true)
        try ensureDirectory(directory)
        return directory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(pathExtension)
    }

    private func ensureDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func replaceItem(at destination: URL, with source: URL) throws {
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    private func itemVersions(_ items: [MemoryItem]) -> [MemoryItem.ID: Date] {
        Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.updatedAt) })
    }

}

private extension Array {
    nonisolated func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
