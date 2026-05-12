import Foundation
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AIEnrichmentPayload: Codable {
    var title: String?
    var summary: String?
    var structuredMarkdown: String?
    var tags: [String]?
    var entities: [String]?
    var limitations: [String]?
    var apiFailureMessage: String? = nil
}

struct AIEnrichmentService {
    private let appleClient = AppleIntelligenceTextClient()
    private let customClient = CustomVisionAPIClient()
    private let openAIClient = OpenAIVisionAPIClient()
    private let geminiClient = GeminiVisionAPIClient()

    func enrich(_ item: MemoryItem) async -> MemoryItem {
        let configuration = await MainActor.run {
            AIProviderSettingsStore.currentConfiguration()
        }

        switch configuration.provider {
        case .local:
            return item
        case .appleIntelligence:
            guard let payload = await appleClient.enrich(item) else {
                return applyAppleIntelligenceNotice(to: item)
            }
            return applying(payload, to: item)
        case .customURL:
            guard let payload = await customClient.enrich(item, configuration: configuration) else {
                return applyingRemoteFailure("AI API 未返回结果。", to: item)
            }
            return applying(payload, to: item, requiresCompleteRemotePayload: true)
        case .openAI:
            guard let payload = await openAIClient.enrich(item, configuration: configuration) else {
                return applyingRemoteFailure("OpenAI API 未返回结果。", to: item)
            }
            return applying(payload, to: item, requiresCompleteRemotePayload: true)
        case .gemini:
            guard let payload = await geminiClient.enrich(item, configuration: configuration) else {
                return applyingRemoteFailure("Gemini API 未返回结果。", to: item)
            }
            return applying(payload, to: item, requiresCompleteRemotePayload: true)
        case .chatGPTLogin:
            return applyChatGPTLoginNotice(to: item)
        }
    }

    private func applying(_ payload: AIEnrichmentPayload, to item: MemoryItem, requiresCompleteRemotePayload: Bool = false) -> MemoryItem {
        if let apiFailureMessage = payload.apiFailureMessage?.trimmedNonEmpty {
            return applyingRemoteFailure(apiFailureMessage, to: item)
        }

        if requiresCompleteRemotePayload,
           let validationMessage = remotePayloadValidationMessage(for: payload) {
            return applyingRemoteFailure(validationMessage, to: item)
        }

        var updated = item

        if let title = payload.title?.trimmedNonEmpty {
            updated.title = title
        }

        updated.insight = AIInsight(
            summary: payload.summary?.trimmedNonEmpty ?? "",
            structuredMarkdown: payload.structuredMarkdown?.trimmedNonEmpty,
            entities: cleaned(payload.entities),
            tags: MemoryTagTaxonomy.normalizedTags(from: payload.tags),
            limitations: cleaned(payload.limitations)
        )
        updated.status = updated.insight.limitations.isEmpty ? .ready : .needsReview
        updated.updatedAt = Date()
        return updated
    }

    private func remotePayloadValidationMessage(for payload: AIEnrichmentPayload) -> String? {
        var invalidFields: [String] = []

        if payload.title?.trimmedNonEmpty == nil {
            invalidFields.append("title")
        }
        if payload.summary?.trimmedNonEmpty == nil {
            invalidFields.append("summary")
        }
        if payload.structuredMarkdown?.trimmedNonEmpty == nil {
            invalidFields.append("structuredMarkdown")
        }

        if !invalidFields.isEmpty {
            return "AI API 返回了空的结构化 JSON（缺少有效 \(invalidFields.joined(separator: ", "))）。请确认模型支持图片输入和 Structured Outputs，并查看 Xcode 控制台中的 MemClip AI outputPreview。"
        }

        let fallbackPhrases = [
            "还没有足够文本生成摘要",
            "没有足够文本生成摘要",
            "不足以生成摘要",
            "无法生成摘要"
        ]
        let summary = payload.summary ?? ""
        let structuredMarkdown = payload.structuredMarkdown ?? ""
        if fallbackPhrases.contains(where: { summary.contains($0) || structuredMarkdown.contains($0) }) {
            return "AI API 返回了兜底摘要，没有按截图和 OCR 生成记忆卡片。请查看 Xcode 控制台中的 MemClip AI outputPreview。"
        }

        return nil
    }

