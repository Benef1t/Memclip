import Combine
import Foundation

nonisolated enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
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

nonisolated struct AIProviderConfiguration: Codable, Equatable {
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
    /// Fallback key used only for voice-memo transcription (OpenAI Whisper / gpt-4o-transcribe)
    /// when no OpenAI provider key is configured. See voice-memo plan §3.
    var voiceTranscriptionAPIKey: String?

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

    /// Resolves the key for voice-memo transcription: prefer the OpenAI provider key,
    /// then fall back to the dedicated voice transcription key (plan §3).
    func voiceTranscriptionKey() -> String {
        let openAI = apiKey(for: .openAI).trimmingCharacters(in: .whitespacesAndNewlines)
        if !openAI.isEmpty {
            return openAI
        }
        return (voiceTranscriptionAPIKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
    private static let updatedAtUserDefaultsKey = "ai.provider.configuration.updatedAt.v1"
    private let repository = MemoryRepository()
    private var localUpdatedAt: Date
    private var cloudUpdatedAtOverride: Date?
    private var isApplyingCloudConfiguration = false
    private var cloudExportTask: Task<Void, Never>?
    private var cloudImportTask: Task<Void, Never>?

    init() {
        let loaded = Self.load()
        self.configuration = loaded.configuration
        self.localUpdatedAt = loaded.updatedAt
        if Self.isCloudKitSyncEnabled {
            syncFromCloudKit()
        }
    }

    static func currentConfiguration() -> AIProviderConfiguration {
        load().configuration
    }

    func syncFromCloudKit() {
        guard Self.isCloudKitSyncEnabled else { return }
        cloudImportTask?.cancel()
        cloudImportTask = Task { [weak self, repository] in
            do {
                guard let payload = try await repository.importAppSettingsFromCloudKit() else {
                    guard Self.isCloudKitSyncEnabled else { return }
                    self?.scheduleCloudExportForCurrentConfiguration()
                    return
                }
                guard Self.isCloudKitSyncEnabled else { return }
                self?.applyCloudPayloadIfNewer(payload)
            } catch is CancellationError {
                return
            } catch {
                print("[MemClip] AI settings CloudKit import failed: \(error.localizedDescription)")
            }
        }
    }

    private static func load() -> (configuration: AIProviderConfiguration, updatedAt: Date) {
        guard let data = UserDefaults.standard.data(forKey: userDefaultsKey) else {
            return (.default, .distantPast)
        }

        guard let configuration = try? JSONDecoder().decode(AIProviderConfiguration.self, from: data) else {
            return (.default, .distantPast)
        }

        let updatedAt = UserDefaults.standard.object(forKey: updatedAtUserDefaultsKey) as? Date ?? Date()
        return (sanitized(configuration), updatedAt)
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
        let updatedAt = cloudUpdatedAtOverride ?? Date()
        localUpdatedAt = updatedAt
        UserDefaults.standard.set(data, forKey: Self.userDefaultsKey)
        UserDefaults.standard.set(updatedAt, forKey: Self.updatedAtUserDefaultsKey)
        // Mirror to App Group so the share extension can read AI config
        let sharedDefaults = UserDefaults(suiteName: AppConstants.appGroupIdentifier)
        sharedDefaults?.set(data, forKey: Self.userDefaultsKey)
        sharedDefaults?.set(updatedAt, forKey: Self.updatedAtUserDefaultsKey)

        guard !isApplyingCloudConfiguration else { return }
        scheduleCloudExport(configuration)
    }

    private func applyCloudPayloadIfNewer(_ payload: AppSettingsCloudPayload) {
        guard payload.updatedAt > localUpdatedAt else { return }
        cloudUpdatedAtOverride = payload.updatedAt
        isApplyingCloudConfiguration = true
        configuration = Self.sanitized(payload.aiProviderConfiguration)
        isApplyingCloudConfiguration = false
        cloudUpdatedAtOverride = nil
    }

    private func scheduleCloudExportForCurrentConfiguration() {
        scheduleCloudExport(configuration)
    }

    private func scheduleCloudExport(_ configuration: AIProviderConfiguration) {
        guard Self.isCloudKitSyncEnabled else { return }
        cloudExportTask?.cancel()
        cloudExportTask = Task { [repository] in
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
                guard Self.isCloudKitSyncEnabled else { return }
                try await repository.exportAppSettingsToCloudKit(configuration)
            } catch is CancellationError {
                return
            } catch {
                print("[MemClip] AI settings CloudKit export failed: \(error.localizedDescription)")
            }
        }
    }

    private static var isCloudKitSyncEnabled: Bool {
        (UserDefaults.standard.object(forKey: MemoryStoreDefaultsKey.cloudKitSyncEnabled) as? Bool)
            ?? AppConstants.defaultCloudKitSyncEnabled
    }
}
