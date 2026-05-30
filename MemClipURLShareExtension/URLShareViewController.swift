import UIKit
import UniformTypeIdentifiers
import OSLog

private let log = Logger(subsystem: "benef1t.MemClip.URLShareExtension", category: "ShareExtension")

final class URLShareViewController: UIViewController {
    private let appGroupIdentifier = "group.benef1t.MemClip"
    private let pendingShareDirectoryName = "PendingShares"
    private var didStart = false
    private let statusLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        configureStatusView()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true

        // ScreenshotServicesService disconnects within ~100 ms of the user tapping share,
        // which causes RunningBoard to suspend this extension before NSItemProvider callbacks
        // can complete. performExpiringActivity holds a process assertion that prevents
        // suspension until the block returns, giving the image-load and file-write time to finish.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "MemClip: import shared content") { [weak self] expired in
            guard let self, !expired else { return }
            let sema = DispatchSemaphore(value: 0)
            Task { [weak self] in
                await self?.importSharedContent()
                sema.signal()
            }
            // Block this background thread (not the main thread) until importSharedContent
            // returns — by that point all file writes and the background upload task are done.
            sema.wait()
        }
    }

    private func configureStatusView() {
        view.backgroundColor = .systemBackground

        statusLabel.text = NSLocalizedString("正在打开闪记...", comment: "URL share extension loading message")
        statusLabel.textColor = .label
        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func importSharedContent() async {
        let id = UUID()
        let extensionItems = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = extensionItems.flatMap { $0.attachments ?? [] }
        log.info("importSharedContent: \(extensionItems.count) items, \(providers.count) providers")
        for (i, p) in providers.enumerated() {
            log.info("  provider[\(i)] types: \(p.registeredTypeIdentifiers)")
        }

        // Check images first — many apps (especially Chinese social apps) provide both an image
        // and a source URL in the same share payload. Prioritising the image gives the user
        // the content they actually selected rather than a bare link.
        let attachments = await sharedImageAttachments(for: id)
        log.info("sharedImageAttachments returned \(attachments.count) attachment(s)")
        if !attachments.isEmpty {
            do {
                try writePendingShare(id: id, text: "", url: nil, attachments: attachments)
                log.info("writePendingShare succeeded for id \(id)")
                handleSavedImageShare(id: id, attachments: attachments)
            } catch {
                log.error("writePendingShare failed: \(error)")
                finishWithMessage(NSLocalizedString("无法保存分享图片，请稍后重试。", comment: "URL share extension failed to save image"))
            }
            return
        }

        if let url = await sharedWebURL() {
            log.info("Found web URL: \(url)")
            openMemClip(for: id, sharedURL: url, fallbackMessage: nil)
            return
        }

        log.warning("No importable content found")
        finishWithMessage(NSLocalizedString("没有找到可导入的链接或图片。", comment: "URL share extension no content message"))
    }

    private func sharedWebURL() async -> URL? {
        let extensionItems = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = extensionItems.flatMap { $0.attachments ?? [] }

        for provider in providers {
            if let url = await webURL(from: provider) {
                return url
            }
        }

        return nil
    }

    private func webURL(from provider: NSItemProvider) async -> URL? {
        let typeIdentifiers = [
            UTType.url.identifier,
            UTType.plainText.identifier,
            UTType.text.identifier
        ]

        for typeIdentifier in typeIdentifiers where provider.hasItemConformingToTypeIdentifier(typeIdentifier) {
            guard let item = try? await loadItem(from: provider, typeIdentifier: typeIdentifier) else {
                continue
            }

            if let url = webURL(from: item) {
                return url
            }
        }

        return nil
    }

    private func sharedImageAttachments(for id: UUID) async -> [CaptureAttachment] {
        let extensionItems = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = extensionItems.flatMap { $0.attachments ?? [] }

        var attachments: [CaptureAttachment] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            let index = attachments.count
            if let attachment = await imageAttachment(from: provider, id: id, index: index) {
                attachments.append(attachment)
            } else {
                log.warning("imageAttachment returned nil for provider at index \(index)")
            }
        }

        return attachments
    }

    private func imageAttachment(from provider: NSItemProvider, id: UUID, index: Int) async -> CaptureAttachment? {
        let typeIdentifiers = [
            UTType.png.identifier,
            UTType.jpeg.identifier,
            UTType.heic.identifier,
            "public.heif",
            UTType.image.identifier
        ]

        for typeIdentifier in typeIdentifiers where provider.hasItemConformingToTypeIdentifier(typeIdentifier) {
            do {
                let data = try await loadData(from: provider, typeIdentifier: typeIdentifier)
                let attachment = try saveImageData(
                    data,
                    id: id,
                    typeIdentifier: typeIdentifier,
                    suggestedName: provider.suggestedName,
                    index: index
                )
                log.info("Loaded image via loadData, type=\(typeIdentifier), bytes=\(data.count)")
                return attachment
            } catch {
                log.info("loadData failed for \(typeIdentifier): \(error)")
            }

            do {
                if let item = try await loadItem(from: provider, typeIdentifier: typeIdentifier) {
                    let attachment = try saveImageItem(
                        item,
                        id: id,
                        typeIdentifier: typeIdentifier,
                        suggestedName: provider.suggestedName,
                        index: index
                    )
                    log.info("Loaded image via loadItem, type=\(typeIdentifier)")
                    return attachment
                }
            } catch {
                log.info("loadItem failed for \(typeIdentifier): \(error)")
            }

            // loadFileRepresentation is required for iCloud-backed or Live Photo assets that Photos only provides as a temp file
            do {
                let fileURL = try await loadFileRepresentation(from: provider, typeIdentifier: typeIdentifier)
                let attachment = try saveImageFile(fileURL, id: id, typeIdentifier: typeIdentifier, suggestedName: provider.suggestedName, index: index)
                log.info("Loaded image via loadFileRepresentation, type=\(typeIdentifier), url=\(fileURL.lastPathComponent)")
                return attachment
            } catch {
                log.info("loadFileRepresentation failed for \(typeIdentifier): \(error)")
            }
        }

        log.error("All load attempts failed for provider (suggestedName=\(provider.suggestedName ?? "nil"), types=\(provider.registeredTypeIdentifiers))")
        return nil
    }

    private func loadData(from provider: NSItemProvider, typeIdentifier: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: URLError(.cannotDecodeContentData))
                }
            }
        }
    }

    private func loadItem(from provider: NSItemProvider, typeIdentifier: String) async throws -> NSSecureCoding? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: item)
                }
            }
        }
    }

    private func loadFileRepresentation(from provider: NSItemProvider, typeIdentifier: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let url else {
                    continuation.resume(throwing: URLError(.cannotDecodeContentData))
                    return
                }
                // Copy to a temp location because the provided URL is only valid during this callback
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(url.pathExtension)
                do {
                    try FileManager.default.copyItem(at: url, to: tempURL)
                    continuation.resume(returning: tempURL)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func webURL(from item: NSSecureCoding) -> URL? {
        if let url = item as? URL, url.isWebURL {
            return url
        }

        if let url = item as? NSURL, let swiftURL = url as URL?, swiftURL.isWebURL {
            return swiftURL
        }

        if let text = item as? String {
            return firstWebURL(in: text)
        }

        if let data = item as? Data,
           let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .unicode) {
            return firstWebURL(in: text)
        }

        return nil
    }

    private func firstWebURL(in text: String) -> URL? {
        guard let expression = try? NSRegularExpression(pattern: #"(https?://[^\s<>"']+)"#) else {
            return nil
        }

        let range = NSRange(text.startIndex..., in: text)
        guard
            let match = expression.firstMatch(in: text, range: range),
            let matchRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }

        let value = String(text[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: " \n\r\t)];,"))
        let url = URL(string: value)
        return url?.isWebURL == true ? url : nil
    }

    private func saveImageItem(
        _ item: NSSecureCoding,
        id: UUID,
        typeIdentifier: String,
        suggestedName: String?,
        index: Int
    ) throws -> CaptureAttachment {
        if let image = item as? UIImage, let data = image.pngData() {
            return try saveImageData(
                data,
                id: id,
                typeIdentifier: UTType.png.identifier,
                suggestedName: suggestedName,
                index: index
            )
        }

        if let data = item as? Data {
            return try saveImageData(
                data,
                id: id,
                typeIdentifier: typeIdentifier,
                suggestedName: suggestedName,
                index: index
            )
        }

        if let url = item as? URL {
            return try saveImageFile(url, id: id, typeIdentifier: typeIdentifier, suggestedName: suggestedName, index: index)
        }

        if let nsURL = item as? NSURL {
            return try saveImageFile(nsURL as URL, id: id, typeIdentifier: typeIdentifier, suggestedName: suggestedName, index: index)
        }

        throw URLError(.cannotDecodeContentData)
    }

    private func saveImageFile(
        _ url: URL,
        id: UUID,
        typeIdentifier: String,
        suggestedName: String?,
        index: Int
    ) throws -> CaptureAttachment {
        let data = try Data(contentsOf: url)
        let resolvedTypeIdentifier = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType?.identifier) ?? typeIdentifier
        return try saveImageData(
            data,
            id: id,
            typeIdentifier: resolvedTypeIdentifier,
            suggestedName: suggestedName ?? url.lastPathComponent,
            index: index,
            originalURL: url
        )
    }

    private func saveImageData(
        _ data: Data,
        id: UUID,
        typeIdentifier: String,
        suggestedName: String?,
        index: Int,
        originalURL: URL? = nil
    ) throws -> CaptureAttachment {
        let resolvedTypeIdentifier = imageTypeIdentifier(for: data, fallback: typeIdentifier)
        let directory = try pendingAttachmentDirectory(for: id)
        let filename = uniqueFilename(
            for: imageFilename(suggestedName: suggestedName, typeIdentifier: resolvedTypeIdentifier, index: index),
            in: directory
        )
        let fileURL = directory.appendingPathComponent(filename)
        try data.write(to: fileURL, options: [.atomic])

        return CaptureAttachment(
            kind: .screenshot,
            filename: filename,
            localPath: fileURL.path,
            originalURL: originalURL,
            uniformTypeIdentifier: resolvedTypeIdentifier,
            byteCount: data.count
        )
    }

    private func imageTypeIdentifier(for data: Data, fallback: String) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return UTType.png.identifier
        }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) {
            return UTType.jpeg.identifier
        }
        if bytes.count >= 12,
           String(bytes: bytes[4..<8], encoding: .ascii) == "ftyp" {
            return UTType.heic.identifier
        }
        return fallback
    }

    private func pendingShareDirectory() throws -> URL {
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            throw URLError(.cannotCreateFile)
        }

        let directory = containerURL.appendingPathComponent(pendingShareDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func pendingAttachmentDirectory(for id: UUID) throws -> URL {
        let directory = try pendingShareDirectory().appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func imageFilename(suggestedName: String?, typeIdentifier: String, index: Int) -> String {
        let fileExtension = UTType(typeIdentifier)?.preferredFilenameExtension ?? "png"
        let rawBase = suggestedName.map { ($0 as NSString).deletingPathExtension } ?? "screenshot"
        let cleanedBase = sanitizedFilename(rawBase)
        let fallbackBase = cleanedBase.isEmpty ? "screenshot" : cleanedBase
        let base = index == 0 ? fallbackBase : "\(fallbackBase)-\(index + 1)"
        return "\(base).\(fileExtension)"
    }

    private func sanitizedFilename(_ value: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
            .union(.newlines)
            .union(.controlCharacters)
        return value
            .components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func uniqueFilename(for filename: String, in directory: URL) -> String {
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

    private func writePendingShare(
        id: UUID,
        text: String,
        url: URL?,
        attachments: [CaptureAttachment]
    ) throws {
        let directory = try pendingShareDirectory()
        let payload = PendingSharePayload(
            id: id,
            createdAt: Date(),
            sourceAppName: nil,
            text: text,
            url: url,
            attachments: attachments
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        let fileURL = directory.appendingPathComponent("\(id.uuidString).json")
        try data.write(to: fileURL, options: [.atomic])
    }

    // MARK: - Background AI recognition (no app jump)

    private func handleSavedImageShare(id: UUID, attachments: [CaptureAttachment]) {
        guard let config = ExtensionAIConfig.load(appGroupID: appGroupIdentifier) else {
            log.warning("No usable AI config — dismissing silently, app will process on next open")
            finishWithMessage(NSLocalizedString("已保存到闪记，打开 App 后会自动识别。", comment: "Share extension saved, no AI config"))
            return
        }

        let attachmentInfos = attachments.compactMap { a -> AttachmentInfo? in
            guard let path = a.localPath else { return nil }
            return AttachmentInfo(
                localPath: path,
                filename: a.filename,
                uniformTypeIdentifier: a.uniformTypeIdentifier
            )
        }

        let client = ShareExtensionAPIClient(config: config, appGroupID: appGroupIdentifier)
        guard let (request, bodyFileURL) = client.buildRequest(shareID: id, imageAttachments: attachmentInfos) else {
            log.error("Failed to build API request — falling back to manual open")
            finishWithMessage(NSLocalizedString("已保存到闪记，打开 App 后会自动识别。", comment: ""))
            return
        }

        startBackgroundUpload(shareID: id, request: request, bodyFileURL: bodyFileURL)
        finishWithMessage(NSLocalizedString("已保存到闪记，正在后台识别…", comment: "Share extension background recognition in progress"))
    }

    private func startBackgroundUpload(shareID: UUID, request: URLRequest, bodyFileURL: URL) {
        let sessionID = "benef1t.MemClip.ShareAI"
        let config = URLSessionConfiguration.background(withIdentifier: sessionID)
        config.sharedContainerIdentifier = appGroupIdentifier
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false

        let session = URLSession(configuration: config)
        let task = session.uploadTask(with: request, fromFile: bodyFileURL)
        task.taskDescription = shareID.uuidString
        task.resume()
        session.finishTasksAndInvalidate()
        log.info("Started background upload task \(task.taskIdentifier) for share \(shareID.uuidString)")
    }

    // MARK: - Open app (web URL path only)

    private func openMemClip(for id: UUID, sharedURL: URL? = nil, fallbackMessage: String?) {
        var components = URLComponents()
        components.scheme = "memclip"
        components.host = "share"
        var queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
        if let sharedURL {
            queryItems.append(URLQueryItem(name: "url", value: sharedURL.absoluteString))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
            return
        }

        guard let context = extensionContext else {
            finishWithMessage(NSLocalizedString("无法打开闪记，请稍后重试。", comment: "URL share extension failed to open app"))
            return
        }

        log.info("openMemClip: opening \(url)")
        context.open(url) { [weak self] success in
            log.info("context.open completed, success=\(success)")
            guard let self else { return }

            if success {
                context.completeRequest(returningItems: [], completionHandler: nil)
                return
            }

            self.finishWithMessage(
                fallbackMessage ?? NSLocalizedString(
                    "无法打开闪记，请稍后重试。",
                    comment: "URL share extension failed to open app"
                )
            )
        }
    }

    private func finishWithMessage(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.statusLabel.text = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
        }
    }
}

private struct PendingSharePayload: Encodable {
    var id: UUID
    var createdAt: Date
    var sourceAppName: String?
    var text: String
    var url: URL?
    var attachments: [CaptureAttachment]
}

private struct CaptureAttachment: Encodable {
    var id = UUID()
    var kind: AttachmentKind
    var filename: String
    var localPath: String?
    var originalURL: URL?
    var uniformTypeIdentifier: String?
    var byteCount: Int?
    var extractedText: String?
}

private enum AttachmentKind: String, Encodable {
    case screenshot
}

private extension URL {
    var isWebURL: Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
