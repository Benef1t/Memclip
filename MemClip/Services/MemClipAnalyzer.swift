import Foundation

struct MemoryAnalyzer {
    func analyze(_ item: MemoryItem) -> MemoryItem {
        var updated = item
        let text = bestText(for: item)
        let title = title(for: item, text: text)
        let tags = tags(for: item, text: text)
        let entities = entities(from: text, sourceURL: item.sourceURL)
        let limitations = limitations(for: item)

        updated.title = title
        updated.normalizedText = text
        updated.insight = AIInsight(
            summary: summary(from: text, fallbackTitle: title),
            structuredMarkdown: nil,
            entities: entities,
            tags: tags,
            limitations: limitations
        )
        updated.captureQuality = captureQuality(for: item)
        updated.status = limitations.isEmpty ? .ready : .needsReview
        updated.updatedAt = Date()
        return updated
    }

    private func bestText(for item: MemoryItem) -> String {
        let attachmentText = item.attachments
            .compactMap(\.extractedText)
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        var seen = Set<String>()
        return [item.rawText, attachmentText, item.normalizedText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { seen.insert($0).inserted }
            .joined(separator: "\n\n")
    }

    private func title(for item: MemoryItem, text: String) -> String {
        if let host = item.sourceURL?.host, !host.isEmpty {
            if host.contains("weibo") {
                return "微博内容"
            }
            return host.replacingOccurrences(of: "www.", with: "")
        }

        if let firstLine = text
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) {
            return String(firstLine.prefix(36))
        }

        if let firstAttachment = item.attachments.first {
            return firstAttachment.filename
        }

        return item.sourceKind.label
    }

    private func summary(from text: String, fallbackTitle: String) -> String {
        let clean = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard !clean.isEmpty else {
            return "已保存 \(fallbackTitle)，等待更多内容用于摘要。"
        }

        return String(clean.prefix(180))
    }

    private func tags(for item: MemoryItem, text: String) -> [String] {
        var seedTags: [String] = []

        if item.sourceKind == .screenshot { seedTags.append("图片") }
        if item.sourceKind == .url || item.sourceURL != nil { seedTags.append("文章") }
        if item.attachments.contains(where: { $0.kind == .image || $0.kind == .screenshot }) { seedTags.append("图片") }
        if item.attachments.contains(where: { $0.kind == .pdf || $0.kind == .file }) { seedTags.append("文件") }
        if item.sourceURL?.host?.contains("weibo") == true || text.localizedCaseInsensitiveContains("weibo") || text.contains("微博") {
            seedTags.append("社交内容")
        }

        return MemoryTagTaxonomy.tags(matching: text, seedTags: seedTags)
    }

    private func entities(from text: String, sourceURL: URL?) -> [String] {
        var entities = Set<String>()
        if let host = sourceURL?.host {
            entities.insert(host)
        }

        entities.formUnion(matches(in: text, pattern: #"https?://[^\s]+"#))
        entities.formUnion(matches(in: text, pattern: #"[¥￥]\s?\d+(?:\.\d{1,2})?"#))
        entities.formUnion(matches(in: text, pattern: #"\d{1,2}月\d{1,2}日"#))
        entities.formUnion(matches(in: text, pattern: #"\d{4}[-/]\d{1,2}[-/]\d{1,2}"#))

        return Array(entities).sorted()
    }

    private func captureQuality(for item: MemoryItem) -> CaptureQuality {
        if item.attachments.contains(where: { $0.kind == .remoteImage }) {
            return .extractedWebContent
        }
        if item.attachments.contains(where: { $0.kind == .screenshot }) {
            return .screenshotOCR
        }
        if item.attachments.contains(where: { $0.kind == .image || $0.kind == .pdf || $0.kind == .file }) {
            return .originalAttachment
        }
        if item.sourceURL != nil {
            return .extractedWebContent
        }
        if !item.rawText.isEmpty {
            return .textOnly
        }
        return .unknown
    }

    private func limitations(for item: MemoryItem) -> [String] {
        var limitations: [String] = []

        let hasOnlyScreenshot = item.attachments.contains(where: { $0.kind == .screenshot }) &&
            item.attachments.allSatisfy { $0.kind == .screenshot }

        if hasOnlyScreenshot {
            limitations.append("当前只拿到了截图像素，截图里的缩略图无法还原成原始大图。")
        }

        if item.sourceURL?.host?.contains("weibo") == true &&
            !item.attachments.contains(where: { $0.kind == .image || $0.kind == .remoteImage }) {
            limitations.append("微博原图需要微博分享动作提供图片附件，或帖子链接能公开访问图片资源。")
        }

        return limitations
    }

    private func matches(in text: String, pattern: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { result in
            guard let matchRange = Range(result.range, in: text) else { return nil }
            return String(text[matchRange])
        }
    }
}
