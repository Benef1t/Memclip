import CloudKit
import Foundation

struct CloudKitDiagnosticReport {
    var generatedAt: Date
    var containerIdentifier: String
    var accountStatus: CloudKitDiagnosticAccountStatus
    var localStore: CloudKitLocalStoreDiagnostic
    var localMemoryCount: Int
    var remoteMemoryRecordCount: Int
    var manifest: CloudKitManifestDiagnostic
    var appSettingsStatus: CloudKitAppSettingsDiagnostic
    var localOnlyItems: [CloudKitDiagnosticMemorySummary]
    var remoteOnlyItems: [CloudKitDiagnosticMemorySummary]
    var remoteRecordsWithoutItemID: [String]
    var errorMessages: [String]
}

struct CloudKitLocalStoreDiagnostic {
    var storeDirectoryPath: String
    var databasePath: String
    var storeByteCount: Int64
    var databaseByteCount: Int64
}

struct CloudKitAppSettingsDiagnostic {
    var exists: Bool
    var isReadable: Bool
    var updatedAt: Date?
    var providerLabel: String?
    var model: String?
    var errorMessage: String?

    static let missing = CloudKitAppSettingsDiagnostic(
        exists: false,
        isReadable: false,
        updatedAt: nil,
        providerLabel: nil,
        model: nil,
        errorMessage: nil
    )

    var statusTitle: String {
        if let errorMessage {
            return errorMessage
        }

        guard exists else {
            return String(localized: "AppSettings 不存在")
        }

        guard isReadable else {
            return String(localized: "AppSettings 无法读取")
        }

        return String(localized: "AppSettings 存在且可读取")
    }
}

struct CloudKitManifestDiagnostic {
    var exists: Bool
    var isReadable: Bool
    var version: Int?
    var updatedAt: Date?
    var memoryRecordNames: [String]
    var attachmentRecordNames: [String]
    var memoryRecordCount: Int
    var attachmentRecordCount: Int
    var didCompareRemoteMemoryRecords: Bool
    var missingMemoryRecordNames: [String]
    var unmanifestedMemoryRecordNames: [String]
    var errorMessage: String?

    static let missing = CloudKitManifestDiagnostic(
        exists: false,
        isReadable: false,
        version: nil,
        updatedAt: nil,
        memoryRecordNames: [],
        attachmentRecordNames: [],
        memoryRecordCount: 0,
        attachmentRecordCount: 0,
        didCompareRemoteMemoryRecords: false,
        missingMemoryRecordNames: [],
        unmanifestedMemoryRecordNames: [],
        errorMessage: nil
    )

    var statusTitle: String {
        if let errorMessage {
            return errorMessage
        }

        guard exists else {
            return String(localized: "Manifest 不存在")
        }

        guard isReadable else {
            return String(localized: "Manifest 无法读取")
        }

        guard didCompareRemoteMemoryRecords else {
            return String(localized: "Manifest 存在，可读取")
        }

        if missingMemoryRecordNames.isEmpty && unmanifestedMemoryRecordNames.isEmpty {
            return String(localized: "Manifest 存在且内容一致")
        }

        return String(localized: "Manifest 存在，但和实际记录不一致")
    }
}

struct CloudKitDiagnosticMemorySummary: Identifiable, Equatable {
    var id: UUID
    var title: String
    var updatedAt: Date
    var recordName: String
}

enum CloudKitDiagnosticAccountStatus: Equatable {
    case available
    case noAccount
    case restricted
    case temporarilyUnavailable
    case couldNotDetermine
    case simulatorUnavailable
    case unknown(String)

    var isAvailable: Bool {
        self == .available
    }

    var title: String {
        switch self {
        case .available:
            String(localized: "iCloud 账户可用")
        case .noAccount:
            String(localized: "未登录 iCloud")
        case .restricted:
            String(localized: "iCloud 账户受限")
        case .temporarilyUnavailable:
            String(localized: "iCloud 暂时不可用")
        case .couldNotDetermine:
            String(localized: "无法确认 iCloud 账户")
        case .simulatorUnavailable:
            String(localized: "模拟器无法验证 CloudKit")
        case .unknown:
            String(localized: "未知 iCloud 状态")
        }
    }

    var detail: String {
        switch self {
        case .available:
            String(localized: "当前 iCloud 账户可以访问 CloudKit 私有数据库。")
        case .noAccount:
            String(localized: "当前设备没有登录 iCloud，CloudKit 私有数据库不可用。")
        case .restricted:
            String(localized: "系统限制了当前 iCloud 账户的 CloudKit 访问。")
        case .temporarilyUnavailable:
            String(localized: "CloudKit 暂时不可用，请稍后重试。")
        case .couldNotDetermine:
            String(localized: "无法确认当前 iCloud 账户状态。")
        case .simulatorUnavailable:
            String(localized: "模拟器构建无法验证 CloudKit 同步，请在已登录 iCloud 的真机上测试。")
        case let .unknown(message):
            message
        }
    }
}

