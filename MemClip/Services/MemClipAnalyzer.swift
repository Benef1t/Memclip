import Foundation

struct MemoryAnalyzer {
    func analyze(_ item: MemoryItem) -> MemoryItem {
        var updated = item
        let text = bestText(for: item)
        let title = title(for: item, text: text)
        let keyPoints = keyPoints(from: text)
        let tags = tags(for: item, text: text)
        let entities = entities(from: text, sourceURL: item.sourceURL)
        let collections = collections(for: item, tags: tags, text: text)
        let limitations = limitations(for: item)

        updated.title = title
        updated.normalizedText = text
        updated.insight = AIInsight(
            summary: summary(from: text, fallbackTitle: title),
            structuredMarkdown: nil,
            keyPoints: keyPoints,
            entities: entities,
            tags: tags,
            suggestedCollections: collections,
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

    private func keyPoints(from text: String) -> [String] {
        let separators = CharacterSet(charactersIn: "。！？!?;\n")
        let sentences = text
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 6 }

        return Array(sentences.prefix(4))
    }

    private func tags(for item: MemoryItem, text: String) -> [String] {
        let lowercase = text.lowercased()
        var tags = Set<String>()

        if item.sourceKind == .screenshot { tags.insert("截图") }
        if item.sourceKind == .url || item.sourceURL != nil { tags.insert("链接") }
        if item.attachments.contains(where: { $0.kind == .image || $0.kind == .screenshot }) { tags.insert("图片") }
        if item.attachments.contains(where: { $0.kind == .pdf }) { tags.insert("PDF") }
        if item.sourceURL?.host?.contains("weibo") == true || lowercase.contains("weibo") || text.contains("微博") {
            tags.insert("微博")
        }

        let dictionary: [(String, [String])] = [
            ("旅行", ["旅行", "酒店", "机票", "行程", "景点", "路线"]),
            ("美食", ["餐厅", "美食", "探店", "咖啡", "外卖", "奶茶"]),
            ("学习", ["课程", "论文", "学习", "笔记", "知识", "教程"]),
            ("工作", ["会议", "项目", "需求", "方案", "客户", "任务"]),
            ("购物", ["订单", "价格", "优惠", "购买", "购物", "快递"]),
            ("账单", ["账单", "小票", "支付", "消费", "金额", "¥", "￥"]),
            ("待办", ["待办", "提醒", "明天", "今天", "截止", "deadline"]),
            ("视频", ["视频", "直播", "字幕", "播放"])
        ]

        for (tag, keywords) in dictionary where keywords.contains(where: { lowercase.contains($0.lowercased()) }) {
            tags.insert(tag)
        }

        return Array(tags).sorted()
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

    private func collections(for item: MemoryItem, tags: [String], text: String) -> [String] {
        var collections = Set<String>()

        if tags.contains("微博") { collections.insert("微博收藏") }
        if tags.contains("截图") { collections.insert("截图导入") }
        if tags.contains("旅行") { collections.insert("旅行攻略") }
        if tags.contains("美食") { collections.insert("美食探店") }
        if tags.contains("学习") { collections.insert("学习资料") }
        if tags.contains("工作") { collections.insert("工作资料") }
        if tags.contains("购物") || tags.contains("账单") { collections.insert("消费与订单") }
        if tags.contains("待办") { collections.insert("待办与日程") }
        if tags.contains("链接") { collections.insert("链接稍后看") }
        if item.attachments.contains(where: { $0.kind == .remoteImage }) { collections.insert("含网页图片") }

        if collections.isEmpty && !text.isEmpty {
            collections.insert("未分类")
        }

        return Array(collections).sorted()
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