    private func applyingRemoteFailure(_ message: String, to item: MemoryItem) -> MemoryItem {
        var updated = item
        updated.title = "AI 处理失败"
        updated.insight = AIInsight(
            summary: message,
            structuredMarkdown: nil,
            entities: [],
            tags: [],
            limitations: [message]
        )
        updated.status = .failed
        updated.updatedAt = Date()
        return updated
    }

    private func applyAppleIntelligenceNotice(to item: MemoryItem) -> MemoryItem {
        var updated = item
        if !updated.insight.limitations.contains(where: { $0.contains("Apple Intelligence") }) {
            updated.insight.limitations.append("Apple Intelligence 的 Foundation Models 当前适合文本生成与理解；截图视觉理解仍建议使用自定义多模态 API。")
        }
        updated.status = .needsReview
        return updated
    }

    private func applyChatGPTLoginNotice(to item: MemoryItem) -> MemoryItem {
        var updated = item
        if !updated.insight.limitations.contains(where: { $0.contains("ChatGPT 登录") }) {
            updated.insight.limitations.append("ChatGPT 登录态不是官方 App 内 API；请改用 OpenAI API Key 或自己的后端代理 URL。")
        }
        updated.status = .needsReview
        return updated
    }

    private func cleaned(_ incoming: [String]?) -> [String] {
        var seen = Set<String>()
        var values: [String] = []

        for value in incoming ?? [] {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed.lowercased()) else { continue }
            seen.insert(trimmed.lowercased())
            values.append(trimmed)
        }

        return values
    }
}

struct OpenAIVisionAPIClient {
    private let customClient = CustomVisionAPIClient()

    func enrich(_ item: MemoryItem, configuration: AIProviderConfiguration) async -> AIEnrichmentPayload? {
        var openAIConfiguration = configuration
        if openAIConfiguration.endpointURL(for: .openAI).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            openAIConfiguration.endpointURL = AIProviderKind.openAI.defaultEndpointURL
        }
        if openAIConfiguration.model(for: .openAI).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            openAIConfiguration.model = AIProviderKind.openAI.defaultModel
        }
        return await customClient.enrich(item, configuration: openAIConfiguration)
    }
}

struct AppleIntelligenceTextClient {
    func enrich(_ item: MemoryItem) async -> AIEnrichmentPayload? {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return nil }
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return nil }

        do {
            let session = LanguageModelSession(instructions: developerInstructions)
            let response = try await session.respond(to: promptText(for: item))
            return parsePayload(from: response.content)
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    private var developerInstructions: String {
        """
        你是一个类似“小布记忆”的文本整理助手。你只能根据 OCR 和提取文本工作。
        请生成中文结构化记忆，输出严格 JSON，不要 Markdown code fence。
        字段：title, summary, structuredMarkdown, tags, entities, limitations。
        如果需要视觉识别才能确定的信息，请写入 limitations。
        如果文本来自同一次多图导入，请把它作为同一组关联图片整理成一条记忆。
        \(MemoryTagTaxonomy.promptInstruction)
        """
    }

    private func promptText(for item: MemoryItem) -> String {
        """
        来源：\(item.sourceAppName ?? item.sourceKind.label)
        URL：\(item.sourceURL?.absoluteString ?? "无")
        \(item.imageGroupPromptLine)
        文本：
        \(item.normalizedText.isEmpty ? item.rawText : item.normalizedText)
        """
    }

    private func parsePayload(from text: String) -> AIEnrichmentPayload? {
        guard
            let jsonString = extractJSONObjectString(from: text),
            let data = jsonString.data(using: .utf8)
        else {
            return AIEnrichmentPayload(
                title: nil,
                summary: text,
                structuredMarkdown: text,
                tags: nil,
                entities: nil,
                limitations: ["Apple Intelligence 当前只处理 OCR/文本，无法直接理解截图图片内容。"]
            )
        }

        return try? JSONDecoder().decode(AIEnrichmentPayload.self, from: data)
    }

    private func extractJSONObjectString(from text: String) -> String? {
        guard
            let start = text.firstIndex(of: "{"),
            let end = text.lastIndex(of: "}"),
            start <= end
        else {
            return nil
        }

        return String(text[start...end])
    }
}

