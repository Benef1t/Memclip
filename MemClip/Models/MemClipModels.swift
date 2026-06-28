import Foundation

nonisolated enum AppConstants {
    static let appGroupIdentifier = "group.benef1t.MemClip"
    static let isAppGroupSharingEnabled = true
    static let isCloudKitSyncAvailable = true
    static let defaultCloudKitSyncEnabled = true
    static let cloudKitContainerIdentifier = "iCloud.benef1t.MemClip"
    static let storeDirectoryName = "MemClipStore"
    static let pendingShareDirectoryName = "PendingShares"
    static let attachmentDirectoryName = "Attachments"
}

nonisolated enum MemClipStoragePaths {
    static func storeDirectory(fileManager: FileManager = .default) throws -> URL {
        let base: URL
        if AppConstants.isAppGroupSharingEnabled,
           let sharedURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier) {
            base = sharedURL
        } else {
            base = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
        }

        let directory = base.appendingPathComponent(AppConstants.storeDirectoryName, isDirectory: true)
        try ensureDirectory(directory, fileManager: fileManager)
        return directory
    }

    static func attachmentDirectory(for itemID: UUID, fileManager: FileManager = .default) throws -> URL {
        let directory = try storeDirectory(fileManager: fileManager)
            .appendingPathComponent(AppConstants.attachmentDirectoryName, isDirectory: true)
            .appendingPathComponent(itemID.uuidString, isDirectory: true)
        try ensureDirectory(directory, fileManager: fileManager)
        return directory
    }

    static func attachmentRelativePath(itemID: UUID, filename: String) -> String {
        [
            AppConstants.attachmentDirectoryName,
            itemID.uuidString,
            filename
        ].joined(separator: "/")
    }

    static func localURL(forStoredPath localPath: String, fileManager: FileManager = .default) -> URL? {
        if localPath.hasPrefix("/") {
            return URL(fileURLWithPath: localPath)
        }

        return try? storeDirectory(fileManager: fileManager).appendingPathComponent(localPath)
    }

    private static func ensureDirectory(_ url: URL, fileManager: FileManager) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

nonisolated enum CloudSyncStatus: Equatable {
    case idle
    case syncing
    case synced(Date)
    case disabled
    case unavailable(String)
    case failed(String)

    var title: String {
        switch self {
        case .idle:
            String(localized: "CloudKit 等待同步")
        case .syncing:
            String(localized: "正在同步 CloudKit")
        case .synced:
            String(localized: "已同步到 CloudKit")
        case .disabled:
            String(localized: "CloudKit 同步已关闭")
        case .unavailable:
            String(localized: "CloudKit 不可用")
        case .failed:
            String(localized: "CloudKit 同步失败")
        }
    }

    var detail: String {
        switch self {
        case .idle:
            String(localized: "识别后的记忆会在 CloudKit 可用时自动同步。")
        case .syncing:
            String(localized: "正在同步已识别记忆和本地附件。")
        case let .synced(date):
            String(format: String(localized: "最近同步：%@"), date.formatted(date: .omitted, time: .shortened))
        case .disabled:
            String(localized: "打开开关后才会同步。")
        case let .unavailable(message), let .failed(message):
            message
        }
    }

    var systemImage: String {
        switch self {
        case .idle:
            "icloud"
        case .syncing:
            "icloud.and.arrow.up"
        case .synced:
            "checkmark.icloud.fill"
        case .disabled:
            "icloud.slash"
        case .unavailable:
            "icloud.slash"
        case .failed:
            "exclamationmark.icloud"
        }
    }
}

nonisolated enum MemorySourceKind: String, Codable, CaseIterable, Identifiable {
    case shareExtension
    case screenshot
    case url
    case text
    case image
    case file
    case pasteboard
    case manual
    case voice

    var id: String { rawValue }

    var label: String {
        switch self {
        case .shareExtension: String(localized: "分享导入")
        case .screenshot: String(localized: "截图")
        case .url: String(localized: "链接")
        case .text: String(localized: "文本")
        case .image: String(localized: "图片")
        case .file: String(localized: "文件")
        case .pasteboard: String(localized: "剪贴板")
        case .manual: String(localized: "手动")
        case .voice: String(localized: "语音")
        }
    }

    var systemImage: String {
        switch self {
        case .shareExtension: "square.and.arrow.down"
        case .screenshot: "camera.viewfinder"
        case .url: "link"
        case .text: "text.alignleft"
        case .image: "photo"
        case .file: "doc"
        case .pasteboard: "clipboard"
        case .manual: "square.and.pencil"
        case .voice: "waveform"
        }
    }
}

