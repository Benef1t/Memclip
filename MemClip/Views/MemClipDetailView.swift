import SwiftUI

struct MemoryDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isImageExpanded = false
    @State private var isImageViewerPresented = false
    @State private var imageViewerDragOffset: CGSize = .zero
    @State private var selectedImageID: CaptureAttachment.ID?
    @State private var followUpSheetContext: FollowUpSheetContext?

    let item: MemoryItem?
    var onConfirmPendingImport: ((MemoryItem.ID) -> Void)?
    var onCancelPendingImport: ((MemoryItem.ID) -> Void)?
    var onSubmitFollowUp: ((MemoryItem.ID, MemoryFollowUpRequest) async throws -> MemoryFollowUp)?
    var onRemoveFollowUp: ((MemoryItem.ID, MemoryFollowUp.ID) -> Void)?
    var onUpdateVoiceTranscript: ((MemoryItem.ID, String) -> Void)?
    var onReEnrichVoice: ((MemoryItem.ID) -> Void)?
    var onRetryVoice: ((MemoryItem.ID) -> Void)?

    private let backgroundColor = MemoryTheme.background
    private let heroBackgroundColor = Color.black
    private let panelColor = MemoryTheme.panel
    private let mutedTextColor = Color.white.opacity(0.42)
    private let collapsedHeroHeight: CGFloat = 382
    private let expandedHeroHeight: CGFloat = 600

    var body: some View {
        Group {
            if let item {
                if item.status == .awaitingConfirmation {
                    confirmationContent(for: item)
                } else if isActivelyProcessing(item) {
                    processingContent(for: item)
                } else {
                    detailContent(for: item)
                }
            } else {
                ZStack {
                    backgroundColor.ignoresSafeArea()
                    ContentUnavailableView(
                        "选择一条记忆",
                        systemImage: "sidebar.right",
                        description: Text("摘要和标签会显示在这里。")
                    )
                    .foregroundStyle(.white.opacity(0.84))
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(isImageViewerPresented)
        .overlay {
            if let item, isImageViewerPresented {
                fullScreenImageViewer(for: item)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .onChange(of: item?.id) { _, _ in
            selectedImageID = nil
            isImageViewerPresented = false
            imageViewerDragOffset = .zero
            followUpSheetContext = nil
        }
        .sheet(item: $followUpSheetContext) { context in
            if let item, item.id == context.id {
                MemoryFollowUpSheet(
                    item: item,
                    onSubmit: { request in
                        guard let onSubmitFollowUp else {
                            throw MemoryFollowUpError.itemUnavailable
                        }
                        return try await onSubmitFollowUp(item.id, request)
                    },
                    onRemove: { followUpID in
                        onRemoveFollowUp?(item.id, followUpID)
                    }
                )
            }
        }
    }

    private func confirmationContent(for item: MemoryItem) -> some View {
        ZStack(alignment: .top) {
            backgroundColor.ignoresSafeArea()

            VStack(spacing: 26) {
                Spacer(minLength: 92)

                processingPreview(for: item)

                VStack(spacing: 12) {
                    Text(confirmationTitle(for: item))
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)

                    Text(confirmationMessage(for: item))
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .lineSpacing(6)
                        .foregroundStyle(Color.white.opacity(0.58))
                        .padding(.horizontal, 34)
                }

                Button {
                    onConfirmPendingImport?(item.id)
                } label: {
                    Label(
                        isPreparingAttachmentImport(item) ? String(localized: "正在导入") : String(localized: "开始识别"),
                        systemImage: isPreparingAttachmentImport(item) ? "photo.on.rectangle.angled" : "sparkles"
                    )
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .disabled(isPreparingAttachmentImport(item))
                .opacity(isPreparingAttachmentImport(item) ? 0.68 : 1)
                .padding(.horizontal, 34)

                Button {
                    cancelImportAndDismiss(item)
                } label: {
                    Text("取消导入")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.white.opacity(0.72))
                .padding(.horizontal, 34)

                Spacer()
            }

            processingTopBar {
                cancelImportAndDismiss(item)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }

    private func processingContent(for item: MemoryItem) -> some View {
        ZStack(alignment: .top) {
            backgroundColor.ignoresSafeArea()

            VStack(spacing: 28) {
                Spacer(minLength: 96)

                processingPreview(for: item)

                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)

                    Text("思考中")
                        .font(.system(size: 36, weight: .bold))
                        .foregroundStyle(.white)

                    Text(processingMessage(for: item))
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .lineSpacing(6)
                        .foregroundStyle(Color.white.opacity(0.58))
                        .padding(.horizontal, 34)
                }

                Spacer()
            }

            processingTopBar()
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func processingPreview(for item: MemoryItem) -> some View {
        let imageAttachments = item.displayableImageAttachments

        if imageAttachments.count > 1 {
            ImageStackCarousel(
                attachments: imageAttachments,
                selectedImageID: $selectedImageID,
                imageWidth: 230,
                imageHeight: 330,
                maxPixelSize: 900,
                cornerRadius: 22
            )
        } else {
            originalImage(for: item)
                .frame(width: 230, height: 330)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Color.black.opacity(0.45), radius: 26, x: 0, y: 18)
        }
    }

    private func processingTopBar(onBack: (() -> Void)? = nil) -> some View {
        HStack {
            Button {
                if let onBack {
                    onBack()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .memClipGlassCircle()
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 48)
        .background(statusBarScrim, alignment: .top)
    }

    private func cancelImportAndDismiss(_ item: MemoryItem) {
        onCancelPendingImport?(item.id)
        dismiss()
    }

    private func detailContent(for item: MemoryItem) -> some View {
        ZStack(alignment: .top) {
            panelColor.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    heroSection(for: item)
                    summaryPanel(for: item)
                        .offset(y: -46)
                        .padding(.bottom, -46)
                }
            }
            .scrollIndicators(.hidden)
            .background(panelColor)
            .ignoresSafeArea(edges: .top)

            topBar(for: item)
        }
        .overlay(alignment: .bottom) {
            floatingFollowUpButton(for: item)
                .padding(.bottom, 18)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(.dark)
    }

    private func heroSection(for item: MemoryItem) -> some View {
        GeometryReader { proxy in
            let minY = proxy.frame(in: .global).minY
            let pinnedOffset = max(minY, 0)
            let heroHeight = isImageExpanded ? expandedHeroHeight : collapsedHeroHeight
            let imageWidth = min(proxy.size.width * (isImageExpanded ? 0.76 : 0.58), isImageExpanded ? 340 : 260)
            let imageHeight = heroHeight - (isImageExpanded ? 96 : 72)
            let imageTopPadding: CGFloat = isImageExpanded ? 64 : 76
            let imageAttachments = item.displayableImageAttachments

            ZStack(alignment: .top) {
                heroBackgroundColor

                heroImage(
                    for: item,
                    imageAttachments: imageAttachments,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight
                )
                    .padding(.top, imageTopPadding)
                    .animation(.spring(response: 0.42, dampingFraction: 0.86), value: isImageExpanded)
            }
            .frame(height: heroHeight)
            .offset(y: -pinnedOffset)
            .onChange(of: minY) { _, newValue in
                updateImageExpansion(for: newValue)
            }
        }
        .frame(height: isImageExpanded ? expandedHeroHeight : collapsedHeroHeight)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: isImageExpanded)
    }

    private func topBar(for item: MemoryItem) -> some View {
        GlassEffectContainer(spacing: 12) {
            topBarContent(for: item)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 48)
        .background(statusBarScrim, alignment: .top)
    }

    private func topBarContent(for item: MemoryItem) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .memClipGlassCircle()
            }
            .buttonStyle(.plain)

            Spacer()

            ShareLink(item: shareText(for: item)) {
                Image(systemName: "square.and.arrow.up")
                    .memClipGlassCircle()
            }
            .buttonStyle(.plain)

            Menu {
                ShareLink(item: shareText(for: item)) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .memClipGlassCircle()
            }
            .buttonStyle(.plain)
        }
    }

    private var statusBarScrim: some View {
        VStack(spacing: 0) {
            heroBackgroundColor
                .frame(height: 70)

            LinearGradient(
                colors: [heroBackgroundColor, heroBackgroundColor.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 28)
        }
        .ignoresSafeArea(edges: .top)
    }

    private func fullScreenImageViewer(for item: MemoryItem) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.black
                .opacity(imageViewerBackdropOpacity)
                .ignoresSafeArea()

            originalImage(url: selectedImageURL(for: item), maxPixelSize: 2_400)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 14)
                .offset(imageViewerDragOffset)
                .scaleEffect(imageViewerScale)
                .gesture(imageViewerDragGesture)
                .accessibilityLabel("全屏图片")
                .accessibilityHint("向上或向下滑动返回记忆详情")

            Button {
                dismissImageViewer()
            } label: {
                Image(systemName: "xmark")
                    .memClipGlassCircle(font: .headline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.top, 52)
            .padding(.trailing, 22)
        }
        .ignoresSafeArea()
    }

    private var imageViewerDragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                imageViewerDragOffset = value.translation
            }
            .onEnded { value in
                let predictedHeight = abs(value.predictedEndTranslation.height)
                let verticalDistance = abs(value.translation.height)
                let totalDistance = hypot(value.translation.width, value.translation.height)

                if predictedHeight > 260 || verticalDistance > 130 || totalDistance > 190 {
                    dismissImageViewer()
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        imageViewerDragOffset = .zero
                    }
                }
            }
    }

    private var imageViewerBackdropOpacity: Double {
        let distance = min(hypot(imageViewerDragOffset.width, imageViewerDragOffset.height), 260)
        return 1 - (distance / 520)
    }

    private var imageViewerScale: CGFloat {
        let distance = min(hypot(imageViewerDragOffset.width, imageViewerDragOffset.height), 260)
        return 1 - (distance / 1_800)
    }

    private func presentImageViewer() {
        imageViewerDragOffset = .zero
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            isImageViewerPresented = true
        }
    }

    private func dismissImageViewer() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.92)) {
            isImageViewerPresented = false
            imageViewerDragOffset = .zero
        }
    }

    private func summaryPanel(for item: MemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            header(for: item)
            insightSection(for: item)

            tokenWrap(title: String(localized: "标签"), values: item.insight.tags)
            tokenWrap(title: String(localized: "实体"), values: item.insight.entities)

            if item.isVoiceMemo {
                VoiceMemoSection(
                    item: item,
                    onUpdateTranscript: onUpdateVoiceTranscript,
                    onReEnrich: onReEnrichVoice,
                    onRetry: onRetryVoice
                )
                .id(item.id)
            }

            followUpHistorySection(for: item)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 44)
        .frame(maxWidth: 760, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 34,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 34,
                style: .continuous
            )
            .fill(panelColor)
        )
    }

    private func header(for item: MemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title)
                .font(.system(size: 32, weight: .bold, design: .default))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                Image(systemName: item.sourceKind.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.34))

                Text(sourceLabel(for: item))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mutedTextColor)

                Text(Self.metadataDateFormatter.string(from: item.createdAt))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mutedTextColor)
            }

            if let url = item.sourceURL {
                Link(url.absoluteString, destination: url)
                    .font(.caption)
                    .foregroundStyle(Color.blue.opacity(0.88))
                    .lineLimit(2)
            }
        }
    }

    private func insightSection(for item: MemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("AI 提炼", systemImage: "sparkles")
                .font(.title3.bold())

            MarkdownInsightView(markdown: insightText(for: item))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func followUpHistorySection(for item: MemoryItem) -> some View {
        if !item.followUps.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("问一问记录")
                    .font(.headline.bold())

                ForEach(item.followUps.suffix(3)) { followUp in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(followUp.question)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .lineLimit(2)

                        Text(followUp.answer)
                            .font(.callout)
                            .foregroundStyle(Color.white.opacity(0.66))
                            .lineLimit(4)
                            .lineSpacing(3)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func floatingFollowUpButton(for item: MemoryItem) -> some View {
        Button {
            followUpSheetContext = FollowUpSheetContext(id: item.id)
        } label: {
            Label("问一问", systemImage: "bubble.left.and.text.bubble.right.fill")
                .font(.subheadline.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .frame(width: 124, height: 38)
                .foregroundStyle(.white)
                .memClipGlassCapsule(
                    tint: Color.accentColor.opacity(0.22),
                    strokeColor: Color.white.opacity(0.16)
                )
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(onSubmitFollowUp == nil)
        .opacity(onSubmitFollowUp == nil ? 0.5 : 1)
        .accessibilityLabel(Text("问一问这条记忆"))
    }

    private func tokenWrap(title: String, values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline.bold())

            if values.isEmpty {
                Text("暂无")
                    .font(.caption)
                    .foregroundStyle(mutedTextColor)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(values, id: \.self) { value in
                        Text(value)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.09), in: Capsule())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func originalImage(for item: MemoryItem, maxPixelSize: CGFloat = 1_600) -> some View {
        originalImage(url: item.primaryImageURL, maxPixelSize: maxPixelSize)
    }

    @ViewBuilder
    private func originalImage(url: URL?, maxPixelSize: CGFloat = 1_600) -> some View {
        MemoryAsyncImage(
            url: url,
            maxPixelSize: maxPixelSize,
            placeholderFont: .largeTitle
        )
    }

    @ViewBuilder
    private func heroImage(
        for item: MemoryItem,
        imageAttachments: [CaptureAttachment],
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> some View {
        if imageAttachments.count > 1 {
            ImageStackCarousel(
                attachments: imageAttachments,
                selectedImageID: $selectedImageID,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                maxPixelSize: 1_600,
                cornerRadius: 22
            ) {
                guard selectedImageURL(for: item) != nil else { return }
                presentImageViewer()
            }
        } else {
            originalImage(for: item)
                .frame(width: imageWidth, height: imageHeight)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Color.black.opacity(0.45), radius: 28, x: 0, y: 18)
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .onTapGesture {
                    guard item.primaryImageURL != nil else { return }
                    presentImageViewer()
                }
                .accessibilityAddTraits(item.primaryImageURL == nil ? [] : .isButton)
                .accessibilityLabel("查看原图")
        }
    }

    private func selectedImageURL(for item: MemoryItem) -> URL? {
        let imageAttachments = item.displayableImageAttachments
        if let selectedImageID,
           let selectedAttachment = imageAttachments.first(where: { $0.id == selectedImageID }) {
            return selectedAttachment.displayImageURL
        }
        return item.primaryImageURL
    }

    private func isActivelyProcessing(_ item: MemoryItem) -> Bool {
        item.status == .pending || item.status == .extracting
    }

    private func processingMessage(for item: MemoryItem) -> String {
        if item.videoSummaryMode != nil {
            return String(localized: "正在读取视频字幕，按时间轴切块并生成总结。")
        }

        let imageCount = item.displayableImageAttachments.count
        if imageCount > 1 {
            return String(format: String(localized: "正在读取 %d 张关联图片并等待 AI 返回整体总结。"), imageCount)
        }

        switch item.sourceKind {
        case .image, .screenshot:
            return String(localized: "正在读取图片内容并等待 AI 返回结果。")
        case .file:
            return String(localized: "正在读取文件内容并等待 AI 返回结果。")
        default:
            return String(localized: "正在整理内容并等待 AI 返回结果。")
        }
    }

    private func confirmationMessage(for item: MemoryItem) -> String {
        if isPreparingAttachmentImport(item) {
            return String(localized: "正在把原图保存到本地，完成后即可开始识别。")
        }

        if item.videoSummaryMode != nil {
            return String(localized: "已接收到视频链接。当前只支持有字幕视频；确认后会按字幕时间轴切块并生成总结。")
        }

        if item.sourceURL != nil {
            return String(localized: "已从分享菜单接收到链接。确认后会抓取原文和附图，并交给 AI 整理。")
        }

        let imageCount = item.displayableImageAttachments.count
        if imageCount > 1 {
            return String(format: String(localized: "已接收到 %d 张关联图片。确认后会一起上传给 AI 识别并整理成一条记忆；取消会删除本次选择的数据。"), imageCount)
        }

        if item.attachments.contains(where: { $0.kind == .image || $0.kind == .screenshot }) {
            return String(localized: "已接收到图片。确认后会上传给 AI 识别并整理成记忆；取消会删除本次选择的数据。")
        }

        if item.sourceKind == .file {
            return String(localized: "已接收到文件。确认后会开始识别并整理成记忆；取消会删除本次导入的数据。")
        }

        return String(localized: "已接收到内容。确认后会开始识别并整理成记忆；取消会删除本次导入的数据。")
    }

    private func confirmationTitle(for item: MemoryItem) -> String {
        if isPreparingAttachmentImport(item) {
            return String(localized: "正在导入图片")
        }

        if item.displayableImageAttachments.count > 1 {
            return String(localized: "识别这组图片？")
        }

        if item.attachments.contains(where: { $0.kind == .image || $0.kind == .screenshot }) {
            return String(localized: "识别此图片？")
        }

        if item.videoSummaryMode != nil {
            return String(localized: "总结此视频？")
        }

        return String(localized: "识别此导入？")
    }

    private func isPreparingAttachmentImport(_ item: MemoryItem) -> Bool {
        item.status == .awaitingConfirmation &&
            (item.sourceKind == .image || item.sourceKind == .screenshot) &&
            item.attachments.isEmpty &&
            item.insight.limitations.isEmpty
    }

    private func sourceLabel(for item: MemoryItem) -> String {
        if let sourceAppName = nonEmpty(item.sourceAppName) {
            return sourceAppName
        }
        return item.sourceKind.label
    }

    private func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func updateImageExpansion(for minY: CGFloat) {
        if minY > 72, !isImageExpanded {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                isImageExpanded = true
            }
        } else if minY < -110, isImageExpanded {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                isImageExpanded = false
            }
        }
    }

    private func insightText(for item: MemoryItem) -> String {
        if let structuredMarkdown = nonEmpty(item.insight.structuredMarkdown) {
            return cleanedStructuredMarkdown(structuredMarkdown)
        }

        return item.insight.summary.isEmpty ? String(localized: "还没有足够文本生成摘要。") : item.insight.summary
    }

    private func cleanedStructuredMarkdown(_ text: String) -> String {
        var lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        while let first = lines.first, first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.removeFirst()
        }

        if let first = lines.first,
           first.trimmingCharacters(in: .whitespacesAndNewlines) == "帮你总结" {
            lines.removeFirst()
        }

        while let first = lines.first, first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.removeFirst()
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func shareText(for item: MemoryItem) -> String {
        [
            item.title,
            item.insight.summary,
            item.insight.structuredMarkdown ?? ""
        ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .joined(separator: "\n\n")
    }

    private static let metadataDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/M/d HH:mm"
        return formatter
    }()
}

private struct FollowUpSheetContext: Identifiable, Equatable {
    let id: MemoryItem.ID
}

private struct MarkdownInsightView: View {
    let markdown: String

    private var blocks: [MarkdownInsightBlock] {
        MarkdownInsightBlock.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, isFirst: index == 0)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownInsightBlock, isFirst: Bool) -> some View {
        switch block {
        case let .heading(level, text):
            Text(text)
                .font(headingFont(level: level))
                .foregroundStyle(Color.white.opacity(0.94))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, isFirst ? 0 : 10)
        case let .bullet(text):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("•")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.66))
                    .accessibilityHidden(true)

                Text(text)
                    .font(.body)
                    .lineSpacing(5)
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case let .paragraph(text):
            Text(text)
                .font(.body)
                .lineSpacing(5)
                .foregroundStyle(Color.white.opacity(0.86))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headingFont(level: Int) -> Font {
        level <= 2 ? .headline.weight(.semibold) : .subheadline.weight(.semibold)
    }
}

