import Foundation
import OSLog

private let log = Logger(subsystem: "benef1t.MemClip", category: "ShareAISession")

extension Notification.Name {
    static let shareAIResponseReceived = Notification.Name("benef1t.MemClip.ShareAIResponseReceived")
}

// Manages the background URLSession that the share extension starts to call the AI API.
// Receives the response, extracts the AIEnrichmentPayload, writes it to the App Group, then
// posts a notification so ContentView can call refreshPendingShares().
final class ShareAISessionManager: NSObject {
    static let shared = ShareAISessionManager()
    static let sessionIdentifier = "benef1t.MemClip.ShareAI"

    var backgroundCompletionHandler: (() -> Void)?

    private let delegateQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "benef1t.MemClip.ShareAIDelegate"
        q.maxConcurrentOperationCount = 1
        return q
    }()

    private var accumulator: [Int: Data] = [:]
    private var session: URLSession!   // strong reference required for background sessions

    private override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sharedContainerIdentifier = AppConstants.appGroupIdentifier
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }
}

extension ShareAISessionManager: URLSessionDataDelegate {
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        accumulator[dataTask.taskIdentifier, default: Data()] += data
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { accumulator.removeValue(forKey: task.taskIdentifier) }

        if let error {
            log.error("ShareAI task \(task.taskIdentifier) failed: \(error)")
            return
        }

        guard
            let httpResponse = task.response as? HTTPURLResponse,
            (200..<300).contains(httpResponse.statusCode)
        else {
            let code = (task.response as? HTTPURLResponse)?.statusCode ?? -1
            log.warning("ShareAI task \(task.taskIdentifier) HTTP \(code)")
            return
        }

        guard
            let shareUUID = task.taskDescription.flatMap(UUID.init(uuidString:)),
            let rawData = accumulator[task.taskIdentifier]
        else {
            log.error("ShareAI task \(task.taskIdentifier): missing shareUUID or response data")
            return
        }

        guard let payload = extractPayload(from: rawData) else {
            log.error("ShareAI task \(task.taskIdentifier): failed to parse AIEnrichmentPayload")
            return
        }

        savePayload(payload, shareUUID: shareUUID)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        log.info("ShareAI background session finished all events")
        NotificationCenter.default.post(name: .shareAIResponseReceived, object: nil)

        DispatchQueue.main.async { [weak self] in
            self?.backgroundCompletionHandler?()
            self?.backgroundCompletionHandler = nil
        }
    }
}

// MARK: - Response parsing

private extension ShareAISessionManager {
    func extractPayload(from data: Data) -> AIEnrichmentPayload? {
        if let payload = AIEnrichmentPayload.decodeSingleOrFirst(from: data) {
            return payload
        }

        guard let text = extractOutputText(from: data), !text.isEmpty else { return nil }

        let jsonString: String?
        let objectStart = text.firstIndex(of: "{")
        let arrayStart = text.firstIndex(of: "[")
        if let a = arrayStart, objectStart.map({ a < $0 }) ?? true,
           let arrayEnd = text.lastIndex(of: "]"), a <= arrayEnd {
            jsonString = String(text[a...arrayEnd])
        } else if let s = objectStart, let e = text.lastIndex(of: "}"), s <= e {
            jsonString = String(text[s...e])
        } else {
            jsonString = nil
        }

        guard let json = jsonString, let jsonData = json.data(using: .utf8) else { return nil }
        return AIEnrichmentPayload.decodeSingleOrFirst(from: jsonData)
    }

    func extractOutputText(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else {
            return String(data: data, encoding: .utf8)
        }

        if let outputText = dict["output_text"] as? String { return outputText }

        if let output = dict["output"] as? [[String: Any]] {
            let texts = output.flatMap { item -> [String] in
                (item["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }

        if let choices = dict["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any],
           let content = msg["content"] as? String {
            return content
        }

        return nil
    }
}

// MARK: - Persistence

private extension ShareAISessionManager {
    func savePayload(_ payload: AIEnrichmentPayload, shareUUID: UUID) {
        guard
            let containerURL = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier
            ),
            let data = try? JSONEncoder().encode(payload)
        else {
            log.error("Cannot save AI response for \(shareUUID.uuidString)")
            return
        }

        let directory = containerURL.appendingPathComponent(
            AppConstants.pendingShareDirectoryName, isDirectory: true
        )
        let fileURL = directory.appendingPathComponent("\(shareUUID.uuidString).airesponse")

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            log.info("Saved AI response for share \(shareUUID.uuidString)")
        } catch {
            log.error("Failed to save AI response: \(error)")
        }
    }
}
