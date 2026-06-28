import AppIntents
import Foundation
import UIKit
import UniformTypeIdentifiers

struct ImportImageToMemClipIntent: AppIntent {
    static var title: LocalizedStringResource = "保存截图到 MemClip"
    static var description = IntentDescription("将截图或图片保存到 MemClip 并用 AI 自动识别。")
    static var supportedModes: IntentModes = .foreground

    @Parameter(
        title: "图片",
        description: "要保存到 MemClip 的截图或图片",
        supportedContentTypes: [.image],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var images: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("保存 \(\.$images) 到 MemClip")
    }

    init() {}

    func perform() async throws -> some IntentResult {
        let shareID = UUID()
        var attachments: [IntentCaptureAttachment] = []

        for (index, file) in images.enumerated() {
            let data = file.data
            let typeIdentifier = file.type?.identifier ?? UTType.png.identifier
            let suggestedName = file.filename

            guard let attachment = try? writeImageToAppGroup(
                data: data,
                shareID: shareID,
                typeIdentifier: typeIdentifier,
                suggestedName: suggestedName,
                index: index
            ) else { continue }
            attachments.append(attachment)
        }

        guard !attachments.isEmpty else { return .result() }

        try writePendingSharePayload(id: shareID, attachments: attachments)

        await MainActor.run {
            MemClipIntentRouter.shared.enqueueImageImport(shareID)
        }

        return .result()
    }
}

// MARK: - App Group I/O

nonisolated private let _appGroupIdentifier = "group.benef1t.MemClip"
nonisolated private let _pendingShareDirectoryName = "PendingShares"

nonisolated private func pendingImageShareDirectory() throws -> URL {
    guard let containerURL = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: _appGroupIdentifier
    ) else {
        throw URLError(.cannotCreateFile)
    }
    let directory = containerURL.appendingPathComponent(_pendingShareDirectoryName, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

nonisolated private func pendingImageAttachmentDirectory(for id: UUID) throws -> URL {
    let directory = try pendingImageShareDirectory().appendingPathComponent(id.uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

nonisolated private func writeImageToAppGroup(
    data: Data,
    shareID: UUID,
    typeIdentifier: String,
    suggestedName: String,
    index: Int
) throws -> IntentCaptureAttachment {
    let (finalData, finalTypeIdentifier) = intentConvertToAPICompatibleFormat(data: data, typeIdentifier: typeIdentifier)
    let directory = try pendingImageAttachmentDirectory(for: shareID)
    let filename = intentUniqueFilename(
        for: intentImageFilename(suggestedName: suggestedName, typeIdentifier: finalTypeIdentifier, index: index),
        in: directory
    )
    let fileURL = directory.appendingPathComponent(filename)
    try finalData.write(to: fileURL, options: [.atomic])

    return IntentCaptureAttachment(
        kind: .screenshot,
        filename: filename,
        localPath: fileURL.path,
        uniformTypeIdentifier: finalTypeIdentifier,
        byteCount: finalData.count
    )
}

nonisolated private func writePendingSharePayload(id: UUID, attachments: [IntentCaptureAttachment]) throws {
    let directory = try pendingImageShareDirectory()
    let payload = IntentPendingSharePayload(
        id: id,
        createdAt: Date(),
        sourceAppName: nil,
        text: "",
        url: nil,
        attachments: attachments
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let encoded = try encoder.encode(payload)
    let fileURL = directory.appendingPathComponent("\(id.uuidString).json")
    try encoded.write(to: fileURL, options: [.atomic])
}

// MARK: - Image format helpers

nonisolated private func intentConvertToAPICompatibleFormat(data: Data, typeIdentifier: String) -> (Data, String) {
    let resolved = intentImageTypeIdentifier(for: data, fallback: typeIdentifier)
    let apiCompatible = [UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier, "org.webmproject.webp"]
    if apiCompatible.contains(resolved) {
        return (data, resolved)
    }
    // HEIC/HEIF or unknown → convert to JPEG via UIImage
    if let image = UIImage(data: data), let jpegData = image.jpegData(compressionQuality: 0.9) {
        return (jpegData, UTType.jpeg.identifier)
    }
    return (data, resolved)
}

nonisolated private func intentImageTypeIdentifier(for data: Data, fallback: String) -> String {
    let bytes = [UInt8](data.prefix(12))
    if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return UTType.png.identifier }
    if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return UTType.jpeg.identifier }
    if bytes.count >= 12, String(bytes: bytes[4..<8], encoding: .ascii) == "ftyp" { return UTType.heic.identifier }
    return fallback
}

nonisolated private func intentImageFilename(suggestedName: String, typeIdentifier: String, index: Int) -> String {
    let fileExtension = UTType(typeIdentifier)?.preferredFilenameExtension ?? "png"
    let rawBase = (suggestedName as NSString).deletingPathExtension
    let cleanedBase = intentSanitizedFilename(rawBase)
    let fallbackBase = cleanedBase.isEmpty ? "screenshot" : cleanedBase
    let base = index == 0 ? fallbackBase : "\(fallbackBase)-\(index + 1)"
    return "\(base).\(fileExtension)"
}

nonisolated private func intentSanitizedFilename(_ value: String) -> String {
    let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        .union(.newlines)
        .union(.controlCharacters)
    return value
        .components(separatedBy: invalidCharacters)
        .joined(separator: "-")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

nonisolated private func intentUniqueFilename(for filename: String, in directory: URL) -> String {
    let base = (filename as NSString).deletingPathExtension
    let fileExtension = (filename as NSString).pathExtension
    var candidate = filename
    var suffix = 2
    while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
        candidate = fileExtension.isEmpty ? "\(base)-\(suffix)" : "\(base)-\(suffix).\(fileExtension)"
        suffix += 1
    }
    return candidate
}

// MARK: - Codable payload (must match URLShareViewController's PendingSharePayload exactly)

nonisolated private struct IntentPendingSharePayload: Encodable {
    var id: UUID
    var createdAt: Date
    var sourceAppName: String?
    var text: String
    var url: URL?
    var attachments: [IntentCaptureAttachment]
}

nonisolated private struct IntentCaptureAttachment: Encodable {
    var id = UUID()
    var kind: IntentAttachmentKind
    var filename: String
    var localPath: String?
    var originalURL: URL?
    var uniformTypeIdentifier: String?
    var byteCount: Int?
    var extractedText: String?
}

nonisolated private enum IntentAttachmentKind: String, Encodable {
    case screenshot
}
