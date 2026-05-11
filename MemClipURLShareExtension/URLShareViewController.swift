import UIKit
import UniformTypeIdentifiers

final class URLShareViewController: UIViewController {
    private let appGroupIdentifier = "group.benef1t.MemClip"
    private let pendingShareDirectoryName = "PendingShares"
    private var didStart = false
    private var openURLCompletion: AnyObject?
    private let statusLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        configureStatusView()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true

        Task {
            await importSharedURL()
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

    private func importSharedURL() async {
        guard let url = await sharedWebURL() else {
            finishWithMessage(NSLocalizedString("没有找到可导入的链接。", comment: "URL share extension no URL message"))
            return
        }

        let id = UUID()
        do {
            try writePendingShare(id: id, url: url)
        } catch {
            // The deep link also carries the URL, so App Group storage is only a fallback.
        }
        openMemClip(for: id, sharedURL: url)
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

    private func writePendingShare(id: UUID, url: URL) throws {
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            throw URLError(.cannotCreateFile)
        }

        let directory = containerURL.appendingPathComponent(pendingShareDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let payload = PendingSharePayload(
            id: id,
            createdAt: Date(),
            sourceAppName: nil,
            text: url.absoluteString,
            url: url,
            attachments: []
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        let fileURL = directory.appendingPathComponent("\(id.uuidString).json")
        try data.write(to: fileURL, options: [.atomic])
    }

    private func openMemClip(for id: UUID, sharedURL: URL) {
        var components = URLComponents()
        components.scheme = "memclip"
        components.host = "share"
        components.queryItems = [
            URLQueryItem(name: "id", value: id.uuidString),
            URLQueryItem(name: "url", value: sharedURL.absoluteString)
        ]

        guard let url = components.url else {
            extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
            return
        }

        if !openWithApplication(url) {
            openWithExtensionFallback(url)
        }
    }

    private func openWithApplication(_ url: URL) -> Bool {
        guard
            let applicationClass = NSClassFromString("UIApplication") as? NSObject.Type,
            let application = sharedApplication(from: applicationClass)
        else {
            return false
        }

        if openURLWithModernSelector(url, responder: application, completion: { [weak self] success in
            guard let self else { return }

            self.openURLCompletion = nil
            if success {
                self.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
            } else {
                self.openWithExtensionFallback(url)
            }
        }) {
            return true
        }

        if openURLWithLegacySelector(url, responder: application) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
            }
            return true
        }

        return false
    }

    private func sharedApplication(from applicationClass: NSObject.Type) -> NSObject? {
        let selector = NSSelectorFromString("sharedApplication")
        guard applicationClass.responds(to: selector), let method = applicationClass.method(for: selector) else {
            return nil
        }

        typealias SharedApplicationFunction = @convention(c) (AnyClass, Selector) -> AnyObject?
        let function = unsafeBitCast(method, to: SharedApplicationFunction.self)
        return function(applicationClass, selector) as? NSObject
    }

    private func openWithExtensionFallback(_ url: URL) {
        let context = extensionContext
        context?.open(url) { [weak self] success in
            guard let self else { return }

            if success {
                context?.completeRequest(returningItems: [], completionHandler: nil)
                return
            }

            context?.completeRequest(returningItems: []) { [self, context] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    if !self.openURLViaResponderChain(url) {
                        context?.open(url, completionHandler: nil)
                    }
                }
            }
        }
    }

    private func openURLViaResponderChain(_ url: URL) -> Bool {
        var responder: UIResponder? = self

        while let currentResponder = responder {
            if openURLWithModernSelector(url, responder: currentResponder) {
                return true
            }

            if openURLWithLegacySelector(url, responder: currentResponder) {
                return true
            }

            responder = currentResponder.next
        }

        return false
    }

    private func openURLWithModernSelector(
        _ url: URL,
        responder: NSObject,
        completion: ((Bool) -> Void)? = nil
    ) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        guard responder.responds(to: selector), let method = responder.method(for: selector) else {
            return false
        }

        let completionObject: AnyObject?
        if let completion {
            let block: @convention(block) (Bool) -> Void = { success in
                DispatchQueue.main.async {
                    completion(success)
                }
            }
            completionObject = unsafeBitCast(block, to: AnyObject.self)
            openURLCompletion = completionObject
        } else {
            completionObject = nil
        }

        typealias OpenURLFunction = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
        let function = unsafeBitCast(method, to: OpenURLFunction.self)
        function(responder, selector, url as NSURL, NSDictionary(), completionObject)
        return true
    }

    private func openURLWithLegacySelector(_ url: URL, responder: NSObject) -> Bool {
        let selector = NSSelectorFromString("openURL:")
        guard responder.responds(to: selector) else { return false }
        responder.perform(selector, with: url)
        return true
    }

    private func finishWithMessage(_ message: String) {
        statusLabel.text = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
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

private struct CaptureAttachment: Encodable {}

private extension URL {
    var isWebURL: Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
