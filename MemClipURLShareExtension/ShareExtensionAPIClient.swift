import Foundation
import UniformTypeIdentifiers
import OSLog

private let apiLog = Logger(subsystem: "benef1t.MemClip.URLShareExtension", category: "APIClient")

// Minimal AI provider configuration read from App Group UserDefaults.
// The main app writes the full AIProviderConfiguration JSON there; we extract what we need.
struct ExtensionAIConfig {
    let provider: String   // "openAI" | "customURL"
    let endpointURL: String
    let apiKey: String
    let model: String
    let sendImages: Bool

    static let userDefaultsKey = "ai.provider.configuration.v1"

    static func load(appGroupID: String) -> ExtensionAIConfig? {
        guard
            let defaults = UserDefaults(suiteName: appGroupID),
            let data = defaults.data(forKey: userDefaultsKey),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        let provider = json["provider"] as? String ?? ""
        let sendImages = json["sendImages"] as? Bool ?? true

        let endpointURL: String
        let apiKey: String
        let model: String

        switch provider {
        case "openAI":
            endpointURL = "https://api.openai.com/v1/responses"
            apiKey = (json["openAIAPIKey"] as? String ?? json["apiKey"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawModel = (json["openAIModel"] as? String ?? json["model"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            model = rawModel.isEmpty ? "gpt-4o-mini" : rawModel

        case "customURL":
            endpointURL = (json["customEndpointURL"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            apiKey = (json["customAPIKey"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            model = (json["customModel"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

        default:
            return nil
        }

        guard !endpointURL.isEmpty, !apiKey.isEmpty else { return nil }
        return ExtensionAIConfig(
            provider: provider,
            endpointURL: endpointURL,
            apiKey: apiKey,
            model: model,
            sendImages: sendImages
        )
    }
}

// Builds a URLRequest + body file for calling the AI vision API (OpenAI Responses API format).
// Returns the URLRequest and the path to the body file written in the App Group.
struct ShareExtensionAPIClient {
    let config: ExtensionAIConfig
    let appGroupID: String

    // Returns (request, bodyFileURL) or nil if building fails.
    func buildRequest(
        shareID: UUID,
        imageAttachments: [AttachmentInfo]
    ) -> (URLRequest, URL)? {
        guard let endpoint = URL(string: config.endpointURL) else {
            apiLog.error("Invalid endpoint URL: \(config.endpointURL)")
            return nil
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60

        guard let body = buildBody(imageAttachments: imageAttachments) else { return nil }

        guard let bodyFileURL = writeBodyFile(body, shareID: shareID) else { return nil }
        return (request, bodyFileURL)
    }

    private func buildBody(imageAttachments: [AttachmentInfo]) -> Data? {
        var userContent: [[String: Any]] = [
            ["type": "input_text", "text": promptText(imageCount: imageAttachments.count)]
        ]

        if config.sendImages {
            for attachment in imageAttachments {
                guard
                    let data = try? Data(contentsOf: URL(fileURLWithPath: attachment.localPath)),
                    !data.isEmpty
                else { continue }

                let mimeType = mimeType(for: attachment)
                let b64 = data.base64EncodedString()
                userContent.append([
                    "type": "input_image",
                    "image_url": "data:\(mimeType);base64,\(b64)",
                    "detail": "high"
                ])
            }
        }

        var body: [String: Any] = [
            "model": config.model,
            "input": [
                [
                    "type": "message",
                    "role": "developer",
                    "content": [["type": "input_text", "text": developerInstructions]]
                ],
                [
                    "type": "message",
                    "role": "user",
                    "content": userContent
                ]
            ]
        ]

        // Add structured output schema for OpenAI provider
        if config.provider == "openAI" {
            body["text"] = [
                "format": [
                    "type": "json_object"
                ]
            ]
        }

        return try? JSONSerialization.data(withJSONObject: body)
    }

    private func promptText(imageCount: Int) -> String {
        """
        请分析这条记忆。

        来源：分享导入
        URL：无
        \(imageCount > 1 ? "图片组：这 \(imageCount) 张图片来自同一次分享，请整体理解合并总结。" : "")
        OCR/文本：无（请直接分析图片内容）

        已有附件：
        - 截图：共 \(imageCount) 张图片
        """
    }

    private func writeBodyFile(_ data: Data, shareID: UUID) -> URL? {
        guard
            let containerURL = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: appGroupID
            )
        else { return nil }

        let dir = containerURL
            .appendingPathComponent("ShareAIRequests", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let fileURL = dir.appendingPathComponent("\(shareID.uuidString).body")
        do {
            try data.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            apiLog.error("Failed to write body file: \(error)")
            return nil
        }
    }

    private func mimeType(for attachment: AttachmentInfo) -> String {
        if let uti = attachment.uniformTypeIdentifier,
           let type = UTType(uti),
           let mime = type.preferredMIMEType {
            return mime
        }
        switch URL(fileURLWithPath: attachment.localPath).pathExtension.lowercased() {
        case "png": return "image/png"
        case "heic", "heif": return "image/heic"
        case "webp": return "image/webp"
        default: return "image/jpeg"
        }
    }
}

struct AttachmentInfo {
    let localPath: String
    let filename: String
    let uniformTypeIdentifier: String?
}

// MARK: - Developer instructions (mirrors MemoryCardPrompt.developerInstructions in main app)

private let developerInstructions = """
你是一个截图理解与记忆整理助手。用户会提供截图图片、OCR 文本、来源信息（如 app 名称、URL）和附件信息。你的任务是生成一张结构化的中文记忆卡片，像用户自己整理的收藏笔记，而不是机器摘要。

## 输出格式

严格输出 JSON，不要包裹在 Markdown code fence 中，不要输出任何 JSON 之外的文字。

{
  "title": "10-25 字短标题，像用户给收藏夹起的名字",
  "summary": "20-60 字自然中文，概括核心信息",
  "structuredMarkdown": "100-500 字 Markdown，使用 ## 二级标题和 - 项目符号，直接进入具体信息",
  "tags": ["从固定列表选 1-4 个：社交媒体, 新闻, 购物, 美食, 餐厅, 旅行, 科技数码, 金融投资, 医疗健康, 教育学习, 娱乐, 截图备忘, 知识收藏 等"],
  "entities": [{"name": "实体名", "type": "person|organization|brand|product|platform|location|other"}],
  "limitations": ["无法确认的信息，没有则返回空数组"]
}
"""
