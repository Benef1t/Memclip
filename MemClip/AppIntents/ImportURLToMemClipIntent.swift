import AppIntents
import Combine
import Foundation

struct ImportURLToMemClipIntent: AppIntent {
    static var title: LocalizedStringResource = "导入链接到 MemClip"
    static var description = IntentDescription("打开 MemClip 确认并识别一个网页链接。")
    @available(*, deprecated, message: "Use supportedModes when the minimum deployment target moves to iOS 26.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "链接",
        description: "要导入到 MemClip 的网页链接",
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var url: URL

    static var parameterSummary: some ParameterSummary {
        Summary("导入 \(\.$url) 到 MemClip")
    }

    init() {}

    init(url: URL) {
        self.url = url
    }

    func perform() async throws -> some IntentResult {
        guard Self.isSupportedWebURL(url) else {
            return .result()
        }

        await MainActor.run {
            MemClipIntentRouter.shared.enqueueURLImport(url)
        }

        return .result()
    }

    private static func isSupportedWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}

struct MemClipAppShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .blue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ImportURLToMemClipIntent(),
            phrases: [
                "Import URL to \(.applicationName)",
                "Save link to \(.applicationName)",
                "用 \(.applicationName) 保存链接"
            ],
            shortTitle: "导入链接",
            systemImageName: "link.badge.plus"
        )
        AppShortcut(
            intent: ImportImageToMemClipIntent(),
            phrases: [
                "Save screenshot to \(.applicationName)",
                "用 \(.applicationName) 保存截图",
                "保存图片到 \(.applicationName)"
            ],
            shortTitle: "保存截图",
            systemImageName: "camera.viewfinder"
        )
    }
}

struct PendingIntentURLImport: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}

struct PendingIntentImageImport: Identifiable, Equatable {
    let id = UUID()
    let shareID: UUID
}

@MainActor
final class MemClipIntentRouter: ObservableObject {
    static let shared = MemClipIntentRouter()

    @Published private(set) var pendingURLImport: PendingIntentURLImport?
    @Published private(set) var pendingImageImport: PendingIntentImageImport?

    private init() {}

    func enqueueURLImport(_ url: URL) {
        pendingURLImport = PendingIntentURLImport(url: url)
    }

    func consumePendingURLImport() -> PendingIntentURLImport? {
        defer { pendingURLImport = nil }
        return pendingURLImport
    }

    func enqueueImageImport(_ shareID: UUID) {
        pendingImageImport = PendingIntentImageImport(shareID: shareID)
    }

    func consumePendingImageImport() -> PendingIntentImageImport? {
        defer { pendingImageImport = nil }
        return pendingImageImport
    }
}
