import SwiftUI

struct MemoryListView: View {
    @ObservedObject var store: MemoryStore
    @Binding var selectedItemID: MemoryItem.ID?

    var body: some View {
        List {
            if store.filteredItems.isEmpty {
                Color.clear
                    .frame(height: 1)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityHidden(true)
            }

            ForEach(store.filteredItems) { item in
                Button {
                    selectedItemID = item.id
                } label: {
                    MemoryRowView(item: item, isSelected: selectedItemID == item.id)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .accessibilityAddTraits(selectedItemID == item.id ? .isSelected : [])
                    .swipeActions {
                        Button(role: .destructive) {
                            store.delete(item)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollBounceBehavior(.always, axes: .vertical)
        .scrollContentBackground(.hidden)
        .background(MemoryTheme.background)
        .overlay {
            if store.filteredItems.isEmpty {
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
