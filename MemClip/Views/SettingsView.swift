import SwiftUI

struct SettingsView: View {
    @ObservedObject var settingsStore: AIProviderSettingsStore
    @ObservedObject var memoryStore: MemoryStore
    @ObservedObject var appSecuritySettingsStore: AppSecuritySettingsStore
    @ObservedObject var biometricService: BiometricAuthenticationService
    @Environment(\.dismiss) private var dismiss
    @State private var isTestingAPI = false
    @State private var testResult: AIProviderConnectionTestResult?
    @State private var testTask: Task<Void, Never>?

    private let connectionTester = AIProviderConnectionTester()

    var body: some View {
        NavigationStack {
            Form {
                appUnlockSection

                Section("AI Provider") {
                    Picker("API 类型", selection: providerBinding) {
                        ForEach(AIProviderKind.selectableCases) { provider in
                            Label(provider.label, systemImage: provider.systemImage)
                                .tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if settingsStore.configuration.provider == .customURL {
                    Section("自定义 API URL") {
                        TextField("Endpoint URL", text: endpointURLBinding)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()

                        SecureField("API Key，可选", text: apiKeyBinding)

                        TextField("Model，可选", text: modelBinding)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    apiTestSection
                }

                if settingsStore.configuration.provider == .openAI {
                    Section("OpenAI API") {
                        SecureField("OpenAI API Key", text: apiKeyBinding)

                        Picker("Model", selection: modelBinding) {
                            ForEach(AIProviderKind.openAIModelOptions, id: \.self) { model in
                                Text(model).tag(model)
                            }
                        }
                    }

                    apiTestSection
                }

                if AppConstants.isICloudDriveSyncEnabled {
                    iCloudDriveSection
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            biometricService.refreshAvailability()
        }
        .onDisappear {
            cancelAPITest()
        }
    }

    private var appUnlockSection: some View {
        Section {
            Toggle(isOn: biometricUnlockBinding) {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(format: String(localized: "打开 MemClip 时需要 %@"), biometricService.availability.biometryName))
                        Text(biometricService.availability.detailText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: biometricService.availability.systemImage)
                        .foregroundStyle(.blue)
                }
            }
            .disabled(!biometricService.availability.canAuthenticate)
        } header: {
            Text("App 解锁")
        } footer: {
            Text("这只保护 App 入口，不会加密已经保存在本机或 iCloud Drive 的记忆文件。")
        }
    }

    private var iCloudDriveSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: memoryStore.iCloudSyncStatus.systemImage)
                    .font(.title3)
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 4) {
                    Text(memoryStore.iCloudSyncStatus.title)
                        .font(.headline)
                    Text(memoryStore.iCloudSyncStatus.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if case .syncing = memoryStore.iCloudSyncStatus {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 4)

            Button {
                memoryStore.syncWithICloudDrive()
            } label: {
                Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
            }
        } header: {
            Text("iCloud Drive")
        } footer: {
            Text("已识别的记忆和本地附件会同步到 iCloud Drive 的 MemClip 文件夹。API Key 和自定义 API 设置只保存在本机。")
        }
    }

    private var apiTestSection: some View {
        Section {
            Button {
                testAPI()
            } label: {
                HStack {
                    Label(String(localized: isTestingAPI ? "正在测试 API" : "测试 API"), systemImage: "network")
                    Spacer()
                    if isTestingAPI {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(isTestingAPI)

            if let testResult {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        testResult.title,
                        systemImage: testResult.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill"
                    )
                    .font(.headline)
                    .foregroundStyle(testResult.succeeded ? .green : .red)

                    Text(testResult.message)
                        .font(.subheadline)

                    if !testResult.details.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(testResult.details, id: \.self) { detail in
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } footer: {
            Text("使用当前 API Key 和模型发送一条极小文本请求。")
        }
    }

    private var biometricUnlockBinding: Binding<Bool> {
        Binding {
            appSecuritySettingsStore.requiresBiometricUnlock
        } set: { requiresUnlock in
            biometricService.refreshAvailability()
            guard !requiresUnlock || biometricService.availability.canAuthenticate else {
                appSecuritySettingsStore.requiresBiometricUnlock = false
                return
            }
            appSecuritySettingsStore.requiresBiometricUnlock = requiresUnlock
        }
    }

    private var providerBinding: Binding<AIProviderKind> {
        Binding {
            if AIProviderKind.selectableCases.contains(settingsStore.configuration.provider) {
                return settingsStore.configuration.provider
            }
            return .openAI
        } set: { provider in
            testResult = nil
            var configuration = settingsStore.configuration
            configuration.selectProvider(provider)
            settingsStore.configuration = configuration
        }
    }

    private var endpointURLBinding: Binding<String> {
        Binding {
            settingsStore.configuration.endpointURL(for: settingsStore.configuration.provider)
        } set: { value in
            testResult = nil
            var configuration = settingsStore.configuration
            configuration.setEndpointURL(value)
            settingsStore.configuration = configuration
        }
    }

    private var apiKeyBinding: Binding<String> {
        Binding {
            settingsStore.configuration.apiKey(for: settingsStore.configuration.provider)
        } set: { value in
            testResult = nil
            var configuration = settingsStore.configuration
            configuration.setAPIKey(value)
            settingsStore.configuration = configuration
        }
    }

    private var modelBinding: Binding<String> {
        Binding {
            settingsStore.configuration.model(for: settingsStore.configuration.provider)
        } set: { value in
            testResult = nil
            var configuration = settingsStore.configuration
            configuration.setModel(value)
            settingsStore.configuration = configuration
        }
    }

    private func testAPI() {
        testTask?.cancel()
        isTestingAPI = true
        testResult = nil

        let configuration = settingsStore.configuration
        testTask = Task {
            let result = await connectionTester.test(configuration: configuration)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                testResult = result
                isTestingAPI = false
                testTask = nil
            }
        }
    }

    private func cancelAPITest() {
        testTask?.cancel()
        testTask = nil
        isTestingAPI = false
    }
}