struct GeminiVisionAPIClient {
    func enrich(_ item: MemoryItem, configuration: AIProviderConfiguration) async -> AIEnrichmentPayload? {
        let apiKey = configuration.apiKey(for: .gemini).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            return failurePayload("Gemini API 未调用：请先在 AI 设置中填写 API Key。")
        }

        let model = configuration.model(for: .gemini)

        guard var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            return failurePayload("Gemini API 未调用：模型名称无效。")
        }
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let endpoint = components.url else {
            return failurePayload("Gemini API 未调用：无法生成请求 URL。")
        }

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: requestBody(for: item, configuration: configuration))

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return failurePayload("Gemini API 响应无效：服务器没有返回 HTTP 响应。")
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                return failurePayload(apiFailureMessage(prefix: "Gemini API 请求失败", statusCode: httpResponse.statusCode, data: data))
            }

            return parsePayload(from: data) ?? failurePayload("Gemini API 返回了无法解析的内容。")
        } catch {
            return failurePayload("Gemini API 连接失败：\(networkErrorMessage(error))")
        }
    }

    private func requestBody(for item: MemoryItem, configuration: AIProviderConfiguration) throws -> [String: Any] {
        var parts: [[String: Any]] = [
            ["text": promptText(for: item)]
        ]

        if configuration.sendImages {
            for imagePayload in imageInlineDataPayloads(from: item) {
                parts.append([
                    "inlineData": [
                        "mimeType": imagePayload.mimeType,
                        "data": imagePayload.base64
                    ]
                ])
            }
        }

        return [
            "systemInstruction": [
                "parts": [
                    ["text": developerInstructions]
                ]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": parts
                ]
            ],
            "generationConfig": [
                "responseMimeType": "application/json"
            ]
        ]
    }

    private var developerInstructions: String {
        """
        你是一位截图理解与记忆整理助手。

        你的任务：
        读取用户提供的截图、OCR 文本和来源信息，把它整理成一张可收藏、可搜索、可导航的中文记忆卡片信息。
        如果用户一次导入多张图片，这些图片默认属于同一组关联内容，必须整体理解后合并成一条记忆，不要拆开总结。

        请重点识别：
        1. 这是什么类型的内容：微博、小红书、聊天、网页、订单、笔记、地点、美食、商品等。
        2. 内容主体：谁发布了什么、在哪里、推荐了什么、体验如何。
        3. 截图中的视觉信息：图片里出现的食物、商品、地点、界面元素、互动数据。
        4. 可行动信息：地点、店名、地址线索、日期、价格、菜品、品牌、链接、待办。
        5. 用户未来搜索时可能会用到的关键词。

        输出要求：
        - 只输出严格 JSON，不要 Markdown code fence。
        - 不要编造截图中没有的信息。
        - 对不确定的信息写入 limitations。
        - 标题要像用户记忆卡片标题，不要像机器摘要。
        - structuredMarkdown 虽然字段名叫 Markdown，但内容要像 App 里的自然中文记忆卡片，不要输出原始 Markdown 语法。
        - structuredMarkdown 不要使用 #、###、**、表格，也不要写成“用户：/时间：/地点：”这种字段清单。
        - structuredMarkdown 不要重复 summary，也不要写“帮你总结”这个小标题。
        - structuredMarkdown 的第一行要直接进入内容主题；社交媒体截图优先以“这条微博分享了什么”“这篇小红书笔记讲了什么”这类自然小标题开头。
        - structuredMarkdown 的写法应接近：
          这条微博分享了什么
          这条微博介绍了具体地点、体验和推荐，保留截图里的关键名称。

          具体体验
          • 用完整句子总结体验、推荐、视觉内容和可行动信息。
          • 每条要像人在整理收藏笔记，不要像机器抽取字段。
        - 如果是社交媒体截图，要自然写出发布平台、发布时间、地点、互动数据，不要做成表格。
        - 如果有地点或店名，要放入 entities，并在 structuredMarkdown 里生成“地址导航”线索。
        - 如果截图或 OCR 中出现明确酒店、餐厅、店铺、景点、品牌名，必须在 title、summary、structuredMarkdown、entities 中保留原名，不要省略或泛化成“贵阳酒店”“某餐厅”。
        - 如果名称以口语方式出现，例如“来住珍珀”，要保留可见名称“珍珀”，并结合上下文说明它疑似酒店/住宿地点；不确定的完整店名写入 limitations，不要编造。
        - entities 只放未来搜索、收藏、导航真正有用的实体：酒店/餐厅/店铺/景点/城市、品牌、菜品、平台、话题。
        - 不要把手机型号、发布设备、状态栏信息、系统 UI、按钮文案、视频角标、互动入口写入 entities，例如 iPhone 17 Pro Max、LIVE、说点什么吧、转发、评论、赞。
        - 发布时间、截图时间、状态栏时间通常不要写入 entities；只有预订、订单、行程、活动、待办截止日期等可行动日期才进入 entities。社交媒体发布时间可以自然写在 structuredMarkdown 中。
        - 必须输出非空 title、summary、structuredMarkdown。
        - 不要输出“还没有足够文本生成摘要”等兜底文案；信息少时也要整理可确定事实，把不确定部分写入 limitations。
        - tags、entities 应尽量根据截图和 OCR 填充，除非截图确实没有可识别内容。
        - \(MemoryTagTaxonomy.promptInstruction.replacingOccurrences(of: "\n", with: "\n        - "))
        - summary 要像人写的一句话，不要以“用户在……”开头；社交媒体内容优先用“这是一篇/这条微博/博主分享……”。

        JSON 字段必须使用：
        {
          "title": "12-28字中文标题",
          "summary": "自然中文一句话总结",
          "structuredMarkdown": "自然中文记忆卡片正文，使用短小标题和 • 项目符号，不使用 Markdown 语法",
          "tags": ["购物"],
          "entities": ["酒店/餐厅/地点/品牌/菜品/平台/话题"],
          "limitations": ["无法确定的信息"]
        }
        """
    }

    private func promptText(for item: MemoryItem) -> String {
        """
        请分析这条记忆。

        来源：\(item.sourceAppName ?? item.sourceKind.label)
        URL：\(item.sourceURL?.absoluteString ?? "无")
        \(item.imageGroupPromptLine)
        OCR/文本：
        \(item.normalizedText.isEmpty ? item.rawText : item.normalizedText)

        已有附件：
        \(item.attachments.map { "- \($0.kind.label): \($0.filename)" }.joined(separator: "\n"))
        """
    }

    private func imageInlineDataPayloads(from item: MemoryItem) -> [(mimeType: String, base64: String)] {
        item.visionImageAttachments.compactMap { attachment in
            guard
                let url = attachment.localURL,
                let data = try? Data(contentsOf: url)
            else {
                return nil
            }

            return (mimeType(for: attachment, url: url), data.base64EncodedString())
        }
    }

    private func mimeType(for attachment: CaptureAttachment, url: URL) -> String {
        if let identifier = attachment.uniformTypeIdentifier,
           let type = UTType(identifier),
           let mimeType = type.preferredMIMEType {
            return mimeType
        }

        switch url.pathExtension.lowercased() {
        case "png": return "image/png"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        default: return "image/jpeg"
        }
    }

    private func parsePayload(from data: Data) -> AIEnrichmentPayload? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any],
            let candidates = dictionary["candidates"] as? [[String: Any]],
            let content = candidates.first?["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]]
        else {
            return try? JSONDecoder().decode(AIEnrichmentPayload.self, from: data)
        }

        let text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard !text.isEmpty else { return nil }

        if let jsonData = extractJSONObjectString(from: text)?.data(using: .utf8),
           let payload = try? JSONDecoder().decode(AIEnrichmentPayload.self, from: jsonData) {
            return payload
        }

        return nil
    }

    private func extractJSONObjectString(from text: String) -> String? {
        guard
            let start = text.firstIndex(of: "{"),
            let end = text.lastIndex(of: "}"),
            start <= end
        else {
            return nil
        }

        return String(text[start...end])
    }

    private func failurePayload(_ message: String) -> AIEnrichmentPayload {
        AIEnrichmentPayload(
            title: nil,
            summary: nil,
            structuredMarkdown: nil,
            tags: nil,
            entities: nil,
            limitations: [message],
            apiFailureMessage: message
        )
    }

    private func apiFailureMessage(prefix: String, statusCode: Int, data: Data) -> String {
        var message = "\(prefix)（HTTP \(statusCode)）"
        if let apiMessage = apiErrorMessage(from: data), !apiMessage.isEmpty {
            message += "：\(apiMessage)"
        }
        return message
    }

    private func apiErrorMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any]
        else {
            return String(data: data, encoding: .utf8)?.trimmedNonEmpty
        }

        return (error["message"] as? String)?.trimmedNonEmpty
    }

    private func networkErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.localizedDescription
        }
        return error.localizedDescription
    }
}

