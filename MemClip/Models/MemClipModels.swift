import Foundation

enum AppConstants {
    static let appGroupIdentifier = "group.benef1t.MemClip"
    static let storeDirectoryName = "MemClipStore"
    static let memoryStoreFileName = "memories.json"
    static let pendingShareDirectoryName = "PendingShares"
    static let attachmentDirectoryName = "Attachments"
}

enum MemorySourceKind: String, Codable, CaseIterable, Identifiable {
    case shareExtension
    case screenshot
    case url
    case text
    case image
    case file
    case pasteboard
    case manual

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
        }
    }
}

enum CaptureQuality: String, Codable {
    case originalAttachment
    case extractedWebContent
    case screenshotOCR
    case textOnly
    case limitedThumbnail
    case unknown

    var label: String {
        switch self {
        case .originalAttachment: String(localized: "原始附件")
        case .extractedWebContent: String(localized: "网页提取")
        case .screenshotOCR: String(localized: "截图 OCR")
        case .textOnly: String(localized: "文本")
        case .limitedThumbnail: String(localized: "缩略图受限")
        case .unknown: String(localized: "待判断")
        }
    }
}

enum ProcessingStatus: String, Codable {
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

enum AttachmentKind: String, Codable {
    case image
    case screenshot
    case pdf
    case text
    case webArchive
    case remoteImage
    case file

    var label: String {
        switch self {
        case .image: String(localized: "图片")
        case .screenshot: String(localized: "截图")
        case .pdf: "PDF"
        case .text: String(localized: "文本")
        case .webArchive: String(localized: "网页")
        case .remoteImage: String(localized: "远程图片")
        case .file: String(localized: "文件")
        }
    }
}

struct CaptureAttachment: Identifiable, Codable, Hashable {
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
        return URL(fileURLWithPath: localPath)
    }
}

struct AIInsight: Codable, Hashable {
    var summary: String
    var structuredMarkdown: String?
    var keyPoints: [String]
    var entities: [String]
    var tags: [String]
    var suggestedCollections: [String]
    var limitations: [String]

    static let empty = AIInsight(
        summary: "",
        structuredMarkdown: nil,
        keyPoints: [],
        entities: [],
        tags: [],
        suggestedCollections: [],
        limitations: []
    )
}

struct MemoryItem: Identifiable, Codable, Hashable {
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
        userNotes: String = ""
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
    }

    var searchableText: String {
        ([title, rawText, normalizedText, userNotes, sourceURL?.absoluteString ?? ""] +
         insight.tags +
         insight.keyPoints +
         insight.entities +
         insight.suggestedCollections +
         attachments.map(\.filename))
        .joined(separator: " ")
    }
}

struct MemoryCollection: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var itemCount: Int
    var tags: [String]
    var latestDate: Date?
}

struct QAResponse: Identifiable, Hashable {
    var id = UUID()
    var question: String
    var answer: String
    var citations: [MemoryItem]
}

struct PendingSharePayload: Identifiable, Codable, Hashable {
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
    var isWebURL: Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
