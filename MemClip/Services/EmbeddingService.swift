import Foundation

/// Generates dense vector embeddings via OpenAI's `text-embedding-3-small` model.
///
/// This is the only embedding provider (vector-search plan). The OpenAI API key is read
/// from the shared `AIProviderSettings`, mirroring how `AIEnrichmentService` resolves it.
/// `embed(_:)` returns a 1536-dimension `[Float]`.
nonisolated struct EmbeddingService {
    enum EmbeddingError: LocalizedError {
        case emptyInput
        case missingAPIKey
        case invalidResponse(String)
        case requestFailed(String)

        var errorDescription: String? {
            switch self {
            case .emptyInput:
                return "Embedding 输入为空。"
            case .missingAPIKey:
                return "Embedding 未调用：请先在 AI 设置中填写 OpenAI API Key。"
            case .invalidResponse(let message):
                return "Embedding 响应无效：\(message)"
            case .requestFailed(let message):
                return "Embedding 请求失败：\(message)"
            }
        }
    }

    static let dimension = 1536
    static let model = "text-embedding-3-small"

    private let endpoint = URL(string: "https://api.openai.com/v1/embeddings")!
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func embed(_ text: String) async throws -> [Float] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw EmbeddingError.emptyInput }

        let apiKey = await MainActor.run {
            AIProviderSettingsStore.currentConfiguration().apiKey(for: .openAI)
        }
        .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw EmbeddingError.missingAPIKey }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": Self.model,
            "input": trimmed
        ])

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw EmbeddingError.requestFailed(networkErrorMessage(error))
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw EmbeddingError.invalidResponse("服务器没有返回 HTTP 响应。")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw EmbeddingError.requestFailed(
                "HTTP \(httpResponse.statusCode)\(apiErrorSuffix(from: data))"
            )
        }

        return try Self.parseEmbedding(from: data)
    }

    static func parseEmbedding(from data: Data) throws -> [Float] {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let entries = object["data"] as? [[String: Any]],
            let first = entries.first,
            let rawValues = first["embedding"] as? [Any]
        else {
            throw EmbeddingError.invalidResponse("未找到 embedding 字段。")
        }

        let floats = rawValues.compactMap { ($0 as? NSNumber)?.floatValue }
        guard floats.count == rawValues.count, !floats.isEmpty else {
            throw EmbeddingError.invalidResponse("embedding 数组包含非数值元素。")
        }
        return floats
    }

    private func apiErrorSuffix(from data: Data) -> String {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any],
            let message = (error["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !message.isEmpty
        else {
            return ""
        }
        return "：\(message)"
    }

    private func networkErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.localizedDescription
        }
        return error.localizedDescription
    }
}
