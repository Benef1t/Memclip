import Foundation

enum MemoryFollowUpError: LocalizedError {
    case emptyQuestion
    case itemUnavailable

    var errorDescription: String? {
        switch self {
        case .emptyQuestion:
            "请输入要问的问题。"
        case .itemUnavailable:
            "这条记忆已不可用。"
        }
    }
}

struct MemoryFollowUpService {
    private let textGeneration = AITextGenerationService()
    private let promptBuilder = MemoryFollowUpPromptBuilder()

    func answer(item: MemoryItem, request: MemoryFollowUpRequest) async throws -> MemoryFollowUp {
        let question = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            throw MemoryFollowUpError.emptyQuestion
        }

        let answer = try await textGeneration.generateText(
            systemPrompt: promptBuilder.systemPrompt,
            userPrompt: promptBuilder.userPrompt(for: item, question: question),
            maxOutputTokens: 760
        )

        return MemoryFollowUp(
            question: question,
            answer: answer,
            inputMode: request.inputMode,
            transcriptSource: request.transcriptSource,
            transcriptConfidence: request.transcriptConfidence
        )
    }
}

private struct MemoryFollowUpPromptBuilder {
    let systemPrompt = """
    你是 MemClip 的当前记忆追问助手。只依据用户给出的这一条记忆回答，不要编造外部事实。信息不足时直接说明无法从这条记忆确定。用中文回答，先给结论，再给必要依据；保持简洁，避免重复整条记忆。
    """

    func userPrompt(for item: MemoryItem, question: String) -> String {
        let recentFollowUps = item.followUps.suffix(3).map { followUp in
            """
            Q: \(singleLine(followUp.question, limit: 180))
            A: \(singleLine(followUp.answer, limit: 260))
            """
        }.joined(separator: "\n")

        var sections: [String] = []
        sections.append("标题: \(singleLine(item.title, limit: 160))")

        if let sourceURL = item.sourceURL?.absoluteString, !sourceURL.isEmpty {
            sections.append("来源: \(sourceURL)")
        }

        appendIfPresent("AI 摘要", item.insight.summary, limit: 900, into: &sections)
        appendIfPresent("结构化整理", item.insight.structuredMarkdown, limit: 1_400, into: &sections)
        appendListIfPresent("实体", item.insight.entities, itemLimit: 80, totalLimit: 360, into: &sections)
        appendListIfPresent("标签", item.insight.tags, itemLimit: 80, totalLimit: 280, into: &sections)
        appendIfPresent("用户笔记", item.userNotes, limit: 600, into: &sections)

        let sourceExcerpt = relevantExcerpt(from: item.normalizedText.isEmpty ? item.rawText : item.normalizedText, question: question, limit: 1_200)
        appendIfPresent("原文摘录", sourceExcerpt, limit: 1_200, into: &sections)

        let attachmentText = item.attachments
            .compactMap(\.extractedText)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        appendIfPresent("附件文字摘录", relevantExcerpt(from: attachmentText, question: question, limit: 900), limit: 900, into: &sections)

        if !recentFollowUps.isEmpty {
            sections.append("最近已保存追问:\n\(recentFollowUps)")
        }

        return """
        当前记忆:
        \(sections.joined(separator: "\n\n"))

        用户追问:
        \(question)
        """
    }

    private func appendIfPresent(_ title: String, _ value: String?, limit: Int, into sections: inout [String]) {
        guard let value else { return }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        sections.append("\(title):\n\(truncated(clean, limit: limit))")
    }

    private func appendListIfPresent(_ title: String, _ values: [String], itemLimit: Int, totalLimit: Int, into sections: inout [String]) {
        let cleanValues = values
            .map { singleLine($0, limit: itemLimit) }
            .filter { !$0.isEmpty }
        guard !cleanValues.isEmpty else { return }
        sections.append("\(title): \(truncated(cleanValues.joined(separator: " / "), limit: totalLimit))")
    }

    private func relevantExcerpt(from text: String, question: String, limit: Int) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }

        let keywords = queryKeywords(from: question)
        guard !keywords.isEmpty else {
            return truncated(clean, limit: limit)
        }

        let matchingLines = clean
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard !line.isEmpty else { return false }
                return keywords.contains { line.localizedCaseInsensitiveContains($0) }
            }

        if matchingLines.isEmpty {
            return truncated(clean, limit: limit)
        }

        return truncated(matchingLines.joined(separator: "\n"), limit: limit)
    }

    private func queryKeywords(from question: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
        let wordKeywords = question
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }

        if !wordKeywords.isEmpty {
            var seen: Set<String> = []
            var result: [String] = []
            for keyword in wordKeywords where seen.insert(keyword).inserted {
                result.append(keyword)
                if result.count == 8 {
                    break
                }
            }
            return result
        }

        let characterKeywords = question
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return Array(characterKeywords.prefix(8))
    }

    private func singleLine(_ value: String, limit: Int) -> String {
        truncated(
            value
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            limit: limit
        )
    }

    private func truncated(_ value: String, limit: Int) -> String {
        guard value.count > limit else { return value }
        return String(value.prefix(limit)) + "..."
    }
}