nonisolated enum CaptureQuality: String, Codable {
    case originalAttachment
    case extractedWebContent
    case videoTranscript
    case screenshotOCR
    case textOnly
    case limitedThumbnail
    case voiceTranscript
    case unknown

    var label: String {
        switch self {
        case .originalAttachment: String(localized: "原始附件")
        case .extractedWebContent: String(localized: "网页提取")
        case .videoTranscript: String(localized: "视频字幕")
        case .screenshotOCR: String(localized: "截图 OCR")
        case .textOnly: String(localized: "文本")
        case .limitedThumbnail: String(localized: "缩略图受限")
        case .voiceTranscript: String(localized: "语音转写")
        case .unknown: String(localized: "待判断")
        }
    }
}

nonisolated enum VideoSummaryMode: String, Codable, CaseIterable, Identifiable {
    case brief
    case detailed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .brief: String(localized: "简要总结")
        case .detailed: String(localized: "详细总结")
        }
    }

    var systemImage: String {
        switch self {
        case .brief: "text.badge.checkmark"
        case .detailed: "list.bullet.rectangle"
        }
    }
}

nonisolated enum ProcessingStatus: String, Codable {
    case pending
    case awaitingConfirmation
    case extracting
    case ready
    case needsReview
    case failed

    var label: String {
        switch self {
        case .pending: String(localized: "等待处理")
        case .awaitingConfirmation: String(localized: "等待确认")
        case .extracting: String(localized: "正在识别")
        case .ready: String(localized: "已整理")
        case .needsReview: String(localized: "需要确认")
        case .failed: String(localized: "处理失败")
        }
    }
}

nonisolated enum AttachmentKind: String, Codable {
    case image
    case screenshot
    case pdf
    case text
    case webArchive
    case remoteImage
    case file
    case audio

    var label: String {
        switch self {
        case .image: String(localized: "图片")
        case .screenshot: String(localized: "截图")
        case .pdf: "PDF"
        case .text: String(localized: "文本")
        case .webArchive: String(localized: "网页")
        case .remoteImage: String(localized: "远程图片")
        case .file: String(localized: "文件")
        case .audio: String(localized: "录音")
        }
    }
}

nonisolated struct CaptureAttachment: Identifiable, Codable, Hashable {
    var id: UUID
    var kind: AttachmentKind
    var filename: String
    var localPath: String?
    var originalURL: URL?
    var uniformTypeIdentifier: String?
    var byteCount: Int?
    var extractedText: String?

    init(
        id: UUID = UUID(),
        kind: AttachmentKind,
        filename: String,
        localPath: String? = nil,
        originalURL: URL? = nil,
        uniformTypeIdentifier: String? = nil,
        byteCount: Int? = nil,
        extractedText: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.filename = filename
        self.localPath = localPath
        self.originalURL = originalURL
        self.uniformTypeIdentifier = uniformTypeIdentifier
        self.byteCount = byteCount
        self.extractedText = extractedText
    }

    var localURL: URL? {
        guard let localPath else { return nil }
        return MemClipStoragePaths.localURL(forStoredPath: localPath)
    }
}

nonisolated struct AIInsight: Codable, Hashable {
    var summary: String
    var structuredMarkdown: String?
    var entities: [String]
    var tags: [String]
    var limitations: [String]

    static let empty = AIInsight(
        summary: "",
        structuredMarkdown: nil,
        entities: [],
        tags: [],
        limitations: []
    )
}

nonisolated enum FollowUpInputMode: String, Codable, Hashable {
    case text
    case voice
}

nonisolated enum FollowUpTranscriptSource: String, Codable, Hashable {
    case manual
    case appleSpeech
    case openAITranscription
}

nonisolated struct MemoryFollowUp: Identifiable, Codable, Hashable {
    var id: UUID
    var question: String
    var answer: String
    var createdAt: Date
    var inputMode: FollowUpInputMode
    var transcriptSource: FollowUpTranscriptSource
    var transcriptConfidence: Double?

    init(
        id: UUID = UUID(),
        question: String,
        answer: String,
        createdAt: Date = Date(),
        inputMode: FollowUpInputMode,
        transcriptSource: FollowUpTranscriptSource,
        transcriptConfidence: Double? = nil
    ) {
        self.id = id
        self.question = question
        self.answer = answer
        self.createdAt = createdAt
        self.inputMode = inputMode
        self.transcriptSource = transcriptSource
        self.transcriptConfidence = transcriptConfidence
    }
}

nonisolated struct MemoryFollowUpRequest: Hashable {
    var question: String
    var inputMode: FollowUpInputMode
    var transcriptSource: FollowUpTranscriptSource
    var transcriptConfidence: Double?

    init(
        question: String,
        inputMode: FollowUpInputMode = .text,
        transcriptSource: FollowUpTranscriptSource = .manual,
        transcriptConfidence: Double? = nil
    ) {
        self.question = question
        self.inputMode = inputMode
        self.transcriptSource = transcriptSource
        self.transcriptConfidence = transcriptConfidence
    }
}

