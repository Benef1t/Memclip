import SwiftUI

struct CloudKitDiagnosticView: View {
    @ObservedObject var memoryStore: MemoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var report: CloudKitDiagnosticReport?
    @State private var isLoading = false
    @State private var diagnosticTask: Task<Void, Never>?
    @State private var xpcTimingLog: String?

    private let diagnosticService = CloudKitDiagnosticService()

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    Section {
                        HStack {
                            ProgressView()
                            Text("正在诊断 CloudKit")
                        }
                    }
                }

                xpcTimingSection

                if let report {
                    accountSection(report)
                    localStoreSection(report.localStore)
                    recordCountSection(report)
                    manifestSection(report.manifest)
                    appSettingsSection(report.appSettingsStatus)
                    differenceSection(report)
                    errorSection(report.errorMessages)
                    actionSection
                } else if !isLoading {
                    Section {
                        ContentUnavailableView(
                            "尚未生成诊断报告",
                            systemImage: "icloud",
                            description: Text("点按重新诊断以读取本地存储和 CloudKit 状态。")
                        )
                    }
                }
            }
            .navigationTitle("CloudKit 诊断")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        startDiagnostic()
                    } label: {
                        Label("重新诊断", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isLoading)
                }
            }
            .task {
                loadXPCTimingLog()
                await runDiagnostic()
            }
            .onDisappear {
                diagnosticTask?.cancel()
            }
        }
    }

    private func accountSection(_ report: CloudKitDiagnosticReport) -> some View {
        Section("账户") {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.accountStatus.title)
                        .font(.headline)
                    Text(report.accountStatus.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: report.accountStatus.isAvailable ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(report.accountStatus.isAvailable ? .green : .red)
            }

            DiagnosticInfoRow(title: "Container ID", value: report.containerIdentifier, monospaced: true)
            DiagnosticInfoRow(
                title: "生成时间",
                value: report.generatedAt.formatted(date: .abbreviated, time: .standard)
            )
        }
    }

    private func localStoreSection(_ localStore: CloudKitLocalStoreDiagnostic) -> some View {
        Section("本地存储") {
            DiagnosticInfoRow(title: "存储目录", value: localStore.storeDirectoryPath, monospaced: true)
            DiagnosticInfoRow(title: "SQLite 数据库", value: localStore.databasePath, monospaced: true)
            DiagnosticInfoRow(title: "存储目录大小", value: formattedBytes(localStore.storeByteCount))
            DiagnosticInfoRow(title: "SQLite 文件大小", value: formattedBytes(localStore.databaseByteCount))
        }
    }

    private func recordCountSection(_ report: CloudKitDiagnosticReport) -> some View {
        Section("记录数量") {
            DiagnosticInfoRow(title: "本地 MemoryItem", value: "\(report.localMemoryCount)")
            DiagnosticInfoRow(title: "云端 MemoryItem", value: "\(report.remoteMemoryRecordCount)")
            DiagnosticInfoRow(title: "Manifest MemoryItem", value: "\(report.manifest.memoryRecordCount)")
            DiagnosticInfoRow(title: "Manifest Attachment", value: "\(report.manifest.attachmentRecordCount)")
        }
    }

    private func manifestSection(_ manifest: CloudKitManifestDiagnostic) -> some View {
        Section("Manifest") {
            Label {
                Text(manifest.statusTitle)
            } icon: {
                Image(systemName: manifest.exists && manifest.isReadable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(manifest.exists && manifest.isReadable ? .green : .orange)
            }

            if let version = manifest.version {
                DiagnosticInfoRow(title: "Manifest 版本", value: "\(version)")
            }

            if let updatedAt = manifest.updatedAt {
                DiagnosticInfoRow(
                    title: "Manifest 更新时间",
                    value: updatedAt.formatted(date: .abbreviated, time: .standard)
                )
            }

            DiagnosticRecordNameList(
                title: String(localized: "Manifest 记录中存在但云端查不到"),
                recordNames: manifest.missingMemoryRecordNames
            )
            DiagnosticRecordNameList(
                title: String(localized: "云端存在但不在 Manifest 中"),
                recordNames: manifest.unmanifestedMemoryRecordNames
            )
        }
    }

    private func appSettingsSection(_ status: CloudKitAppSettingsDiagnostic) -> some View {
        Section("AppSettings") {
            Label {
                Text(status.statusTitle)
            } icon: {
                Image(systemName: status.exists && status.isReadable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(status.exists && status.isReadable ? .green : .orange)
            }

            if let updatedAt = status.updatedAt {
                DiagnosticInfoRow(
                    title: "AppSettings 更新时间",
                    value: updatedAt.formatted(date: .abbreviated, time: .standard)
                )
            }

            if let providerLabel = status.providerLabel {
                DiagnosticInfoRow(title: "AI Provider", value: providerLabel)
            }

            if let model = status.model {
                DiagnosticInfoRow(title: "AI Model", value: model)
            }
        }
    }

    private func differenceSection(_ report: CloudKitDiagnosticReport) -> some View {
        Section("差异") {
            if report.localOnlyItems.isEmpty && report.remoteOnlyItems.isEmpty && report.remoteRecordsWithoutItemID.isEmpty {
                Label("本地和云端 MemoryItem ID 一致", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            DiagnosticMemoryList(title: String(localized: "只在本地"), items: report.localOnlyItems)
            DiagnosticMemoryList(title: String(localized: "只在云端"), items: report.remoteOnlyItems)
            DiagnosticRecordNameList(
                title: String(localized: "云端缺少 itemID 字段"),
                recordNames: report.remoteRecordsWithoutItemID
            )
        }
    }

    private func errorSection(_ messages: [String]) -> some View {
        Section("错误信息") {
            if messages.isEmpty {
                Label("未发现 CloudKit 诊断错误", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                ForEach(messages, id: \.self) { message in
                    Label {
                        Text(message)
                            .textSelection(.enabled)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var xpcTimingSection: some View {
        Section("XPC Timing Log") {
            if let log = xpcTimingLog, !log.isEmpty {
                Text(log)
                    .font(.caption2)
                    .monospaced()
                    .textSelection(.enabled)
                Button("清除日志", role: .destructive) {
                    clearXPCTimingLog()
                }
            } else {
                Text("暂无 XPC 时序日志。从截图编辑器分享到 MemClip 后再查看。")
                    .foregroundStyle(.secondary)
            }
            Button("刷新") {
                loadXPCTimingLog()
            }
        }
    }

    private func loadXPCTimingLog() {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier) else { return }
        let file = container.appendingPathComponent("xpc_timing_log.txt")
        xpcTimingLog = try? String(contentsOf: file, encoding: .utf8)
    }

    private func clearXPCTimingLog() {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier) else { return }
        let file = container.appendingPathComponent("xpc_timing_log.txt")
        try? FileManager.default.removeItem(at: file)
        xpcTimingLog = nil
    }

    private var actionSection: some View {
        Section {
            Button {
                startDiagnostic()
            } label: {
                Label("重新诊断", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isLoading)

            Button {
                memoryStore.syncWithCloudKit()
            } label: {
                Label("强制全量同步", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(!memoryStore.isCloudKitSyncEnabled || memoryStore.cloudSyncStatus == .syncing)
        }
    }

    private func startDiagnostic() {
        diagnosticTask?.cancel()
        diagnosticTask = Task {
            await runDiagnostic()
        }
    }

    @MainActor
    private func runDiagnostic() async {
        isLoading = true
        let newReport = await diagnosticService.fetchDiagnosticReport()
        guard !Task.isCancelled else {
            isLoading = false
            return
        }
        report = newReport
        isLoading = false
    }

    private func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct DiagnosticInfoRow: View {
    var title: LocalizedStringKey
    var value: String
    var monospaced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value.isEmpty ? String(localized: "无") : value)
                .font(monospaced ? .caption : .body)
                .monospaced(monospaced)
                .textSelection(.enabled)
        }
    }
}

private struct DiagnosticMemoryList: View {
    var title: String
    var items: [CloudKitDiagnosticMemorySummary]

    var body: some View {
        if !items.isEmpty {
            DisclosureGroup {
                ForEach(items) { item in
                    DiagnosticMemoryRow(item: item)
                }
            } label: {
                Text(String(format: String(localized: "%@：%d 条"), title, items.count))
            }
        }
    }
}

private struct DiagnosticMemoryRow: View {
    var item: CloudKitDiagnosticMemorySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title.isEmpty ? String(localized: "未命名记忆") : item.title)
                .font(.subheadline)
            Text(item.id.uuidString)
                .font(.caption2)
                .monospaced()
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(item.recordName)
                .font(.caption2)
                .monospaced()
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}

private struct DiagnosticRecordNameList: View {
    var title: String
    var recordNames: [String]

    var body: some View {
        if !recordNames.isEmpty {
            DisclosureGroup {
                ForEach(recordNames, id: \.self) { recordName in
                    Text(recordName)
                        .font(.caption)
                        .monospaced()
                        .textSelection(.enabled)
                }
            } label: {
                Text(String(format: String(localized: "%@：%d 条"), title, recordNames.count))
            }
        }
    }
}