private enum MarkdownInsightBlock {
    case heading(level: Int, text: String)
    case bullet(String)
    case paragraph(String)

    static func parse(_ markdown: String) -> [MarkdownInsightBlock] {
        var blocks: [MarkdownInsightBlock] = []
        var paragraphLines: [String] = []

        func flushParagraph() {
            let paragraph = paragraphLines
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph))
            }
            paragraphLines.removeAll()
        }

        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else {
                flushParagraph()
                continue
            }

            if let heading = parsedHeading(from: line) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                continue
            }

            if let bullet = parsedBullet(from: line) {
                flushParagraph()
                blocks.append(.bullet(bullet))
                continue
            }

            paragraphLines.append(line)
        }

        flushParagraph()
        return blocks
    }

    private static func parsedHeading(from line: String) -> (level: Int, text: String)? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }

        let text = String(line.dropFirst(level))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : (level, text)
    }

    private static func parsedBullet(from line: String) -> String? {
        guard let first = line.first, ["-", "•", "*", "·"].contains(first) else {
            return nil
        }

        let text = String(line.dropFirst())
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

private struct ImageStackCarousel: View {
    let attachments: [CaptureAttachment]
    @Binding var selectedImageID: CaptureAttachment.ID?
    let imageWidth: CGFloat
    let imageHeight: CGFloat
    let maxPixelSize: CGFloat
    let cornerRadius: CGFloat
    var onTap: (() -> Void)?

    @State private var dragOffset: CGFloat = 0

    private var selectedIndex: Int {
        guard
            let selectedImageID,
            let index = attachments.firstIndex(where: { $0.id == selectedImageID })
        else {
            return 0
        }
        return index
    }

    private var indexedAttachments: [IndexedImageAttachment] {
        attachments.enumerated().map {
            IndexedImageAttachment(index: $0.offset, attachment: $0.element)
        }
    }

    private var visibleAttachments: [IndexedImageAttachment] {
        indexedAttachments.filter { abs($0.index - selectedIndex) <= 3 }
    }

    var body: some View {
        ZStack {
            ForEach(visibleAttachments) { indexedAttachment in
                let relativeIndex = indexedAttachment.index - selectedIndex
                imageCard(for: indexedAttachment.attachment, relativeIndex: relativeIndex)
            }
        }
        .frame(width: imageWidth + 96, height: imageHeight + 34)
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .onTapGesture {
            onTap?()
        }
        .onAppear(perform: normalizeSelection)
        .onChange(of: attachments.map(\.id)) { _, _ in
            normalizeSelection()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(format: String(localized: "图片 %d/%d"), selectedIndex + 1, attachments.count)))
        .accessibilityHint(Text(String(localized: "横向滑动切换图片，点击查看原图")))
    }

    private func imageCard(for attachment: CaptureAttachment, relativeIndex: Int) -> some View {
        let depth = min(abs(relativeIndex), 3)
        return MemoryAsyncImage(
            url: attachment.displayImageURL,
            maxPixelSize: maxPixelSize,
            placeholderFont: .largeTitle
        )
        .frame(width: imageWidth, height: imageHeight)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: Color.black.opacity(relativeIndex == 0 ? 0.46 : 0.28), radius: relativeIndex == 0 ? 28 : 16, x: 0, y: relativeIndex == 0 ? 18 : 10)
        .scaleEffect(1 - CGFloat(depth) * 0.055)
        .rotationEffect(.degrees(Double(relativeIndex) * 2.2))
        .offset(x: horizontalOffset(for: relativeIndex), y: CGFloat(depth) * 9)
        .opacity(depth == 3 ? 0.48 : 1)
        .zIndex(Double(10 - depth))
        .allowsHitTesting(relativeIndex == 0)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: selectedImageID)
        .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.88), value: dragOffset)
    }

    private func horizontalOffset(for relativeIndex: Int) -> CGFloat {
        let depthOffset = CGFloat(relativeIndex) * 34
        let dragInfluence = relativeIndex == 0 ? dragOffset * 0.45 : dragOffset * 0.12
        return depthOffset + dragInfluence
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                dragOffset = value.translation.width
            }
            .onEnded { value in
                let horizontalDistance = value.translation.width
                let verticalDistance = value.translation.height
                let threshold = max(48, imageWidth * 0.18)
                let currentIndex = selectedIndex
                var nextIndex = currentIndex

                if abs(horizontalDistance) > abs(verticalDistance) {
                    if horizontalDistance < -threshold {
                        nextIndex = min(currentIndex + 1, attachments.count - 1)
                    } else if horizontalDistance > threshold {
                        nextIndex = max(currentIndex - 1, 0)
                    }
                }

                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    if attachments.indices.contains(nextIndex) {
                        selectedImageID = attachments[nextIndex].id
                    }
                    dragOffset = 0
                }
            }
    }

    private func normalizeSelection() {
        guard !attachments.isEmpty else {
            selectedImageID = nil
            return
        }

        if let selectedImageID,
           attachments.contains(where: { $0.id == selectedImageID }) {
            return
        }

        selectedImageID = attachments[0].id
    }

    private struct IndexedImageAttachment: Identifiable {
        var id: CaptureAttachment.ID { attachment.id }
        let index: Int
        let attachment: CaptureAttachment
    }
}