nonisolated struct MemoryItem: Identifiable, Codable, Hashable {
    var id: UUID
    var createdAt: Date
    var updatedAt: Date
    var title: String
    var sourceKind: MemorySourceKind
    var captureQuality: CaptureQuality
    var sourceURL: URL?
    var sourceAppName: String?
    var rawText: String
    var normalizedText: String
    var attachments: [CaptureAttachment]
    var insight: AIInsight
    var status: ProcessingStatus
    var userNotes: String
    var videoSummaryMode: VideoSummaryMode?
    var followUps: [MemoryFollowUp]

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        title: String = "未命名记忆",
        sourceKind: MemorySourceKind,
        captureQuality: CaptureQuality = .unknown,
        sourceURL: URL? = nil,
        sourceAppName: String? = nil,
        rawText: String = "",
        normalizedText: String = "",
        attachments: [CaptureAttachment] = [],
        insight: AIInsight = .empty,
        status: ProcessingStatus = .pending,
        userNotes: String = "",
        videoSummaryMode: VideoSummaryMode? = nil,
        followUps: [MemoryFollowUp] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.title = title
        self.sourceKind = sourceKind
        self.captureQuality = captureQuality
        self.sourceURL = sourceURL
        self.sourceAppName = sourceAppName
        self.rawText = rawText
        self.normalizedText = normalizedText
        self.attachments = attachments
        self.insight = insight
        self.status = status
        self.userNotes = userNotes
        self.videoSummaryMode = videoSummaryMode
        self.followUps = followUps
    }

    var searchableText: String {
        ([title, rawText, normalizedText, userNotes, sourceURL?.absoluteString ?? "", insight.summary, insight.structuredMarkdown ?? ""] +
         insight.tags +
         insight.entities +
         insight.limitations +
         followUps.flatMap { [$0.question, $0.answer] } +
         attachments.flatMap { [$0.filename, $0.extractedText ?? ""] })
        .joined(separator: " ")
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case createdAt
        case updatedAt
        case title
        case sourceKind
        case captureQuality
        case sourceURL
        case sourceAppName
        case rawText
        case normalizedText
        case attachments
        case insight
        case status
        case userNotes
        case videoSummaryMode
        case followUps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallbackCreatedAt = Date()

        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? fallbackCreatedAt
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? String(localized: "未命名记忆")
        sourceKind = try container.decodeIfPresent(MemorySourceKind.self, forKey: .sourceKind) ?? .manual
        captureQuality = try container.decodeIfPresent(CaptureQuality.self, forKey: .captureQuality) ?? .unknown
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        sourceAppName = try container.decodeIfPresent(String.self, forKey: .sourceAppName)
        rawText = try container.decodeIfPresent(String.self, forKey: .rawText) ?? ""
        normalizedText = try container.decodeIfPresent(String.self, forKey: .normalizedText) ?? ""
        attachments = try container.decodeIfPresent([CaptureAttachment].self, forKey: .attachments) ?? []
        insight = try container.decodeIfPresent(AIInsight.self, forKey: .insight) ?? .empty
        status = try container.decodeIfPresent(ProcessingStatus.self, forKey: .status) ?? .ready
        userNotes = try container.decodeIfPresent(String.self, forKey: .userNotes) ?? ""
        videoSummaryMode = try container.decodeIfPresent(VideoSummaryMode.self, forKey: .videoSummaryMode)
        followUps = try container.decodeIfPresent([MemoryFollowUp].self, forKey: .followUps) ?? []
    }
}

nonisolated struct QAResponse: Identifiable, Hashable {
    var id = UUID()
    var question: String
    var answer: String
    var citations: [MemoryItem]
}

nonisolated struct PendingSharePayload: Identifiable, Codable, Hashable {
    var id: UUID
    var createdAt: Date
    var sourceAppName: String?
    var text: String
    var url: URL?
    var attachments: [CaptureAttachment]

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        sourceAppName: String? = nil,
        text: String = "",
        url: URL? = nil,
        attachments: [CaptureAttachment] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sourceAppName = sourceAppName
        self.text = text
        self.url = url
        self.attachments = attachments
    }
}

extension URL {
    nonisolated var isWebURL: Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}

extension Array where Element == MemoryItem {
    /// Merges two item collections using last-writer-wins by updatedAt.
    nonisolated func merged(with other: [MemoryItem]) -> [MemoryItem] {
        var byID = Dictionary(uniqueKeysWithValues: map { ($0.id, $0) })
        for item in other {
            if let existing = byID[item.id], existing.updatedAt > item.updatedAt { continue }
            byID[item.id] = item
        }
        return Array(byID.values).sorted { $0.updatedAt > $1.updatedAt }
    }
}
