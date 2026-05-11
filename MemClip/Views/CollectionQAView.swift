import SwiftUI

struct CollectionQAView: View {
    @ObservedObject var store: MemoryStore
    @State private var question = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(store.selectedCollectionName ?? String(localized: "MemClip 问答"), systemImage: "bubble.left.and.bubble.right")
                    .font(.headline)
                Spacer()
            }

            HStack(spacing: 8) {
                TextField("问问 MemClip 里的内容", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }

                Button {
                    submit()
                } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("提问")
            }

            if let response = store.lastQuestion {
                VStack(alignment: .leading, spacing: 10) {
                    Text(response.question)
                        .font(.subheadline.bold())
                    Text(response.answer)
                        .textSelection(.enabled)

                    if !response.citations.isEmpty {
                        Text("引用记忆")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        ForEach(response.citations) { item in
                            Label(item.title, systemImage: item.sourceKind.systemImage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(.quaternary)
        }
    }

    private func submit() {
        store.ask(question)
        question = ""
    }
}
