import Foundation

enum AITextGenerationError: LocalizedError {
    case unavailable(String)
    case invalidRequest(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message), .invalidRequest(let message), .invalidResponse(let message):
            message
        }
    }
}

struct AITextGenerationService {
    func generateText(
        systemPrompt: String,
        userPrompt: String,
        maxOutputTokens: Int
    ) async throws -> String {
        let configuration = await MainActor.run {
            AIProviderSettingsStore.currentConfiguration()
        }

        switch configuration.provider {
        case .openAI:
            return try await generateWithOpenAICompatibleAPI(
                configuration: configuration,
                provider: .openAI,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                maxOutputTokens: maxOutputTokens
            )
        case .customURL:
            return try await generateWithOpenAICompatibleAPI(
                configuration: configuration,
                provider: .customURL,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                maxOutputTokens: maxOutputTokens
            )
        case .gemini:
            return try await generateWithGemini(
                configuration: configuration,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                maxOutputTokens: maxOutputTokens
            )
        case .local:
            throw AITextGenerationError.unavailable("AI 文本生成需要可用的模型。请先在 AI 设置中选择 OpenAI API 或自定义 API URL。")
        case .appleIntelligence:
            throw AITextGenerationError.unavailable("当前 AI 文本生成暂不走 Apple Intelligence，本版本请使用 OpenAI API 或自定义 API URL。")
        case .chatGPTLogin:
            throw AITextGenerationError.unavailable("ChatGPT 登录态不是官方 App 内 API；请改用 OpenAI API Key 或自己的后端代理 URL。")
        }
    }

    private func generateWithOpenAICompatibleAPI(
        configuration: AIProviderConfiguration,
        provider: AIProviderKind,
        systemPrompt: String,
        userPrompt: String,
        maxOutputTokens: Int
    ) async throws -> String {
        let endpointString = configuration.endpointURL(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let endpoint = URL(string: endpointString), !endpointString.isEmpty else {
            throw AITextGenerationError.invalidRequest("AI API 未调用：请先填写有效的 Endpoint URL。")
        }

        let model = configuration.model(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw AITextGenerationError.invalidRequest("AI API 未调用：请先填写模型名称。")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let apiKey = configuration.apiKey(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let body: [String: Any] = [
            "model": model,
            "input": [
                [
                    "role": "developer",
                    "content": [
                        [
                            "type": "input_text",
                            "text": systemPrompt
                        ]
                    ]
                ],
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "input_text",
                            "text": userPrompt
                        ]
                    ]
                ]
            ],
            "max_output_tokens": maxOutputTokens
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AITextGenerationError.invalidResponse("AI API 响应无效：服务器没有返回 HTTP 响应。")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AITextGenerationError.invalidResponse(apiFailureMessage(prefix: "AI API 请求失败", statusCode: httpResponse.statusCode, data: data))
        }

        if let message = apiResponseFailureMessage(from: data) {
            throw AITextGenerationError.invalidResponse(message)
        }

        guard let text = openAIOutputText(from: data)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AITextGenerationError.invalidResponse("AI API 响应中没有可用文本。")
        }
        return text
    }

    private func generateWithGemini(
        configuration: AIProviderConfiguration,
        systemPrompt: String,
        userPrompt: String,
        maxOutputTokens: Int
    ) async throws -> String {
        let apiKey = configuration.apiKey(for: .gemini).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw AITextGenerationError.invalidRequest("Gemini API 未调用：请先在 AI 设置中填写 API Key。")
        }

        let model = configuration.model(for: .gemini)
        guard var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw AITextGenerationError.invalidRequest("Gemini API 未调用：模型名称无效。")
        }
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let endpoint = components.url else {
            throw AITextGenerationError.invalidRequest("Gemini API 未调用：无法生成请求 URL。")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        [
                            "text": "\(systemPrompt)\n\n\(userPrompt)"
                        ]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.2,
                "maxOutputTokens": maxOutputTokens
            ]
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AITextGenerationError.invalidResponse("Gemini API 响应无效：服务器没有返回 HTTP 响应。")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AITextGenerationError.invalidResponse(apiFailureMessage(prefix: "Gemini API 请求失败", statusCode: httpResponse.statusCode, data: data))
        }

        guard let text = geminiOutputText(from: data)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AITextGenerationError.invalidResponse("Gemini API 响应中没有可用文本。")
        }
        return text
    }

    private func openAIOutputText(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let text = object["output_text"] as? String, !text.isEmpty {
            return text
        }

        guard let output = object["output"] as? [[String: Any]] else {
            return nil
        }

        var pieces: [String] = []
        for item in output {
            guard let content = item["content"] as? [[String: Any]] else { continue }
            for part in content {
                if let text = part["text"] as? String {
                    pieces.append(text)
                } else if let text = part["content"] as? String {
                    pieces.append(text)
                }
            }
        }

        return pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func geminiOutputText(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let candidates = object["candidates"] as? [[String: Any]]
        else {
            return nil
        }

        var pieces: [String] = []
        for candidate in candidates {
            guard
                let content = candidate["content"] as? [String: Any],
                let parts = content["parts"] as? [[String: Any]]
            else {
                continue
            }
            pieces.append(contentsOf: parts.compactMap { $0["text"] as? String })
        }
        return pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func apiResponseFailureMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any],
            let message = error["message"] as? String,
            !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        return message
    }

    private func apiFailureMessage(prefix: String, statusCode: Int, data: Data) -> String {
        if let message = apiResponseFailureMessage(from: data) {
            return "\(prefix)（HTTP \(statusCode)）：\(message)"
        }

        let raw = String(String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(240) ?? "")
        guard !raw.isEmpty else {
            return "\(prefix)（HTTP \(statusCode)）。"
        }
        return "\(prefix)（HTTP \(statusCode)）：\(raw)"
    }
}
