import Foundation

struct AIProviderConnectionTestResult: Equatable {
    var succeeded: Bool
    var title: String
    var message: String
    var details: [String]
}

struct AIProviderConnectionTester {
    func test(configuration: AIProviderConfiguration) async -> AIProviderConnectionTestResult {
        switch configuration.provider {
        case .customURL, .openAI:
            return await testOpenAICompatible(configuration: configuration)
        case .gemini:
            return await testGemini(configuration: configuration)
        default:
            return .failure(
                title: String(localized: "当前 Provider 不支持测试"),
                message: String(localized: "请选择 OpenAI API、自定义 API URL 或 Gemini API 后再测试。"),
                details: []
            )
        }
    }

    private func testOpenAICompatible(configuration: AIProviderConfiguration) async -> AIProviderConnectionTestResult {
        let provider = configuration.provider
        let endpointString = configuration.endpointURL(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let endpoint = URL(string: endpointString), !endpointString.isEmpty else {
            return .failure(title: String(localized: "Endpoint 无效"), message: String(localized: "请先填写有效的 API URL。"), details: [])
        }

        let apiKey = configuration.apiKey(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == .openAI, apiKey.isEmpty {
            return .failure(title: String(localized: "缺少 API Key"), message: String(localized: "请先填写 OpenAI API Key。"), details: [])
        }

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": configuration.model(for: provider),
                "input": "Reply with exactly: ok",
                "max_output_tokens": 16
            ])

            let startedAt = Date()
            let (data, response) = try await URLSession.shared.data(for: request)
            let latency = Date().timeIntervalSince(startedAt)
            guard let httpResponse = response as? HTTPURLResponse else {
                return .failure(title: String(localized: "响应无效"), message: String(localized: "服务器没有返回 HTTP 响应。"), details: [])
            }

            let requestID = httpResponse.value(forHTTPHeaderField: "x-request-id")
            let context = ResponseContext(
                statusCode: httpResponse.statusCode,
                requestID: requestID,
                latency: latency,
                model: configuration.model(for: provider)
            )

            guard (200..<300).contains(httpResponse.statusCode) else {
                return failedHTTPResult(data: data, context: context)
            }

            return successfulOpenAIResult(data: data, context: context)
        } catch {
            return .failure(
                title: String(localized: "连接失败"),
                message: networkErrorMessage(error),
                details: [
                    String(format: String(localized: "Provider：%@"), provider.label),
                    String(format: String(localized: "Model：%@"), configuration.model(for: provider))
                ]
            )
        }
    }

    private func testGemini(configuration: AIProviderConfiguration) async -> AIProviderConnectionTestResult {
        let apiKey = configuration.apiKey(for: .gemini).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            return .failure(title: String(localized: "缺少 API Key"), message: String(localized: "请先填写 Gemini API Key。"), details: [])
        }

        let model = configuration.model(for: .gemini)
        guard var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            return .failure(
                title: String(localized: "模型名称无效"),
                message: String(localized: "无法为当前 Gemini 模型生成测试 URL。"),
                details: [String(format: String(localized: "Model：%@"), model)]
            )
        }
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let endpoint = components.url else {
            return .failure(
                title: String(localized: "Endpoint 无效"),
                message: String(localized: "无法生成 Gemini 测试 URL。"),
                details: [String(format: String(localized: "Model：%@"), model)]
            )
        }

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "contents": [
                    [
                        "role": "user",
                        "parts": [
                            ["text": "Reply with exactly: ok"]
                        ]
                    ]
                ],
                "generationConfig": [
                    "maxOutputTokens": 16
                ]
            ])

            let startedAt = Date()
            let (data, response) = try await URLSession.shared.data(for: request)
            let latency = Date().timeIntervalSince(startedAt)
            guard let httpResponse = response as? HTTPURLResponse else {
                return .failure(title: String(localized: "响应无效"), message: String(localized: "服务器没有返回 HTTP 响应。"), details: [])
            }

            let context = ResponseContext(
                statusCode: httpResponse.statusCode,
                requestID: nil,
                latency: latency,
                model: model
            )

            guard (200..<300).contains(httpResponse.statusCode) else {
                return failedHTTPResult(data: data, context: context)
            }

            return .success(
                title: String(localized: "API 测试成功"),
                message: String(localized: "Gemini API Key 可用，模型已返回响应。"),
                details: successDetails(context: context, outputText: extractGeminiOutputText(from: data))
            )
        } catch {
            return .failure(
                title: String(localized: "连接失败"),
                message: networkErrorMessage(error),
                details: [
                    String(format: String(localized: "Provider：%@"), AIProviderKind.gemini.label),
                    String(format: String(localized: "Model：%@"), model)
                ]
            )
        }
    }

    private func successfulOpenAIResult(data: Data, context: ResponseContext) -> AIProviderConnectionTestResult {
        let object = jsonObject(from: data)
        let status = object?["status"] as? String
        let responseID = object?["id"] as? String
        var details = successDetails(context: context, outputText: extractOutputText(from: data))
        if let status, !status.isEmpty {
            details.append("Response status：\(status)")
        }
        if let responseID, !responseID.isEmpty {
            details.append("Response id：\(responseID)")
        }

        return .success(
            title: String(localized: "API 测试成功"),
            message: String(localized: "OpenAI Responses API 调用成功，当前 API Key 和模型可用。"),
            details: details
        )
    }

    private func failedHTTPResult(data: Data, context: ResponseContext) -> AIProviderConnectionTestResult {
        let apiError = parseError(from: data)
        var details = [
            String(format: String(localized: "HTTP 状态：%d"), context.statusCode),
            String(format: String(localized: "Model：%@"), context.model),
            String(format: String(localized: "耗时：%.2fs"), context.latency)
        ]
        if let requestID = context.requestID, !requestID.isEmpty {
            details.append("Request id：\(requestID)")
        }
        if let type = apiError.type, !type.isEmpty {
            details.append("Error type：\(type)")
        }
        if let code = apiError.code, !code.isEmpty {
            details.append("Error code：\(code)")
        }

        return .failure(
            title: title(for: context.statusCode),
            message: apiError.message ?? fallbackMessage(for: context.statusCode),
            details: details
        )
    }

    private func successDetails(context: ResponseContext, outputText: String?) -> [String] {
        var details = [
            String(format: String(localized: "HTTP 状态：%d"), context.statusCode),
            String(format: String(localized: "Model：%@"), context.model),
            String(format: String(localized: "耗时：%.2fs"), context.latency)
        ]
        if let requestID = context.requestID, !requestID.isEmpty {
            details.append("Request id：\(requestID)")
        }
        if let outputText, !outputText.isEmpty {
            details.append(String(format: String(localized: "返回：%@"), outputText))
        }
        return details
    }

    private func parseError(from data: Data) -> APIErrorPayload {
        guard let object = jsonObject(from: data) else {
            return APIErrorPayload(message: String(data: data, encoding: .utf8), type: nil, code: nil)
        }

        if let error = object["error"] as? [String: Any] {
            return APIErrorPayload(
                message: error["message"] as? String,
                type: error["type"] as? String,
                code: error["code"].map { "\($0)" }
            )
        }

        return APIErrorPayload(message: String(data: data, encoding: .utf8), type: nil, code: nil)
    }

    private func extractOutputText(from data: Data) -> String? {
        guard let object = jsonObject(from: data) else {
            return nil
        }

        if let outputText = object["output_text"] as? String {
            return outputText.trimmedNonEmpty
        }

        if let output = object["output"] as? [[String: Any]] {
            let texts = output.flatMap { item -> [String] in
                guard let content = item["content"] as? [[String: Any]] else { return [] }
                return content.compactMap { contentItem in
                    contentItem["text"] as? String
                }
            }
            return texts.joined(separator: "\n").trimmedNonEmpty
        }

        return nil
    }

    private func extractGeminiOutputText(from data: Data) -> String? {
        guard
            let object = jsonObject(from: data),
            let candidates = object["candidates"] as? [[String: Any]],
            let content = candidates.first?["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]]
        else {
            return nil
        }

        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmedNonEmpty
    }

    private func jsonObject(from data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func title(for statusCode: Int) -> String {
        switch statusCode {
        case 400: String(localized: "请求格式有误")
        case 401: String(localized: "认证失败")
        case 403: String(localized: "没有权限")
        case 404: String(localized: "Endpoint 或模型不存在")
        case 408: String(localized: "请求超时")
        case 429: String(localized: "限流或额度不足")
        case 500..<600: String(localized: "服务端错误")
        default: String(localized: "API 测试失败")
        }
    }

    private func fallbackMessage(for statusCode: Int) -> String {
        switch statusCode {
        case 400: String(localized: "请求参数不完整或模型不支持当前请求格式，请检查模型名称。")
        case 401: String(localized: "API Key 无效、过期或没有正确附加到 Authorization header。")
        case 403: String(localized: "当前 API Key 或项目没有访问该资源的权限。")
        case 404: String(localized: "请检查 Endpoint URL 和模型名称是否正确。")
        case 429: String(localized: "请求过快、额度不足或账户达到当前限额。")
        case 500..<600: String(localized: "服务端暂时不可用，请稍后重试。")
        default: String(localized: "服务器返回了非成功状态码。")
        }
    }

    private func networkErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return String(localized: "当前设备没有可用网络连接。")
            case .timedOut:
                return String(localized: "请求超时，请稍后重试。")
            case .cannotFindHost, .cannotConnectToHost:
                return String(localized: "无法连接到 API 服务器，请检查 Endpoint 或网络代理。")
            case .secureConnectionFailed:
                return String(localized: "TLS 连接失败，请检查网络环境或代理证书。")
            default:
                return urlError.localizedDescription
            }
        }

        return error.localizedDescription
    }

    private struct ResponseContext {
        var statusCode: Int
        var requestID: String?
        var latency: TimeInterval
        var model: String
    }

    private struct APIErrorPayload {
        var message: String?
        var type: String?
        var code: String?
    }
}

private extension AIProviderConnectionTestResult {
    static func success(title: String, message: String, details: [String]) -> AIProviderConnectionTestResult {
        AIProviderConnectionTestResult(succeeded: true, title: title, message: message, details: details)
    }

    static func failure(title: String, message: String, details: [String]) -> AIProviderConnectionTestResult {
        AIProviderConnectionTestResult(succeeded: false, title: title, message: message, details: details)
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
