import SwiftUI

struct MemoryDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isImageExpanded = false
    @State private var isImageViewerPresented = false
    @State private var imageViewerDragOffset: CGSize = .zero

    let item: MemoryItem?
    var onConfirmPendingImport: ((MemoryItem.ID) -> Void)?
    var onCancelPendingImport: ((MemoryItem.ID) -> Void)?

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
                        description: Text("摘要、标签和合集会显示在这里。")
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
                    Label("开始识别", systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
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

                    Text("模型解析中")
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

    private func processingPreview(for item: MemoryItem) -> some View {
        originalImage(for: item)
            .frame(width: 230, height: 330)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Color.black.opacity(0.45), radius: 26, x: 0, y: 18)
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
                    .font(.title2.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .contentShape(Circle())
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

            ZStack(alignment: .top) {
                heroBackgroundColor

                originalImage(for: item)
                    .frame(width: imageWidth, height: imageHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Color.black.opacity(0.45), radius: 28, x: 0, y: 18)
                    .padding(.top, imageTopPadding)
                    .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .onTapGesture {
                        guard item.primaryImageURL != nil else { return }
                        presentImageViewer()
                    }
                    .accessibilityAddTraits(item.primaryImageURL == nil ? [] : .isButton)
                    .accessibilityLabel("查看原图")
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
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.title2.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            ShareLink(item: shareText(for: item)) {
                Image(systemName: "square.and.arrow.up")
                    .font(.title2.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)

            Menu {
                ShareLink(item: shareText(for: item)) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title2.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 48)
        .background(statusBarScrim, alignment: .top)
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

            originalImage(for: item, maxPixelSize: 2_400)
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
                    .font(.headline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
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

            if !item.insight.keyPoints.isEmpty {
                keyPointsSection(item.insight.keyPoints)
            }

            tokenWrap(title: String(localized: "标签"), values: item.insight.tags)
            tokenWrap(title: String(localized: "合集"), values: item.insight.suggestedCollections)
            tokenWrap(title: String(localized: "实体"), values: item.insight.entities)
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

            Text(insightText(for: item))
                .font(.body)
                .lineSpacing(5)
                .foregroundStyle(Color.white.opacity(0.86))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func keyPointsSection(_ points: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("重点")
                .font(.headline.bold())

            ForEach(points, id: \.self) { point in
                Label(point, systemImage: "checkmark.circle")
                    .font(.body)
                    .foregroundStyle(Color.white.opacity(0.86))
                    .labelStyle(.titleAndIcon)
            }
        }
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
        MemoryAsyncImage(
            url: item.primaryImageURL,
            maxPixelSize: maxPixelSize,
            placeholderFont: .largeTitle
        )
    }

    private func isActivelyProcessing(_ item: MemoryItem) -> Bool {
        item.status == .pending || item.status == .extracting
    }

    private func processingMessage(for item: MemoryItem) -> String {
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
        if item.sourceURL != nil {
            return String(localized: "已从分享菜单接收到链接。确认后会抓取原文和附图，并交给 AI 整理。")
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
        if item.attachments.contains(where: { $0.kind == .image || $0.kind == .screenshot }) {
            return String(localized: "识别此图片？")
        }

        return String(localized: "识别此导入？")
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