final class CloudKitDiagnosticService {
    private enum Schema {
        static let manifestRecordName = "memory-manifest"
        static let appSettingsRecordName = "app-settings"
        static let itemID = "itemID"
        static let title = "title"
        static let updatedAt = "updatedAt"
        static let payload = "payload"
    }

    private struct ManifestPayload: Codable {
        var version: Int
        var updatedAt: Date
        var memoryRecordNames: [String]
        var attachmentRecordNames: [String]
    }

    private let fileManager: FileManager
    private let repository: MemoryRepository
    private let containerIdentifier: String
    private let container: CKContainer?
    private let database: CKDatabase?
    private let decoder: JSONDecoder

    init(
        fileManager: FileManager = .default,
        containerIdentifier: String = AppConstants.cloudKitContainerIdentifier
    ) {
        self.fileManager = fileManager
        self.repository = MemoryRepository(fileManager: fileManager)
        self.containerIdentifier = containerIdentifier
        #if targetEnvironment(simulator)
        self.container = nil
        self.database = nil
        #else
        let container = CKContainer(identifier: containerIdentifier)
        self.container = container
        self.database = container.privateCloudDatabase
        #endif
        self.decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func checkAccountStatus() async -> CloudKitDiagnosticAccountStatus {
        guard let container else {
            return .simulatorUnavailable
        }

        do {
            let status = try await container.accountStatus()
            switch status {
            case .available:
                return .available
            case .noAccount:
                return .noAccount
            case .restricted:
                return .restricted
            case .temporarilyUnavailable:
                return .temporarilyUnavailable
            case .couldNotDetermine:
                return .couldNotDetermine
            @unknown default:
                return .unknown(String(describing: status))
            }
        } catch {
            return .unknown(error.localizedDescription)
        }
    }

    func fetchDiagnosticReport() async -> CloudKitDiagnosticReport {
        let localStore = localStoreDiagnostic()
        let localItems = repository.loadItems()
        let localSummaries = localItems.map(localSummary(for:))
        let accountStatus = await checkAccountStatus()
        var manifest = CloudKitManifestDiagnostic.missing
        var remoteSummaries: [CloudKitDiagnosticMemorySummary] = []
        var remoteRecordCount = 0
        var remoteRecordsWithoutItemID: [String] = []
        var appSettingsStatus = CloudKitAppSettingsDiagnostic.missing
        var errorMessages: [String] = []

        if accountStatus.isAvailable {
            do {
                manifest = try await fetchManifestDiagnostic()
            } catch {
                let message = String(format: String(localized: "Manifest 读取失败：%@"), error.localizedDescription)
                manifest = CloudKitManifestDiagnostic(
                    exists: true,
                    isReadable: false,
                    version: nil,
                    updatedAt: nil,
                    memoryRecordNames: [],
                    attachmentRecordNames: [],
                    memoryRecordCount: 0,
                    attachmentRecordCount: 0,
                    didCompareRemoteMemoryRecords: false,
                    missingMemoryRecordNames: [],
                    unmanifestedMemoryRecordNames: [],
                    errorMessage: message
                )
                errorMessages.append(message)
            }

            do {
                let recordIDs = manifest.memoryRecordNames.map { CKRecord.ID(recordName: $0) }
                let records = try await fetchRecordsByID(
                    recordIDs: recordIDs,
                    desiredKeys: [Schema.itemID, Schema.title, Schema.updatedAt]
                )
                remoteRecordCount = records.count
                let parsedRemoteSummaries = makeRemoteSummaries(from: records)
                remoteSummaries = parsedRemoteSummaries.summaries
                remoteRecordsWithoutItemID = parsedRemoteSummaries.recordsWithoutItemID
                manifest = reconcile(manifest: manifest, withRemoteRecords: records)
            } catch {
                errorMessages.append(String(format: String(localized: "远端 MemoryItem 查询失败：%@"), error.localizedDescription))
            }

            appSettingsStatus = await fetchAppSettingsDiagnostic()
        } else {
            errorMessages.append(accountStatus.detail)
        }

        if let manifestError = manifest.errorMessage, !errorMessages.contains(manifestError) {
            errorMessages.append(manifestError)
        }

        let diff = diffLocalAndRemote(localSummaries: localSummaries, remoteSummaries: remoteSummaries)

        return CloudKitDiagnosticReport(
            generatedAt: Date(),
            containerIdentifier: containerIdentifier,
            accountStatus: accountStatus,
            localStore: localStore,
            localMemoryCount: localSummaries.count,
            remoteMemoryRecordCount: remoteRecordCount,
            manifest: manifest,
            appSettingsStatus: appSettingsStatus,
            localOnlyItems: diff.localOnly,
            remoteOnlyItems: diff.remoteOnly,
            remoteRecordsWithoutItemID: remoteRecordsWithoutItemID,
            errorMessages: errorMessages
        )
    }

    private func fetchAppSettingsDiagnostic() async -> CloudKitAppSettingsDiagnostic {
        do {
            guard
                let record = try await fetchRecord(
                    recordID: CKRecord.ID(recordName: Schema.appSettingsRecordName),
                    desiredKeys: [Schema.payload, Schema.updatedAt]
                )
            else {
                return .missing
            }

            guard
                let payloadAsset = record[Schema.payload] as? CKAsset,
                let payloadURL = payloadAsset.fileURL
            else {
                return CloudKitAppSettingsDiagnostic(
                    exists: true,
                    isReadable: false,
                    updatedAt: date(from: record[Schema.updatedAt]) ?? record.modificationDate,
                    providerLabel: nil,
                    model: nil,
                    errorMessage: String(localized: "AppSettings payload 缺失。")
                )
            }

            let payload = try decoder.decode(AppSettingsCloudPayload.self, from: Data(contentsOf: payloadURL))
            let configuration = payload.aiProviderConfiguration
            return CloudKitAppSettingsDiagnostic(
                exists: true,
                isReadable: true,
                updatedAt: payload.updatedAt,
                providerLabel: configuration.provider.shortLabel,
                model: configuration.model(for: configuration.provider),
                errorMessage: nil
            )
        } catch {
            return CloudKitAppSettingsDiagnostic(
                exists: true,
                isReadable: false,
                updatedAt: nil,
                providerLabel: nil,
                model: nil,
                errorMessage: String(format: String(localized: "AppSettings 读取失败：%@"), error.localizedDescription)
            )
        }
    }

    private func fetchManifestDiagnostic() async throws -> CloudKitManifestDiagnostic {
        guard let record = try await fetchRecord(
            recordID: CKRecord.ID(recordName: Schema.manifestRecordName),
            desiredKeys: [Schema.payload]
        ) else {
            return .missing
        }

        guard
            let payloadAsset = record[Schema.payload] as? CKAsset,
            let payloadURL = payloadAsset.fileURL
        else {
            return CloudKitManifestDiagnostic(
                exists: true,
                isReadable: false,
                version: nil,
                updatedAt: nil,
                memoryRecordNames: [],
                attachmentRecordNames: [],
                memoryRecordCount: 0,
                attachmentRecordCount: 0,
                didCompareRemoteMemoryRecords: false,
                missingMemoryRecordNames: [],
                unmanifestedMemoryRecordNames: [],
                errorMessage: String(localized: "Manifest payload 缺失。")
            )
        }

        let payload = try decoder.decode(ManifestPayload.self, from: Data(contentsOf: payloadURL))
        return CloudKitManifestDiagnostic(
            exists: true,
            isReadable: true,
            version: payload.version,
            updatedAt: payload.updatedAt,
            memoryRecordNames: payload.memoryRecordNames,
            attachmentRecordNames: payload.attachmentRecordNames,
            memoryRecordCount: payload.memoryRecordNames.count,
            attachmentRecordCount: payload.attachmentRecordNames.count,
            didCompareRemoteMemoryRecords: false,
            missingMemoryRecordNames: [],
            unmanifestedMemoryRecordNames: [],
            errorMessage: nil
        )
    }

    private func reconcile(
        manifest: CloudKitManifestDiagnostic,
        withRemoteRecords records: [CKRecord]
    ) -> CloudKitManifestDiagnostic {
        guard manifest.exists, manifest.isReadable else {
            return manifest
        }

        var reconciled = manifest
        let manifestMemoryNames = Set(manifest.memoryRecordNames)
        let actualMemoryNames = Set(records.map(\.recordID.recordName))
        reconciled.didCompareRemoteMemoryRecords = true
        reconciled.missingMemoryRecordNames = manifestMemoryNames.subtracting(actualMemoryNames).sorted()
        reconciled.unmanifestedMemoryRecordNames = actualMemoryNames.subtracting(manifestMemoryNames).sorted()
        return reconciled
    }

    private func fetchRecord(recordID: CKRecord.ID, desiredKeys: [String]?) async throws -> CKRecord? {
        try await fetchRecordsByID(recordIDs: [recordID], desiredKeys: desiredKeys).first
    }

    private func fetchRecordsByID(recordIDs: [CKRecord.ID], desiredKeys: [String]?) async throws -> [CKRecord] {
        guard !recordIDs.isEmpty else { return [] }
        guard let database else {
            throw CloudKitSyncError.simulatorUnavailable
        }

        var records: [CKRecord] = []
        for startIndex in stride(from: 0, to: recordIDs.count, by: 200) {
            let endIndex = min(startIndex + 200, recordIDs.count)
            let batch = Array(recordIDs[startIndex..<endIndex])
            let results = try await database.records(for: batch, desiredKeys: desiredKeys)
            for result in results.values {
                switch result {
                case let .success(record):
                    records.append(record)
                case let .failure(error):
                    if let ckError = error as? CKError, ckError.code == CKError.Code.unknownItem {
                        continue
                    }
                    throw error
                }
            }
        }
        return records
    }

    private func localSummary(for item: MemoryItem) -> CloudKitDiagnosticMemorySummary {
        CloudKitDiagnosticMemorySummary(
            id: item.id,
            title: item.title,
            updatedAt: item.updatedAt,
            recordName: memoryRecordName(itemID: item.id)
        )
    }

    private func makeRemoteSummaries(
        from records: [CKRecord]
    ) -> (summaries: [CloudKitDiagnosticMemorySummary], recordsWithoutItemID: [String]) {
        var summaries: [CloudKitDiagnosticMemorySummary] = []
        var recordsWithoutItemID: [String] = []

        for record in records {
            guard let id = itemID(from: record) ?? itemID(fromRecordName: record.recordID.recordName) else {
                recordsWithoutItemID.append(record.recordID.recordName)
                continue
            }

            summaries.append(
                CloudKitDiagnosticMemorySummary(
                    id: id,
                    title: (record[Schema.title] as? String) ?? String(localized: "未命名记忆"),
                    updatedAt: date(from: record[Schema.updatedAt]) ?? record.modificationDate ?? .distantPast,
                    recordName: record.recordID.recordName
                )
            )
        }

        return (summaries, recordsWithoutItemID.sorted())
    }

    private func diffLocalAndRemote(
        localSummaries: [CloudKitDiagnosticMemorySummary],
        remoteSummaries: [CloudKitDiagnosticMemorySummary]
    ) -> (localOnly: [CloudKitDiagnosticMemorySummary], remoteOnly: [CloudKitDiagnosticMemorySummary]) {
        let localByID = dictionaryByID(localSummaries)
        let remoteByID = dictionaryByID(remoteSummaries)
        let localIDs = Set(localByID.keys)
        let remoteIDs = Set(remoteByID.keys)
        let localOnly = localIDs.subtracting(remoteIDs)
            .compactMap { localByID[$0] }
            .sorted { $0.updatedAt > $1.updatedAt }
        let remoteOnly = remoteIDs.subtracting(localIDs)
            .compactMap { remoteByID[$0] }
            .sorted { $0.updatedAt > $1.updatedAt }
        return (localOnly, remoteOnly)
    }

    private func dictionaryByID(
        _ summaries: [CloudKitDiagnosticMemorySummary]
    ) -> [UUID: CloudKitDiagnosticMemorySummary] {
        summaries.reduce(into: [:]) { result, summary in
            result[summary.id] = summary
        }
    }

    private func localStoreDiagnostic() -> CloudKitLocalStoreDiagnostic {
        do {
            let storeDirectory = try MemClipStoragePaths.storeDirectory(fileManager: fileManager)
            let databaseURL = storeDirectory.appendingPathComponent("MemClip.sqlite")
            return CloudKitLocalStoreDiagnostic(
                storeDirectoryPath: storeDirectory.path,
                databasePath: databaseURL.path,
                storeByteCount: byteCount(at: storeDirectory),
                databaseByteCount: byteCount(at: databaseURL)
            )
        } catch {
            return CloudKitLocalStoreDiagnostic(
                storeDirectoryPath: error.localizedDescription,
                databasePath: "",
                storeByteCount: 0,
                databaseByteCount: 0
            )
        }
    }

    private func byteCount(at url: URL) -> Int64 {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return 0
        }

        if !isDirectory.boolValue {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(values?.fileSize ?? 0)
        }

        guard
            let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if values?.isDirectory == true {
                continue
            }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }

    private func memoryRecordName(itemID: UUID) -> String {
        "memory-\(itemID.uuidString)"
    }

    private func itemID(from record: CKRecord) -> UUID? {
        (record[Schema.itemID] as? String).flatMap(UUID.init(uuidString:))
    }

    private func itemID(fromRecordName recordName: String) -> UUID? {
        guard recordName.hasPrefix("memory-") else {
            return nil
        }
        return UUID(uuidString: String(recordName.dropFirst("memory-".count)))
    }

    private func date(from value: Any?) -> Date? {
        if let date = value as? Date {
            return date
        }
        if let date = value as? NSDate {
            return date as Date
        }
        return nil
    }
}
