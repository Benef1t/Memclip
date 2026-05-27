import SwiftUI

struct MemoryListView: View {
    let items: [MemoryItem]
    @Binding var selectedItemID: MemoryItem.ID?
    let onDelete: (MemoryItem) -> Void
    @State private var openSwipeItemID: MemoryItem.ID?

    var body: some View {
        ScrollView {
            if items.isEmpty {
                Color.clear
                    .frame(height: 1)
                    .accessibilityHidden(true)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(items) { item in
                        SwipeableMemoryRowView(
                            item: item,
                            isSelected: selectedItemID == item.id,
                            isOpen: openSwipeItemID == item.id,
                            onSelect: {
                                openSwipeItemID = nil
                                selectedItemID = item.id
                            },
                            onOpen: {
                                openSwipeItemID = item.id
                            },
                            onClose: {
                                if openSwipeItemID == item.id {
                                    openSwipeItemID = nil
                                }
                            },
                            onDelete: {
                                openSwipeItemID = nil
                                onDelete(item)
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(MemoryTheme.background)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    "还没有内容",
                    systemImage: "tray",
                    description: Text("随手把截图、网页或想法存进 MemClip，AI 会帮你整理好。")
                )
                .allowsHitTesting(false)
            }
        }
    }
}

private struct SwipeableMemoryRowView: View {
    let item: MemoryItem
    let isSelected: Bool
    let isOpen: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onClose: () -> Void
    let onDelete: () -> Void

    @GestureState private var dragTranslation: CGFloat = 0

    private let actionWidth: CGFloat = 88

    private var restingOffset: CGFloat {
        isOpen ? -actionWidth : 0
    }

    private var displayedOffset: CGFloat {
        min(0, max(-actionWidth, restingOffset + dragTranslation))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            deleteButton

            MemoryRowView(item: item, isSelected: isSelected)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityAction {
                    onSelect()
                }
                .accessibilityAction(named: Text("删除")) {
                    onDelete()
                }
                .offset(x: displayedOffset)
                .onTapGesture {
                    if isOpen {
                        onClose()
                    } else {
                        onSelect()
                    }
                }
                .simultaneousGesture(dragGesture)
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: isOpen)
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            onDelete()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: "trash")
                    .font(.headline)
                Text("删除")
                    .font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: actionWidth)
        .frame(maxHeight: .infinity)
        .background(Color.red.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .allowsHitTesting(isOpen)
        .accessibilityHidden(!isOpen)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragTranslation) { value, state, _ in
                guard isHorizontalDrag(value) else { return }
                state = value.translation.width
            }
            .onEnded { value in
                guard isHorizontalDrag(value) else { return }

                let predictedOffset = min(
                    0,
                    max(-actionWidth, restingOffset + value.predictedEndTranslation.width)
                )

                if predictedOffset < -actionWidth * 0.45 {
                    onOpen()
                } else {
                    onClose()
                }
            }
    }

    private func isHorizontalDrag(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) > abs(value.translation.height)
    }
}

struct MemoryRowView: View {
    let item: MemoryItem
    let isSelected: Bool

    private let contentHeight: CGFloat = 124
    private let thumbnailWidth: CGFloat = 92

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.94))

                    if !item.insight.summary.isEmpty {
                        Text(item.insight.summary)
                            .font(.subheadline)
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                if !item.insight.tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(item.insight.tags.prefix(4), id: \.self) { tag in
                            Text(tag)
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.84))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.24), in: Capsule())
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: contentHeight, alignment: .topLeading)

            if let thumbnailURL = item.primaryImageURL {
                thumbnailSurface(url: thumbnailURL)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isSelected ? MemoryTheme.elevatedSurface : MemoryTheme.surface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1)
        }
    }

    private func thumbnailSurface(url: URL) -> some View {
        MemoryAsyncImage(
            url: url,
            maxPixelSize: 360,
            placeholderFont: .headline
        )
            .padding(6)
            .frame(width: thumbnailWidth, height: contentHeight)
    }
}