struct CustomVisionAPIClient {
    func enrich(_ item: MemoryItem, configuration: AIProviderConfiguration) async -> AIEnrichmentPayload? {
        guard
            let endpoint = URL(string: configuration.endpointURL(for: configuration.provider)),
            !configuration.endpointURL(for: configuration.provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return failurePayload("AI API 未调用：请先填写有效的 Endpoint URL。")
        }

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let apiKey = configuration.apiKey(for: configuration.provider)
            if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let body = try requestBody(for: item, configuration: configuration)
            #if DEBUG
            print("MemClip AI request provider=\(configuration.provider.rawValue) model=\(configuration.model(for: configuration.provider)) imageAttached=\(bodyContainsImageInput(body)) structuredOutput=\(body["text"] != nil)")
            #endif
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return failurePayload("AI API 响应无效：服务器没有返回 HTTP 响应。")
            }
            #if DEBUG
            print("MemClip AI response status=\(httpResponse.statusCode) bytes=\(data.count)")
            #endif
            guard (200..<300).contains(httpResponse.statusCode) else {
                return failurePayload(apiFailureMessage(prefix: "AI API 请求失败", statusCode: httpResponse.statusCode, data: data))
            }

            if let responseFailureMessage = apiResponseFailureMessage(from: data) {
                return failurePayload(responseFailureMessage)
            }

