import Foundation

struct MemoryQuestionAnswering {
    func answer(question: String, in collection: String?, items: [MemoryItem]) -> QAResponse {
        let scopedItems = collection.map { name in
            items.filter { $0.insight.suggestedCollections.contains(name) }
        } ?? items

        let ranked = rank(items: scopedItems, question: question)
        let citations = Array(ranked.prefix(4))

        let answer: String
        if citations.isEmpty {
            answer = String(localized: "我还没有在这个范围里找到足够相关的记忆。")
        } else {
            let points = citations.flatMap { item in
                item.insight.keyPoints.isEmpty ? [item.insight.summary] : Array(item.insight.keyPoints.prefix(2))
            }
            .filter { !$0.isEmpty }

            answer = points.isEmpty
                ? String(localized: "找到了相关记忆，但目前只有原始附件，还需要补充 OCR 或正文提取。")
                : points.prefix(5).joined(separator: "\n")
        }

        return QAResponse(question: question, answer: answer, citations: citations)
    }

    private func rank(items: [MemoryItem], question: String) -> [MemoryItem] {
        let tokens = Set(tokenize(question))
        guard !tokens.isEmpty else {
            return items.sorted { $0.updatedAt > $1.updatedAt }
        }

        let scoredItems: [(item: MemoryItem, score: Int)] = items
            .map { item -> (item: MemoryItem, score: Int) in
                let haystack = Set(tokenize(item.searchableText))
                let score = tokens.intersection(haystack).count
                return (item, score)
            }

        return scoredItems
            .filter { entry in entry.score > 0 }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.item.updatedAt > rhs.item.updatedAt
                }
                return lhs.score > rhs.score
            }
            .map(\.item)
    }

    private func tokenize(_ text: String) -> [String] {
        let latinTokens = text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }

        let cjkTokens = text.map(String.init).filter { character in
            character.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        }

        return latinTokens + cjkTokens
    }
}
