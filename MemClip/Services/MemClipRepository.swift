import Foundation
import UniformTypeIdentifiers

final class MemoryRepository {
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

    func loadItems() -> [MemoryItem] {
        do {
            let url = try storeFileURL()
            guard fileManager.fileExists(atPath: url.path) else { return [] }
            let data = try Data(contentsOf: url)
            return try decoder.decode([MemoryItem].self, from: data)
                .sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            print("Failed to load memories: \(error)")
            return []
        }
    }

    func saveItems(_ items: [MemoryItem]) {
        do {
            let url = try storeFileURL()
            try ensureDirectory(url.deletingLastPathComponent())
            let data = try encoder.encode(items.sorted { $0.updatedAt > $1.updatedAt })
            try data.write(to: url, options: [.atomic])
        } catch {
            print("Failed to save memories: \(error)")
        }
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
            localPath: destination.path,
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
            localPath: destination.path,
            originalURL: originalURL,
            uniformTypeIdentifier: uniformTypeIdentifier,
            byteCount: data.count
        )
    }

    func loadPendingShares() -> [PendingSharePayload] {
        do {
            let directory = try pendingShareDirectory()
            guard fileManager.fileExists(atPath: directory.path) else { return [] }
            let files = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "json" }

            return files.compactMap { file in
                do {
                    let data = try Data(contentsOf: file)
                    let payload = try decoder.decode(PendingSharePayload.self, from: data)
                    try? fileManager.removeItem(at: file)
                    return payload
                } catch {
                    print("Failed to ingest pending share \(file.lastPathComponent): \(error)")
                    return nil
                }
            }
            .sorted { $0.createdAt < $1.createdAt }
        } catch {
            print("Failed to load pending shares: \(error)")
            return []
        }
    }

    func deletePendingShare(id: UUID) {
        do {
            let fileURL = try pendingShareDirectory().appendingPathComponent("\(id.uuidString).json")
            if fileManager.fileExists(atPath: fileURL.path) {
                try fileManager.removeItem(at: fileURL)
            }
        } catch {
            print("Failed to delete pending share \(id): \(error)")
        }
    }

    func importPendingAttachment(_ attachment: CaptureAttachment, for itemID: UUID) -> CaptureAttachment {
        guard let localURL = attachment.localURL else { return attachment }
        do {
            return try copyAttachment(from: localURL, for: itemID, preferredKind: attachment.kind)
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

    private func storeFileURL() throws -> URL {
        try storeDirectory().appendingPathComponent(AppConstants.memoryStoreFileName)
    }

    private func storeDirectory() throws -> URL {
        let base: URL
        if let sharedURL = sharedContainerURL() {
            base = sharedURL
        } else {
            base = try fallbackContainerURL()
        }
        let directory = base.appendingPathComponent(AppConstants.storeDirectoryName, isDirectory: true)
        try ensureDirectory(directory)
        return directory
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
        let directory = try storeDirectory()
            .appendingPathComponent(AppConstants.attachmentDirectoryName, isDirectory: true)
            .appendingPathComponent(itemID.uuidString, isDirectory: true)
        try ensureDirectory(directory)
        return directory
    }

    private func ensureDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func sharedContainerURL() -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier)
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

        let base = URL(fileURLWithPath: sanitized).deletingPathExtension().lastPathComponent
        let ext = URL(fileURLWithPath: sanitized).pathExtension
        var candidate = sanitized.isEmpty ? "attachment" : sanitized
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
}
