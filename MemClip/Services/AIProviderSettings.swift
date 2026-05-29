import Combine
import Foundation

enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
    case local
    case appleIntelligence
    case customURL
    case openAI
    case gemini
    case chatGPTLogin

    var id: String { rawValue }

    static let selectableCases: [AIProviderKind] = [.openAI, .customURL]
    static let openAIModelOptions = ["gpt-4o-mini", "gpt-5.4-mini", "gpt-5.4-nano"]

    var label: String {
        switch self {
        case .local: String(localized: "本地 OCR + 规则")
        case .appleIntelligence: "Apple Intelligence"
        case .customURL: String(localized: "自定义 API URL")
        case .openAI: "OpenAI API"
        case .gemini: "Gemini API"
        case .chatGPTLogin: String(localized: "ChatGPT 登录")
        }
    }

    var shortLabel: String {
        switch self {
        case .customURL: String(localized: "自定义")
        case .openAI: "OpenAI"
        case .gemini: "Gemini"
        default: label
        }
    }

    var systemImage: String {
        switch self {
        case .customURL: "link"
        case .openAI: "sparkles"
        case .gemini: "diamond"
        default: "cpu"
        }
    }

    var defaultModel: String {
        switch self {
        case .customURL: ""
        case .openAI: Self.openAIModelOptions[0]
        case .gemini: "gemini-2.5-flash-lite"
        default: "gpt-5"
        }
    }

    var defaultEndpointURL: String {
        switch self {
        case .customURL: ""
        case .openAI: "https://api.openai.com/v1/responses"
        default: ""
        }
    }
}

struct AIProviderConfiguration: Codable, Equatable {
    var provider: AIProviderKind
    var endpointURL: String
    var apiKey: String
    var model: String
    var sendImages: Bool
    var customEndpointURL: String?
    var customAPIKey: String?
    var customModel: String?
    var openAIAPIKey: String?
    var openAIModel: String?
    var geminiAPIKey: String?
    var geminiModel: String?

    static let `default` = AIProviderConfiguration(
        provider: .openAI,
        endpointURL: AIProviderKind.openAI.defaultEndpointURL,
        apiKey: "",
        model: AIProviderKind.openAI.defaultModel,
        sendImages: true
    )

    mutating func selectProvider(_ provider: AIProviderKind) {
        self.provider = provider
        endpointURL = endpointURL(for: provider)
        apiKey = apiKey(for: provider)
        model = model(for: provider)
        sendImages = true
    }

    func endpointURL(for provider: AIProviderKind? = nil) -> String {
        let targetProvider = provider ?? self.provider
        switch targetProvider {
        case .customURL:
            return customEndpointURL ?? ""
        case .openAI:
            return AIProviderKind.openAI.defaultEndpointURL
        default:
            return ""
        }
    }

    func apiKey(for provider: AIProviderKind? = nil) -> String {
        let targetProvider = provider ?? self.provider
        switch targetProvider {
        case .customURL:
            return customAPIKey ?? ""
        case .openAI:
            return openAIAPIKey ?? (self.provider == .openAI ? apiKey : "")
        case .gemini:
            return geminiAPIKey ?? (self.provider == .gemini ? apiKey : "")
        default:
            return apiKey
        }
    }

    func model(for provider: AIProviderKind? = nil) -> String {
        let targetProvider = provider ?? self.provider
        let value: String?
        switch targetProvider {
        case .customURL:
            value = customModel ?? ""
        case .openAI:
            value = openAIModel ?? (self.provider == .openAI ? model : nil)
        case .gemini:
            value = geminiModel ?? (self.provider == .gemini ? model : nil)
        default:
            value = model
        }

        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if targetProvider == .openAI,
           !AIProviderKind.openAIModelOptions.contains(trimmed) {
            return targetProvider.defaultModel
        }
        return trimmed.isEmpty ? targetProvider.defaultModel : trimmed
    }

    mutating func setEndpointURL(_ value: String) {
        endpointURL = value
        if provider == .customURL {
            customEndpointURL = value
        }
    }

    mutating func setAPIKey(_ value: String) {
        apiKey = value
        switch provider {
        case .customURL:
            customAPIKey = value
        case .openAI:
            openAIAPIKey = value
        case .gemini:
            geminiAPIKey = value
        default:
            break
        }
    }

    mutating func setModel(_ value: String) {
        model = value
        switch provider {
        case .customURL:
            customModel = value
        case .openAI:
            openAIModel = value
        case .gemini:
            geminiModel = value
        default:
            break
        }
    }
}

@MainActor
final class AIProviderSettingsStore: ObservableObject {
    @Published var configuration: AIProviderConfiguration {
        didSet { save() }
    }

    private static let userDefaultsKey = "ai.provider.configuration.v1"

    init() {
        self.configuration = Self.load()
    }

    static func currentConfiguration() -> AIProviderConfiguration {
        load()
    }

    private static func load() -> AIProviderConfiguration {
        guard
            let data = UserDefaults.standard.data(forKey: userDefaultsKey),
            let configuration = try? JSONDecoder().decode(AIProviderConfiguration.self, from: data)
        else {
            return .default
        }
        return sanitized(configuration)
    }

    private static func sanitized(_ configuration: AIProviderConfiguration) -> AIProviderConfiguration {
        guard AIProviderKind.selectableCases.contains(configuration.provider) else {
            return .default
        }

        var updated = configuration
        if updated.provider == .openAI,
           updated.openAIModel == nil,
           updated.model == "gpt-5.4-mini" {
            updated.model = updated.provider.defaultModel
        }
        if updated.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.model = updated.provider.defaultModel
        }
        if updated.provider == .openAI,
           updated.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.endpointURL = updated.provider.defaultEndpointURL
        }
        updated.sendImages = true
        updated.endpointURL = updated.endpointURL(for: updated.provider)
        updated.apiKey = updated.apiKey(for: updated.provider)
        updated.model = updated.model(for: updated.provider)
        return updated
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        UserDefaults.standard.set(data, forKey: Self.userDefaultsKey)
        // Mirror to App Group so the share extension can read AI config
        UserDefaults(suiteName: AppConstants.appGroupIdentifier)?
            .set(data, forKey: Self.userDefaultsKey)
    }
}