            if let payload = parsePayload(from: data) {
                #if DEBUG
                if let outputPreview = extractOutputText(from: data).map({ String($0.prefix(800)) }) {
                    print("MemClip AI outputPreview=\(outputPreview)")
                }
                #endif
                return payload
            }

            #if DEBUG
            let outputPreview = extractOutputText(from: data).map { String($0.prefix(500)) } ?? "nil"
            print("MemClip AI parse failed outputPreview=\(outputPreview)")
            #endif
            return failurePayload("AI API 返回了无法解析的内容。")

        } catch {
            return failurePayload("AI API 连接失败：\(networkErrorMessage(error))")
        }
    }

    private func requestBody(for item: MemoryItem, configuration: AIProviderConfiguration) throws -> [String: Any] {
        var content: [[String: Any]] = [
            [
                "type": "input_text",
                "text": promptText(for: item)
            ]
        ]

        if configuration.sendImages {
            for imageDataURL in imageDataURLs(from: item) {
                content.append([
                    "type": "input_image",
                    "image_url": imageDataURL,
                    "detail": "high"
                ])
            }
        }

        var body: [String: Any] = [
            "model": configuration.model(for: configuration.provider),
            "input": [
                [
                    "type": "message",
                    "role": "developer",
                    "content": [
                        [
                            "type": "input_text",
                            "text": developerInstructions
                        ]
                    ]
                ],
                [
                    "type": "message",
                    "role": "user",
                    "content": content
                ]
            ]
        ]

        if configuration.provider == .openAI {
            body["text"] = [
                "format": [
                    "type": "json_schema",
                    "name": "memory_card",
                    "description": "中文截图记忆卡片。title、summary、structuredMarkdown 必须非空；structuredMarkdown 要像自然中文收藏笔记，不要像字段表格或机器摘要。",
                    "strict": true,
                    "schema": memoryCardJSONSchema
                ]
            ]
        }

        return body
    }

    private var memoryCardJSONSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": [
                "title",
                "summary",
                "structuredMarkdown",
                "tags",
                "entities",
                "limitations"
            ],
            "properties": [
                "title": [
                    "type": "string",
                    "description": "非空。12-28字中文记忆卡片标题，不要使用截图时间或机器摘要式标题。"
                ],
                "summary": [
                    "type": "string",
                    "description": "非空。自然中文一句话总结，直接说明这张截图值得记住什么；不要以“用户在……”开头，社交媒体内容优先写“这是一篇/这条微博/博主分享……”。"
                ],
                "structuredMarkdown": [
                    "type": "string",
                    "description": "非空。自然中文记忆卡片正文，不要重复 summary，不要写“帮你总结”。第一行直接进入内容主题；社交媒体截图优先以“这条微博分享了什么”“这篇小红书笔记讲了什么”这类自然小标题开头。再用短小标题和 • 项目符号展开主体、体验、图片信息、互动数据、地址导航线索等可确定信息。不要使用 #、###、**、表格，也不要写成“用户：/时间：/地点：”字段清单。"
                ],
                "tags": [
                    "type": "array",
                    "description": "用户未来搜索可能使用的中文标签。只能从固定词表选择，最多 5 个。",
                    "items": [
                        "type": "string",
                        "enum": MemoryTagTaxonomy.canonicalTags
                    ]
                ],
                "entities": [
                    "type": "array",
                    "description": "只包含可搜索、可收藏、可导航的实体：酒店/餐厅/店铺/景点/城市、品牌、菜品、平台、话题。必须保留截图/OCR中的具体酒店、餐厅、店铺名称。不要包含手机型号、发布设备、状态栏信息、系统 UI、按钮文案、视频角标、互动入口；发布时间或截图时间通常不要作为实体。",
                    "items": ["type": "string"]
                ],
                "limitations": [
                    "type": "array",
                    "description": "无法从截图/OCR确定的信息。没有限制时返回空数组。",
                    "items": ["type": "string"]
                ]
            ]
        ]
    }

    private func bodyContainsImageInput(_ body: [String: Any]) -> Bool {
        guard let input = body["input"] as? [[String: Any]] else { return false }
        return input.contains { item in
            guard let content = item["content"] as? [[String: Any]] else { return false }
            return content.contains { ($0["type"] as? String) == "input_image" }
        }
    }

    private var developerInstructions: String {
        """
        你是一位截图理解与记忆整理助手。

        你的任务：
        读取用户提供的截图、OCR 文本和来源信息，把它整理成一张可收藏、可搜索、可导航的中文记忆卡片信息。
        如果用户一次导入多张图片，这些图片默认属于同一组关联内容，必须整体理解后合并成一条记忆，不要拆开总结。

        请重点识别：
        1. 这是什么类型的内容：微博、小红书、聊天、网页、订单、笔记、地点、美食、商品等。
        2. 内容主体：谁发布了什么、在哪里、推荐了什么、体验如何。
        3. 截图中的视觉信息：图片里出现的食物、商品、地点、界面元素、互动数据。
        4. 可行动信息：地点、店名、地址线索、日期、价格、菜品、品牌、链接、待办。
        5. 用户未来搜索时可能会用到的关键词。

        输出要求：
        - 只输出严格 JSON，不要 Markdown code fence。
        - 不要编造截图中没有的信息。
        - 对不确定的信息写入 limitations。
        - 标题要像用户记忆卡片标题，不要像机器摘要。
        - structuredMarkdown 虽然字段名叫 Markdown，但内容要像 App 里的自然中文记忆卡片，不要输出原始 Markdown 语法。
        - structuredMarkdown 不要使用 #、###、**、表格，也不要写成“用户：/时间：/地点：”这种字段清单。
        - structuredMarkdown 不要重复 summary，也不要写“帮你总结”这个小标题。
        - structuredMarkdown 的第一行要直接进入内容主题；社交媒体截图优先以“这条微博分享了什么”“这篇小红书笔记讲了什么”这类自然小标题开头。
        - structuredMarkdown 的写法应接近：
          这条微博分享了什么
          这条微博介绍了具体地点、体验和推荐，保留截图里的关键名称。

          具体体验
          • 用完整句子总结体验、推荐、视觉内容和可行动信息。
          • 每条要像人在整理收藏笔记，不要像机器抽取字段。
        - 如果是社交媒体截图，要自然写出发布平台、发布时间、地点、互动数据，不要做成表格。
        - 如果有地点或店名，要放入 entities，并在 structuredMarkdown 里生成“地址导航”线索。
        - 如果截图或 OCR 中出现明确酒店、餐厅、店铺、景点、品牌名，必须在 title、summary、structuredMarkdown、entities 中保留原名，不要省略或泛化成“贵阳酒店”“某餐厅”。
        - 如果名称以口语方式出现，例如“来住珍珀”，要保留可见名称“珍珀”，并结合上下文说明它疑似酒店/住宿地点；不确定的完整店名写入 limitations，不要编造。
        - entities 只放未来搜索、收藏、导航真正有用的实体：酒店/餐厅/店铺/景点/城市、品牌、菜品、平台、话题。
        - 不要把手机型号、发布设备、状态栏信息、系统 UI、按钮文案、视频角标、互动入口写入 entities，例如 iPhone 17 Pro Max、LIVE、说点什么吧、转发、评论、赞。
        - 发布时间、截图时间、状态栏时间通常不要写入 entities；只有预订、订单、行程、活动、待办截止日期等可行动日期才进入 entities。社交媒体发布时间可以自然写在 structuredMarkdown 中。
        - 必须输出非空 title、summary、structuredMarkdown。
        - 不要输出“还没有足够文本生成摘要”等兜底文案；信息少时也要整理可确定事实，把不确定部分写入 limitations。
        - tags、entities 应尽量根据截图和 OCR 填充，除非截图确实没有可识别内容。
        - \(MemoryTagTaxonomy.promptInstruction.replacingOccurrences(of: "\n", with: "\n        - "))
        - summary 要像人写的一句话，不要以“用户在……”开头；社交媒体内容优先用“这是一篇/这条微博/博主分享……”。

        JSON 字段必须使用：
        {
          "title": "12-28字中文标题",
          "summary": "自然中文一句话总结",
          "structuredMarkdown": "自然中文记忆卡片正文，使用短小标题和 • 项目符号，不使用 Markdown 语法",
          "tags": ["购物"],
          "entities": ["酒店/餐厅/地点/品牌/菜品/平台/话题"],
          "limitations": ["无法确定的信息"]
        }
        """
    }

    private func promptText(for item: MemoryItem) -> String {
        """
        请分析这条记忆。

        来源：\(item.sourceAppName ?? item.sourceKind.label)
        URL：\(item.sourceURL?.absoluteString ?? "无")
        \(item.imageGroupPromptLine)
        OCR/文本：
        \(item.normalizedText.isEmpty ? item.rawText : item.normalizedText)

        已有附件：
        \(item.attachments.map { "- \($0.kind.label): \($0.filename)" }.joined(separator: "\n"))
        """
    }

    private func imageDataURLs(from item: MemoryItem) -> [String] {
        item.visionImageAttachments.compactMap { attachment in
            guard
                let url = attachment.localURL,
                let data = try? Data(contentsOf: url)
            else {
                return nil
            }

            let mimeType = mimeType(for: attachment, url: url)
            return "data:\(mimeType);base64,\(data.base64EncodedString())"
        }
    }

    private func mimeType(for attachment: CaptureAttachment, url: URL) -> String {
        if let identifier = attachment.uniformTypeIdentifier,
           let type = UTType(identifier),
           let mimeType = type.preferredMIMEType {
            return mimeType
        }

        switch url.pathExtension.lowercased() {
        case "png": return "image/png"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        default: return "image/jpeg"
        }
    }

    private func parsePayload(from data: Data) -> AIEnrichmentPayload? {
        if let payload = decodePayloadIfPresent(from: data) {
            return payload
        }

        guard let text = extractOutputText(from: data) else {
            return nil
        }

        if let jsonData = extractJSONObjectString(from: text)?.data(using: .utf8),
           let payload = try? JSONDecoder().decode(AIEnrichmentPayload.self, from: jsonData) {
            return payload
        }

        return nil
    }

    private func decodePayloadIfPresent(from data: Data) -> AIEnrichmentPayload? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any],
            dictionary.keys.contains(where: memoryPayloadKeys.contains)
        else {
            return nil
        }

        return try? JSONDecoder().decode(AIEnrichmentPayload.self, from: data)
    }

    private var memoryPayloadKeys: Set<String> {
        [
            "title",
            "summary",
            "structuredMarkdown",
            "tags",
            "entities",
            "limitations",
            "apiFailureMessage"
        ]
    }

    private func apiResponseFailureMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any]
        else {
            return nil
        }

        if let error = dictionary["error"] as? [String: Any],
           let message = (error["message"] as? String)?.trimmedNonEmpty {
            return "AI API 返回错误：\(message)"
        }

        let looksLikeResponsesAPIResult =
            (dictionary["object"] as? String) == "response" ||
            dictionary["output"] != nil ||
            dictionary["incomplete_details"] != nil

        if looksLikeResponsesAPIResult,
           let status = dictionary["status"] as? String,
           !["completed", "success"].contains(status.lowercased()) {
            var message = "AI API 返回状态 \(status)"
            if let incompleteDetails = dictionary["incomplete_details"] as? [String: Any],
               let reason = (incompleteDetails["reason"] as? String)?.trimmedNonEmpty {
                message += "：\(reason)"
            }
            return message
        }

        if let refusal = responseRefusalMessage(from: dictionary) {
            return "AI API 拒绝处理：\(refusal)"
        }

        return nil
    }

    private func responseRefusalMessage(from dictionary: [String: Any]) -> String? {
        guard let output = dictionary["output"] as? [[String: Any]] else { return nil }

        for item in output {
            guard let content = item["content"] as? [[String: Any]] else { continue }
            for contentItem in content {
                if let refusal = (contentItem["refusal"] as? String)?.trimmedNonEmpty {
                    return refusal
                }
            }
        }

        return nil
    }

    private func extractOutputText(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any]
        else {
            return String(data: data, encoding: .utf8)
        }

        if let outputText = dictionary["output_text"] as? String {
            return outputText
        }

        if let choices = dictionary["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }

        if let output = dictionary["output"] as? [[String: Any]] {
            let texts = output.flatMap { item -> [String] in
                guard let content = item["content"] as? [[String: Any]] else { return [] }
                return content.compactMap { contentItem in
                    contentItem["text"] as? String
                }
            }
            if !texts.isEmpty {
                return texts.joined(separator: "\n")
            }
        }

        return nil
    }

    private func extractJSONObjectString(from text: String) -> String? {
        guard
            let start = text.firstIndex(of: "{"),
            let end = text.lastIndex(of: "}"),
            start <= end
        else {
            return nil
        }

        return String(text[start...end])
    }

    private func failurePayload(_ message: String) -> AIEnrichmentPayload {
        AIEnrichmentPayload(
            title: nil,
            summary: nil,
            structuredMarkdown: nil,
            tags: nil,
            entities: nil,
            limitations: [message],
            apiFailureMessage: message
        )
    }

    private func apiFailureMessage(prefix: String, statusCode: Int, data: Data) -> String {
        var message = "\(prefix)（HTTP \(statusCode)）"
        if let apiMessage = apiErrorMessage(from: data), !apiMessage.isEmpty {
            message += "：\(apiMessage)"
        }
        return message
    }

    private func apiErrorMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any]
        else {
            return String(data: data, encoding: .utf8)?.trimmedNonEmpty
        }

        return (error["message"] as? String)?.trimmedNonEmpty
    }

    private func networkErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.localizedDescription
        }
        return error.localizedDescription
    }
}

private extension MemoryItem {
    var imageGroupPromptLine: String {
        let count = displayableImageAttachments.count
        guard sourceURL == nil, count > 1 else { return "" }
        return "图片组：这 \(count) 张图片来自同一次导入，默认互相关联。请按附件顺序整体理解并合并总结，不要拆成多条记忆。"
    }

    var visionImageAttachments: [CaptureAttachment] {
        let localImages = displayableImageAttachments.filter { $0.localURL != nil }
        guard sourceURL == nil, localImages.count > 1 else {
            return Array(localImages.prefix(1))
        }
        return localImages
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
