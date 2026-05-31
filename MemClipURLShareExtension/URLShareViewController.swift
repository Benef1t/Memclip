import UIKit
import UniformTypeIdentifiers

final class URLShareViewController: UIViewController {

    private let appGroupIdentifier = "group.benef1t.MemClip"
    private let pendingShareDirectoryName = "PendingShares"
    private var didStart = false

    // beginRequest fires before viewDidLoad, giving the maximum window to read
    // NSItemProvider data before ScreenshotServicesService may release it (~100 ms).
    override func beginRequest(with context: NSExtensionContext) {
        super.beginRequest(with: context)
        guard !didStart else { return }
        didStart = true

        ProcessInfo.processInfo.performExpiringActivity(withReason: "MemClip: save shared image") { [weak self] expired in
            guard let self, !expired else { return }
            let sema = DispatchSemaphore(value: 0)
            Task { [weak self] in
                await self?.importImages()
                sema.signal()
            }
            sema.wait()
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }

    // MARK: - Import

    private func importImages() async {
        let providers = (extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }

        guard !providers.isEmpty else { finish(); return }

        let shareID = UUID()
        var attachments: [ExtAttachment] = []

        for provider in providers {
            if let att = await loadAttachment(from: provider, shareID: shareID, index: attachments.count) {
                attachments.append(att)
            }
        }

        guard !attachments.isEmpty else { finish(); return }

        do {
            try writePendingShare(id: shareID, attachments: attachments)
            openApp()
        } catch {
            finish()
        }
    }

    private func loadAttachment(from provider: NSItemProvider, shareID: UUID, index: Int) async -> ExtAttachment? {
        let types = [UTType.png.identifier, UTType.jpeg.identifier,
                     UTType.heic.identifier, "public.heif", UTType.image.identifier]

        for typeID in types where provider.hasItemConformingToTypeIdentifier(typeID) {
            // 1. loadDataRepresentation (fastest, preferred)
            if let data = try? await loadData(from: provider, typeIdentifier: typeID),
               let att = try? saveAttachment(data: data, shareID: shareID, typeIdentifier: typeID,
                                             suggestedName: provider.suggestedName, index: index) {
                return att
            }
            // 2. loadItem — handles UIImage / Data / URL variants
            if let item = try? await loadItem(from: provider, typeIdentifier: typeID),
               let data = extractData(from: item),
               let att = try? saveAttachment(data: data, shareID: shareID, typeIdentifier: typeID,
                                             suggestedName: provider.suggestedName, index: index) {
                return att
            }
            // 3. loadFileRepresentation — last resort
            if let fileURL = try? await loadFileRepresentation(from: provider, typeIdentifier: typeID),
               let data = try? Data(contentsOf: fileURL) {
                let resolvedType = (try? fileURL.resourceValues(forKeys: [.contentTypeKey])
                    .contentType?.identifier) ?? typeID
                return try? saveAttachment(data: data, shareID: shareID, typeIdentifier: resolvedType,
                                           suggestedName: provider.suggestedName ?? fileURL.lastPathComponent,
                                           index: index)
            }
        }
        return nil
    }

    // MARK: - Async NSItemProvider wrappers

    private func loadData(from provider: NSItemProvider, typeIdentifier: String) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, error in
                if let error { cont.resume(throwing: error) }
                else if let data { cont.resume(returning: data) }
                else { cont.resume(throwing: URLError(.cannotDecodeContentData)) }
            }
        }
    }

    private func loadItem(from provider: NSItemProvider, typeIdentifier: String) async throws -> NSSecureCoding? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
                if let error { cont.resume(throwing: error) }
                else { cont.resume(returning: item) }
            }
        }
    }

    private func loadFileRepresentation(from provider: NSItemProvider, typeIdentifier: String) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
                if let error { cont.resume(throwing: error); return }
                guard let url else { cont.resume(throwing: URLError(.cannotDecodeContentData)); return }
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(url.pathExtension)
                do {
                    try FileManager.default.copyItem(at: url, to: tmp)
                    cont.resume(returning: tmp)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func extractData(from item: NSSecureCoding) -> Data? {
        if let image = item as? UIImage { return image.pngData() }
        if let data = item as? Data { return data }
        if let url = (item as? URL) ?? (item as? NSURL as? URL),
           let data = try? Data(contentsOf: url) { return data }
        return nil
    }

    // MARK: - App Group write (mirrors ImportImageToMemClipIntent exactly)

    private func saveAttachment(
        data: Data,
        shareID: UUID,
        typeIdentifier: String,
        suggestedName: String?,
        index: Int
    ) throws -> ExtAttachment {
        let (finalData, finalType) = convertToCompatibleFormat(data: data, typeIdentifier: typeIdentifier)
        let dir = try attachmentDirectory(for: shareID)
        let filename = uniqueFilename(
            for: imageFilename(suggestedName: suggestedName, typeIdentifier: finalType, index: index),
            in: dir
        )
        let fileURL = dir.appendingPathComponent(filename)
        try finalData.write(to: fileURL, options: .atomic)
        return ExtAttachment(
            kind: .screenshot,
            filename: filename,
            localPath: fileURL.path,
            uniformTypeIdentifier: finalType,
            byteCount: finalData.count
        )
    }

    private func writePendingShare(id: UUID, attachments: [ExtAttachment]) throws {
        let dir = try pendingShareDirectory()
        let payload = ExtPendingSharePayload(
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
        try encoder.encode(payload)
            .write(to: dir.appendingPathComponent("\(id.uuidString).json"), options: .atomic)
    }

    // MARK: - Image helpers (mirrors ImportImageToMemClipIntent)

    private func convertToCompatibleFormat(data: Data, typeIdentifier: String) -> (Data, String) {
        let resolved = resolvedImageType(for: data, fallback: typeIdentifier)
        let compatible = [UTType.png.identifier, UTType.jpeg.identifier,
                          UTType.gif.identifier, "org.webmproject.webp"]
        if compatible.contains(resolved) { return (data, resolved) }
        if let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.9) {
            return (jpeg, UTType.jpeg.identifier)
        }
        return (data, resolved)
    }

    private func resolvedImageType(for data: Data, fallback: String) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return UTType.png.identifier }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return UTType.jpeg.identifier }
        if bytes.count >= 12, String(bytes: bytes[4..<8], encoding: .ascii) == "ftyp" {
            return UTType.heic.identifier
        }
        return fallback
    }

    private func imageFilename(suggestedName: String?, typeIdentifier: String, index: Int) -> String {
        let ext = UTType(typeIdentifier)?.preferredFilenameExtension ?? "png"
        let raw = suggestedName.map { ($0 as NSString).deletingPathExtension } ?? "screenshot"
        let base = sanitizedFilename(raw).isEmpty ? "screenshot" : sanitizedFilename(raw)
        return index == 0 ? "\(base).\(ext)" : "\(base)-\(index + 1).\(ext)"
    }

    private func sanitizedFilename(_ value: String) -> String {
        value.components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:")
            .union(.newlines).union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func uniqueFilename(for filename: String, in directory: URL) -> String {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = filename
        var i = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)"
            i += 1
        }
        return candidate
    }

    // MARK: - Directory helpers

    private func pendingShareDirectory() throws -> URL {
        guard let base = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else {
            throw URLError(.cannotCreateFile)
        }
        let dir = base.appendingPathComponent(pendingShareDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func attachmentDirectory(for shareID: UUID) throws -> URL {
        let dir = try pendingShareDirectory().appendingPathComponent(shareID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Open app / finish

    // Opens the main app via the UIApplication responder chain.
    // APPLICATION_EXTENSION_API_ONLY = NO allows this in the Extension target.
    // NSExtensionContext.open() is documented to NOT work for Share Extensions;
    // this responder-chain approach is the standard workaround used by production apps.
    private func openApp() {
        guard let url = URL(string: "memclip://") else { finish(); return }

        // Walk up the responder chain to find UIApplication and call open(_:).
        // The dummy @objc selector below lets `responds(to:)` match on self so
        // the loop can skip self and keep walking.
        let selector = #selector(openURL(_:))
        var responder: UIResponder? = self
        while let r = responder {
            if r.responds(to: selector) && r !== self {
                r.perform(selector, with: url)
                break
            }
            responder = r.next
        }

        // Always complete the request so the share sheet dismisses cleanly.
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    // Dummy selector — required so the responder chain search can use #selector.
    @objc private func openURL(_ url: URL) { }

    private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}

// MARK: - Codable types — must match PendingSharePayload / CaptureAttachment in main app

private struct ExtPendingSharePayload: Encodable {
    var id: UUID
    var createdAt: Date
    var sourceAppName: String?
    var text: String
    var url: URL?
    var attachments: [ExtAttachment]
}

private struct ExtAttachment: Encodable {
    var id = UUID()
    var kind: ExtAttachmentKind
    var filename: String
    var localPath: String?
    var originalURL: URL?
    var uniformTypeIdentifier: String?
    var byteCount: Int?
    var extractedText: String?
}

private enum ExtAttachmentKind: String, Encodable {
    case screenshot
}
