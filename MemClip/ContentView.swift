import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum MemoryTheme {
    static let background = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let panel = Color(red: 0.10, green: 0.11, blue: 0.14)
    static let surface = Color(red: 0.13, green: 0.14, blue: 0.17)
    static let elevatedSurface = Color(red: 0.17, green: 0.18, blue: 0.22)
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var store = MemoryStore()
    @StateObject private var settingsStore = AIProviderSettingsStore()
    @ObservedObject private var intentRouter = MemClipIntentRouter.shared
    @State private var selectedItemID: MemoryItem.ID?
    @State private var showingFileImporter = false
    @State private var showingMemoryArchiveImporter = false
    @State private var showingMemoryArchiveExporter = false
    @State private var showingPhotoImporter = false
    @State private var showingAISettings = false
    @State private var showingTagSearch = false
    @State private var memoryArchiveDocument = MemClipArchiveDocument()
    @State private var memoryArchiveFilename = "MemClip-Memories"
    @State private var memoryArchiveMessage: String?
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var didLoadStore = false

    var body: some View {
        Group {
            if horizontalSizeClass == .compact {
                compactRoot
            } else {
                splitRoot
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.image, .pdf, .plainText, .text, .url, .data],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                importFiles(urls)
            }
        }
        .fileImporter(
            isPresented: $showingMemoryArchiveImporter,
            allowedContentTypes: [.json, .data],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result {
                importMemoryArchive(from: urls)
            }
        }
        .fileExporter(
            isPresented: $showingMemoryArchiveExporter,
            document: memoryArchiveDocument,
            contentType: .json,
            defaultFilename: memoryArchiveFilename
        ) { result in
            switch result {
            case .success:
                memoryArchiveMessage = String(localized: "已导出当前全部记忆。")
            case .failure(let error):
                memoryArchiveMessage = String(format: String(localized: "导出失败：%@"), error.localizedDescription)
            }
        }
        .photosPicker(
            isPresented: $showingPhotoImporter,
            selection: $selectedPhotoItems,
            maxSelectionCount: 20,
            matching: .images
        )
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task {
                let payloads = await loadPhotoPayloads(from: newItems)
                let importedIDs = store.startImportPhotos(payloads)
                selectedPhotoItems = []
                if let firstID = importedIDs.first {
                    selectedItemID = firstID
                }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            refreshPendingShares()
        }
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        .onChange(of: intentRouter.pendingURLImport) { _, _ in
            consumePendingIntentURLImport()
        }
        .task {
            await store.load()
            didLoadStore = true
            consumePendingIntentURLImport()
        }
        .sheet(isPresented: $showingAISettings) {
            AISettingsView(settingsStore: settingsStore, memoryStore: store)
        }
        .alert(
            "记忆归档",
            isPresented: Binding(
                get: { memoryArchiveMessage != nil },
                set: { if !$0 { memoryArchiveMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(memoryArchiveMessage ?? "")
        }
        .preferredColorScheme(.dark)
    }

    private var splitRoot: some View {
        NavigationSplitView {
            sidebar
                .navigationTitle(Text("MemClip"))
        } content: {
            homeContent
        } detail: {
            if let selectedItemID {
                MemoryDetailContainerView(
                    store: store,
                    itemID: selectedItemID,
                    onConfirmPendingImport: { store.confirmPendingImport($0) },
                    onCancelPendingImport: cancelPendingImport
                )
            } else {
                MemoryDetailView(item: nil)
            }
        }
    }

    private var compactRoot: some View {
        NavigationStack {
            homeContent
                .navigationDestination(item: $selectedItemID) { itemID in
                    MemoryDetailContainerView(
                        store: store,
                        itemID: itemID,
                        onConfirmPendingImport: { store.confirmPendingImport($0) },
                        onCancelPendingImport: cancelPendingImport
                    )
                }
        }
    }

    private var homeContent: some View {
        ZStack {
            MemoryTheme.background.ignoresSafeArea()

            VStack(spacing: 12) {
                homeHeader

                if showingTagSearch {
                    tagSearchPanel
                        .padding(.horizontal)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                MemoryListView(
                    items: store.filteredItems,
                    selectedItemID: $selectedItemID,
                    onDelete: { store.delete($0) }
                )
            }
        }
        .safeAreaInset(edge: .bottom) {
            MemoryQuestionBar(store: store)
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .background(MemoryTheme.background.opacity(0.94))
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(MemoryTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingAISettings = true
                } label: {
                    Image(systemName: settingsStore.configuration.provider.systemImage)
                }
                .help("设置")

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                        showingTagSearch.toggle()
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("搜索标签或内容")

                Menu {
                    Button {
                        prepareMemoryArchiveExport()
                    } label: {
                        Label("导出全部记忆", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        showingMemoryArchiveImporter = true
                    } label: {
                        Label("导入记忆归档", systemImage: "square.and.arrow.down")
                    }

                    Divider()

                    Button {
                        showingPhotoImporter = true
                    } label: {
                        Label("从 Photos 导入", systemImage: "photo.on.rectangle")
                    }

                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("从 Files 导入", systemImage: "folder")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .help("导入截图或文件")
            }
        }
    }

    private var homeHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "MemClip"))
                .font(.system(size: 40, weight: .bold, design: .default))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            Text("随手存，AI 记")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.top, 24)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var tagSearchPanel: some View {
        if #available(iOS 26.0, *) {
            liquidGlassTagSearchPanel
        } else {
            legacyTagSearchPanel
        }
    }

    @available(iOS 26.0, *)
    private var liquidGlassTagSearchPanel: some View {
        GlassEffectContainer(spacing: 12) {
            tagSearchPanelContent(searchField: liquidGlassSearchField)
        }
    }

    private var legacyTagSearchPanel: some View {
        tagSearchPanelContent(searchField: legacySearchField)
    }

    private func tagSearchPanelContent(searchField: some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            searchField

            let query = store.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if query.isEmpty {
                searchSuggestions
            } else {
                Text("正在按标签或内容筛选")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var searchFieldContent: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("搜索标签或内容", text: $store.searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    store.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @available(iOS 26.0, *)
    private var liquidGlassSearchField: some View {
        searchFieldContent
            .glassEffect(
                .regular.tint(Color.accentColor.opacity(0.08)).interactive(true),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
    }

    private var legacySearchField: some View {
        searchFieldContent
            .background(MemoryTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var searchSuggestions: some View {
        if #available(iOS 26.0, *) {
            liquidGlassSearchSuggestions
        } else {
            legacySearchSuggestions
        }
    }

    @available(iOS 26.0, *)
    private var liquidGlassSearchSuggestions: some View {
        FlowLayout(spacing: 8) {
            ForEach(store.availableTags.prefix(8), id: \.self) { tag in
                let isSelected = isSelected(tag)
                Button {
                    store.searchText = isSelected ? "" : tag
                } label: {
                    searchSuggestionLabel(for: tag, isSelected: isSelected)
                        .glassEffect(
                            .regular.tint(searchSuggestionTint(isSelected: isSelected)).interactive(true),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(searchSuggestionStroke(isSelected: isSelected), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var legacySearchSuggestions: some View {
        FlowLayout(spacing: 8) {
            ForEach(store.availableTags.prefix(8), id: \.self) { tag in
                let isSelected = isSelected(tag)
                Button {
                    store.searchText = isSelected ? "" : tag
                } label: {
                    searchSuggestionLabel(for: tag, isSelected: isSelected)
                        .background(searchSuggestionFill(isSelected: isSelected), in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(searchSuggestionStroke(isSelected: isSelected), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func searchSuggestionLabel(for tag: String, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "tag")
            Text(tag)
        }
            .font(.caption.weight(.semibold))
            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.82))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
    }

    private func isSelected(_ tag: String) -> Bool {
        store.searchText.trimmingCharacters(in: .whitespacesAndNewlines) == tag
    }

    private func searchSuggestionTint(isSelected: Bool) -> Color {
        isSelected ? Color.accentColor.opacity(0.30) : Color.accentColor.opacity(0.08)
    }

    private func searchSuggestionFill(isSelected: Bool) -> Color {
        isSelected ? Color.accentColor.opacity(0.34) : Color.accentColor.opacity(0.14)
    }

    private func searchSuggestionStroke(isSelected: Bool) -> Color {
        isSelected ? Color.accentColor.opacity(0.92) : Color.accentColor.opacity(0.32)
    }

    private var sidebar: some View {
        List {
            Section("入口") {
                Button {
                    showAllMemories()
                } label: {
                    Label("全部记忆", systemImage: "tray.full")
                }

                Menu {
                    Button {
                        showingPhotoImporter = true
                    } label: {
                        Label("从 Photos 导入", systemImage: "photo.on.rectangle")
                    }

                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("从 Files 导入", systemImage: "folder")
                    }
                } label: {
                    Label("导入截图/文件", systemImage: "square.and.arrow.down")
                }
            }

        }
        .scrollContentBackground(.hidden)
        .background(MemoryTheme.background)
    }

    private func refreshPendingShares(selecting targetID: MemoryItem.ID? = nil) {
        Task {
            let importedIDs = await store.reloadAndIngestPendingShares()
            if let targetID, store.item(withID: targetID) != nil {
                selectedItemID = targetID
            } else if let firstID = importedIDs.first {
                selectedItemID = firstID
            }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard !url.isFileURL else {
            importFiles([url])
            return
        }

        if url.isWebURL {
            importURL(url)
            return
        }

        guard url.scheme == "memclip", url.host == "share" else { return }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let targetID = components?
            .queryItems?
            .first(where: { $0.name == "id" })?
            .value
            .flatMap(MemoryItem.ID.init(uuidString:))

        let sharedURL = components?
            .queryItems?
            .first(where: { $0.name == "url" })?
            .value
            .flatMap(URL.init(string:))

        if let sharedURL, sharedURL.isWebURL {
            if let targetID {
                store.discardPendingShare(id: targetID)
            }
            importSharedURL(sharedURL, id: targetID)
            return
        }

        refreshPendingShares(selecting: targetID)
    }

    private func importFiles(_ urls: [URL]) {
        let importedIDs = store.startImportFiles(urls)
        if let firstID = importedIDs.first {
            selectedItemID = firstID
        }
    }

    private func importURL(_ url: URL) {
        let importedID = store.startImportURL(url)
        selectedItemID = importedID
    }

    private func importSharedURL(_ url: URL, id: MemoryItem.ID?) {
        let importedID = store.startImportSharedURL(url, id: id, sourceAppName: String(localized: "分享导入"))
        selectedItemID = importedID
    }

    private func consumePendingIntentURLImport() {
        guard didLoadStore, let request = intentRouter.consumePendingURLImport() else { return }
        importURL(request.url)
    }

    private func cancelPendingImport(_ id: MemoryItem.ID) {
        store.cancelPendingImport(id)
        if selectedItemID == id {
            selectedItemID = nil
        }
    }

    private func prepareMemoryArchiveExport() {
        do {
            memoryArchiveDocument = try store.exportArchiveDocument()
            memoryArchiveFilename = "MemClip-Memories-\(Self.archiveDateFormatter.string(from: Date()))"
            showingMemoryArchiveExporter = true
        } catch {
            memoryArchiveMessage = String(format: String(localized: "导出失败：%@"), error.localizedDescription)
        }
    }

    private func importMemoryArchive(from urls: [URL]) {
        guard let url = urls.first else { return }
        Task {
            do {
                let data = try await Self.readSecurityScopedData(from: url)
                let result = try store.importArchiveData(data)
                if let firstID = result.importedIDs.first {
                    selectedItemID = firstID
                }
                memoryArchiveMessage = String(
                    format: String(localized: "归档中共有 %d 条记忆，已新增或更新 %d 条。"),
                    result.itemCount,
                    result.importedIDs.count
                )
            } catch {
                memoryArchiveMessage = String(format: String(localized: "导入失败：%@"), error.localizedDescription)
            }
        }
    }

    private static func readSecurityScopedData(from url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            return try Data(contentsOf: url)
        }.value
    }

    private func showAllMemories() {
        store.clearFilters()
        selectedItemID = nil
    }

    private func loadPhotoPayloads(from items: [PhotosPickerItem]) async -> [ImportedPhotoPayload] {
        var payloads: [ImportedPhotoPayload] = []

        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    continue
                }

                let contentType = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                let fileExtension = contentType.preferredFilenameExtension ?? "jpg"
                payloads.append(
                    ImportedPhotoPayload(
                        data: data,
                        filename: "photo-\(UUID().uuidString).\(fileExtension)",
                        uniformTypeIdentifier: contentType.identifier
                    )
                )
            } catch {
                continue
            }
        }

        return payloads
    }

    private static let archiveDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}

private struct MemoryDetailContainerView: View {
    @ObservedObject var store: MemoryStore
    let itemID: MemoryItem.ID
    let onConfirmPendingImport: (MemoryItem.ID) -> Void
    let onCancelPendingImport: (MemoryItem.ID) -> Void

    var body: some View {
        MemoryDetailView(
            item: store.item(withID: itemID),
            onConfirmPendingImport: onConfirmPendingImport,
            onCancelPendingImport: onCancelPendingImport,
            onSubmitFollowUp: { itemID, request in
                try await store.submitFollowUp(for: itemID, request: request)
            },
            onRemoveFollowUp: { itemID, followUpID in
                store.removeFollowUp(followUpID, from: itemID)
            }
        )
    }
}

private struct MemoryQuestionBar: View {
    @ObservedObject var store: MemoryStore
    @State private var question = ""
    @FocusState private var isFocused: Bool

    @ViewBuilder
    var body: some View {
        if #available(iOS 26.0, *) {
            liquidGlassBody
        } else {
            legacyBody
        }
    }

    @available(iOS 26.0, *)
    private var liquidGlassBody: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                if let response = store.lastQuestion {
                    qaResponseCard(response)
                }

                questionInput
                    .glassEffect(
                        .regular.tint(Color.accentColor.opacity(0.08)).interactive(true),
                        in: Capsule()
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 16, x: 0, y: 8)
            }
        }
    }

    private var legacyBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let response = store.lastQuestion {
                qaResponseCard(response)
            }

            questionInput
                .background(MemoryTheme.surface, in: Capsule())
                .shadow(color: Color.black.opacity(0.08), radius: 16, x: 0, y: 8)
        }
    }

    private var questionInput: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField(questionPlaceholder, text: $question)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit { submit() }

            Button {
                submit()
            } label: {
                Image(systemName: "paperplane.fill")
                    .font(.headline)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .foregroundStyle(canSubmit ? Color.accentColor : Color.secondary.opacity(0.45))
            .disabled(!canSubmit)
            .accessibilityLabel("发送问题")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
    }

    private var questionPlaceholder: String {
        return String(localized: "问问 MemClip")
    }

    private var canSubmit: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func qaResponseCard(_ response: QAResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.tint)
                Text(response.question)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Spacer()
            }

            Text(response.answer)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .textSelection(.enabled)

            if !response.citations.isEmpty {
                Text(response.citations.map(\.title).joined(separator: "、"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .background(MemoryTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.08), radius: 16, x: 0, y: 8)
    }

    private func submit() {
        let clean = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.ask(clean)
        question = ""
        isFocused = false
    }
}
