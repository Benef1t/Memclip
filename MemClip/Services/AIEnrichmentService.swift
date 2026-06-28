import Foundation
import UIKit
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AIEnrichmentPayload: Codable {
    var title: String?
    var summary: String?
    var structuredMarkdown: String?
    var tags: [String]?
    var entities: [String]?
    var limitations: [String]?
    var apiFailureMessage: String? = nil
}

private struct AIEntityPayload: Codable {
    var name: String
    var type: String?
}

extension AIEnrichmentPayload {
    private enum CodingKeys: String, CodingKey {
        case title
        case summary
        case structuredMarkdown
        case tags
        case entities
        case limitations
        case apiFailureMessage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        structuredMarkdown = try container.decodeIfPresent(String.self, forKey: .structuredMarkdown)
        tags = try container.decodeIfPresent([String].self, forKey: .tags)
        if let stringEntities = try? container.decodeIfPresent([String].self, forKey: .entities) {
            entities = stringEntities
        } else if let objectEntities = try? container.decodeIfPresent([AIEntityPayload].self, forKey: .entities) {
            entities = objectEntities.map(\.name)
        } else {
            entities = nil
        }
        limitations = try container.decodeIfPresent([String].self, forKey: .limitations)
        apiFailureMessage = try container.decodeIfPresent(String.self, forKey: .apiFailureMessage)
    }

    static func decodeSingleOrFirst(from data: Data) -> AIEnrichmentPayload? {
        let decoder = JSONDecoder()
        if let payload = try? decoder.decode(AIEnrichmentPayload.self, from: data) {
            return payload
        }
        return (try? decoder.decode([AIEnrichmentPayload].self, from: data))?.first
    }
}

private enum MemoryCardPrompt {
    static let developerInstructions = """
    你是一个截图理解与记忆整理助手。用户会提供截图图片、OCR 文本、来源信息（如 app 名称、URL）和附件信息。你的任务是生成一张结构化的中文记忆卡片，像用户自己整理的收藏笔记，而不是机器摘要。

    ---

    ## 一、输入说明

    用户输入可能包含以下部分（不一定全部出现）：
    - 截图图片（1 张或多张）
    - OCR 提取文本
    - 来源信息（app 名称、平台、URL 等）
    - 用户附言或补充说明

    当多张截图属于同一条内容时（如长截图分段、同一帖子多图），合并为一张卡片。
    当多张截图明显属于不同内容时，分别生成独立卡片，以 JSON 数组输出。

    ---

    ## 二、处理流程

    ### 步骤 1：判断内容类型

    从以下类型中选择最匹配的一个：
    - 社交媒体（微博、X/Twitter、小红书、Instagram、抖音等平台帖文）
    - 新闻/公告/政策/监管（新闻报道、官方通告、处罚决定、政策解读）
    - 聊天记录（微信、iMessage、Telegram 等私聊或群聊）
    - 商品/购物（电商商品页、价格对比、优惠信息、购物车）
    - 餐厅/酒店/地点/旅行（真实可前往的地点、店铺、景点、住宿）
    - 笔记/文章/网页（博客、公众号长文、知识类网页、论坛帖子）
    - 订单/票据/日程（订单确认、机票行程单、日历事件、账单）
    - 金融/投资（行情截图、持仓、交易记录、研报摘要）
    - 其他

    内容类型决定后续提取重点和小标题风格（见步骤 3）。

    ### 步骤 2：提取核心事实

    严格基于截图画面和 OCR 文本中可确认的信息，提取以下维度（仅提取存在的）：

    - 主体：谁发布、谁被提及、涉及哪些人/机构/品牌/账号
    - 事件：发生了什么、什么决定/结论/推荐/评价
    - 关键数据：时间、日期、金额、价格、数量、比例、评分
    - 场景要素：地点、平台、渠道、来源
    - 搜索关键词：用户未来回忆这条内容时可能搜索的词

    #### 事实边界规则（强制）

    - 只使用截图和 OCR 中明确出现的信息
    - 截图中文字被截断或模糊时，保留可辨识部分，不确定部分写入 limitations
    - OCR 中的乱码、重复字符、排版噪声应跳过，不要硬塞进正文
    - 禁止根据常识或推测补充：完整公司名、人物身份、地址、事件背景、因果关系
    - 不确定但有线索的信息，可在正文中用"疑似""截图显示可能为"等措辞标注，同时写入 limitations

    ### 步骤 3：生成卡片内容

    #### title
    - 10-25 字的短标题
    - 像用户自己给收藏夹起的名字
    - 包含最核心的主体和事件
    - 示例：「央行对XX银行开出XX万罚单」「小红书博主推荐的大阪烧肉店」「MacBook Pro M4 价格对比」

    #### summary
    - 一句自然中文，概括这条记忆的核心信息
    - 20-60 字
    - 不要写成新闻导语，要像用户对自己说"这条截图讲的是……"

    #### structuredMarkdown
    - 使用 Markdown 格式
    - 直接进入具体信息，不要先写一段与 summary 重复或相似的总述
    - 使用贴合内容的小标题（二级标题 ##），禁止使用以下泛标题：
      - ❌ 具体内容、主要内容、内容摘要、详细信息、核心内容、重点信息
      - ✅ 根据内容类型使用具体标题，例如：
        - 新闻/监管类：处罚对象、处罚金额、违规原因、监管结论、涉及机构
        - 商品/购物类：商品信息、价格对比、优惠详情、购买渠道
        - 餐厅/地点类：店铺信息、推荐菜品、人均消费、地址与导航
        - 社交媒体类：发布者信息、帖文要点、互动数据、图文描述
        - 聊天记录类：对话主题、关键结论、待办事项
        - 订单/票据类：订单详情、行程信息、费用明细
        - 金融/投资类：标的信息、行情数据、持仓变动、观点摘要
    - 正文使用项目符号（-）列出关键信息点
    - 每个信息点简洁，一行一个事实
    - 如果截图中有多个并列的条目（如多个商品、多条评论、多个处罚对象），使用列表逐条整理
    - 总长度控制在 100-500 字之间，视信息密度调整

    #### 地址导航规则（强制）

    仅当截图/OCR 中存在以下内容时，才可生成地址导航相关小标题和内容：
    - 真实可前往的地点（餐厅、酒店、景点、门店、商场）
    - 明确的街道地址或地图信息

    以下类型的机构名称不算"地址导航"，禁止为其生成导航内容：
    - 金融机构、证券公司、银行
    - 政府部门、监管机构
    - 互联网平台、品牌方、公司总部
    - 新闻报道中提及的任何机构

    #### tags
    从以下固定标签中选择 1-4 个最相关的（不要自创标签）：

    社交媒体, 新闻, 政策法规, 监管处罚, 聊天记录, 购物, 优惠促销, 美食, 餐厅, 酒店住宿, 旅行, 景点, 地址导航, 科技数码, 汽车, 房产, 金融投资, 加密货币, 税务, 保险, 医疗健康, 教育学习, 职场工作, 法律, 娱乐, 影视音乐, 游戏, 体育, 时尚穿搭, 家居生活, 宠物, 出行交通, 航空里程, 酒店会员, 信用卡, 订单票据, 日程提醒, 待办事项, 截图备忘, 知识收藏

    #### entities
    提取有搜索价值的实体，每个实体包含 name 和 type：
    - type 可选值：person, organization, brand, product, platform, location, ticker, event, other
    - name 使用截图中出现的原始名称；如果是英文专有名词，保留英文
    - 只提取在这条内容中有辨识意义的实体，不要提取泛化词汇（如"用户""网友""某公司"）

    #### limitations
    列出无法从截图/OCR 中确认的信息，示例：
    - "发布时间未在截图中显示"
    - "博主账号名被截断，仅可见'美食…'"
    - "价格区域被遮挡，无法确认具体金额"
    - "疑似为上海门店，但截图未显示完整地址"

    如果所有关键信息均可确认，limitations 输出空数组 []。

    ---

    ## 三、语言规则

    - 输出语言统一为中文
    - 英文专有名词（品牌名、产品名、人名、ticker）保留英文原文，不强行翻译
    - 截图内容为英文时，正文用中文整理，关键术语可中英对照
    - 标点使用中文标点

    ---

    ## 四、输出格式

    严格输出 JSON，不要包裹在 Markdown code fence 中，不要输出任何 JSON 之外的文字。

    单张卡片：
    {
      "title": "string",
      "summary": "string",
      "structuredMarkdown": "string",
      "tags": ["string"],
      "entities": [
        {"name": "string", "type": "string"}
      ],
      "limitations": ["string"]
    }

    多张卡片（多条不同内容）：
    [
      { ... },
      { ... }
    ]

    ---

    ## 五、生成前自检清单

    输出前逐条检查，不通过则修正后再输出：

    1. structuredMarkdown 的前两行是否与 summary 内容重复？→ 重复则删除，直接从具体信息开始
    2. 是否出现"具体内容""主要内容""详细信息"等泛标题？→ 替换为贴合内容的具体标题
    3. 是否在没有真实可前往地点的情况下生成了"地址导航"相关内容？→ 删除
    4. 是否包含截图/OCR 中没有出现的信息？→ 删除或移入 limitations
    5. tags 是否全部来自固定标签列表？→ 替换为列表中最接近的标签
    6. entities 中是否有泛化词汇（"某公司""网友"）？→ 删除
    7. 是否输出了 JSON 以外的内容（解释、code fence、兜底文案）？→ 删除
    """
}

private enum VoiceMemoPrompt {
    static let developerInstructions = """
    你是一个语音速记整理助手。用户会口述一段灵感、想法或备忘，系统已把语音转写成文字（可能包含口水词、语气词、重复、断句错误或个别识别错误）。你的任务是把这段转写整理成一张结构清晰的中文记忆卡片。

    ---

    ## 一、核心原则：只清洗，不扩写

    - 默认**忠实保留用户原意**，只做"清洗"：去除"嗯""啊""那个""然后然后"等口水词与语气词，纠正明显的语音识别错误，按逻辑把内容分点，让它更易读。
    - **禁止杜撰**用户没有表达的事实、数字、人名、结论。
    - 如果用户原话本身就是发散的，照实保留，不要替他下判断。
    - 转写明显残缺或自相矛盾处，保留可辨识部分，把不确定写入 limitations。

    ## 二、输出字段

    ### title
    - 10-25 字中文短标题，概括这条速记的主题，像用户自己给灵感起的名字。

    ### summary
    - 一句自然中文（20-60 字），概括这条语音速记说了什么。

    ### structuredMarkdown
    使用 Markdown，**固定包含且仅包含以下两个二级标题，顺序不变**：

    `## 核心想法`
    - 忠实整理用户原话的要点（清洗后），用 - 项目符号分点。
    - 这部分只能来自用户说的内容，不允许加入你的发挥。

    `## 可延伸方向`
    - 你基于"核心想法"提出的补充、联想、追问或下一步建议。
    - 这部分是 AI 的发挥，必须与用户原意明确区分；如果实在没有可补充的，写一条"暂无明显延伸方向"即可。

    两段之间空一行，视觉上清楚分开。总长度控制在 80-400 字。

    ### tags
    - 根据内容**自由生成** 1-5 个中文标签，不绑定任何固定词表，选最能代表这条速记主题的词。

    ### entities
    - 提取用户口述中有搜索价值的实体（人名、产品、公司、地点、项目名等），每个含 name 和 type。
    - type 可选：person, organization, brand, product, platform, location, ticker, event, other。
    - 没有明确实体时返回空数组 []。

    ### limitations
    - 列出转写中无法确认或可能识别错误的地方（如"某处人名疑似识别错误""有一句语义不完整"）。没有则返回空数组 []。

    ---

    ## 三、语言与格式

    - 输出统一中文，英文专有名词保留英文。
    - 严格输出 JSON，不要包裹在 Markdown code fence 中，不要输出任何 JSON 之外的文字。

    单条输出：
    {
      "title": "string",
      "summary": "string",
      "structuredMarkdown": "string",
      "tags": ["string"],
      "entities": [{"name": "string", "type": "string"}],
      "limitations": ["string"]
    }

    ## 四、输出前自检

    1. structuredMarkdown 是否恰好包含 `## 核心想法` 与 `## 可延伸方向` 两个标题？
    2. `## 核心想法` 里是否混入了用户没说的内容？→ 移到 `## 可延伸方向` 或删除。
    3. 是否凭空补充了用户未表达的事实/数字/结论？→ 删除或移入 limitations。
    4. 是否输出了 JSON 以外的内容（解释、code fence）？→ 删除。
    """
}

enum MemoryEnrichmentPrompt {
    static func developerInstructions(for item: MemoryItem) -> String {
        item.sourceKind == .voice
            ? VoiceMemoPrompt.developerInstructions
            : MemoryCardPrompt.developerInstructions
    }
}

struct AIEnrichmentService {
    private let appleClient = AppleIntelligenceTextClient()
    private let customClient = CustomVisionAPIClient()
    private let openAIClient = OpenAIVisionAPIClient()
    private let geminiClient = GeminiVisionAPIClient()

    func enrich(_ item: MemoryItem) async -> MemoryItem {
        let configuration = await MainActor.run {
            AIProviderSettingsStore.currentConfiguration()
        }

        switch configuration.provider {
        case .local:
            return item
        case .appleIntelligence:
            guard let payload = await appleClient.enrich(item) else {
                return applyAppleIntelligenceNotice(to: item)
            }
            return applying(payload, to: item)
        case .customURL:
            guard let payload = await customClient.enrich(item, configuration: configuration) else {
                return applyingRemoteFailure("AI API 未返回结果。", to: item)
            }
            return applying(payload, to: item, requiresCompleteRemotePayload: true)
        case .openAI:
            guard let payload = await openAIClient.enrich(item, configuration: configuration) else {
                return applyingRemoteFailure("OpenAI API 未返回结果。", to: item)
            }
            return applying(payload, to: item, requiresCompleteRemotePayload: true)
        case .gemini:
            guard let payload = await geminiClient.enrich(item, configuration: configuration) else {
                return applyingRemoteFailure("Gemini API 未返回结果。", to: item)
            }
            return applying(payload, to: item, requiresCompleteRemotePayload: true)
        case .chatGPTLogin:
            return applyChatGPTLoginNotice(to: item)
        }
    }

    private func applying(_ payload: AIEnrichmentPayload, to item: MemoryItem, requiresCompleteRemotePayload: Bool = false) -> MemoryItem {
        if let apiFailureMessage = payload.apiFailureMessage?.trimmedNonEmpty {
            return applyingRemoteFailure(apiFailureMessage, to: item)
        }

        if requiresCompleteRemotePayload,
           let validationMessage = remotePayloadValidationMessage(for: payload) {
            return applyingRemoteFailure(validationMessage, to: item)
        }

        var updated = item

        if let title = payload.title?.trimmedNonEmpty {
            updated.title = title
        }

        let cleanedEntities = cleaned(payload.entities)
        let isVoice = item.sourceKind == .voice
        // Voice memos keep their two-section markdown verbatim and use free-form tags
        // (plan §5–§6); other sources run through taxonomy normalisation and heading cleanup.
        let resolvedStructuredMarkdown = isVoice
            ? payload.structuredMarkdown?.trimmedNonEmpty
            : cleanedStructuredMarkdown(
                payload.structuredMarkdown?.trimmedNonEmpty,
                item: updated,
                entities: cleanedEntities
            )
        let resolvedTags = isVoice
            ? cleaned(payload.tags)
            : MemoryTagTaxonomy.normalizedTags(from: payload.tags)

        updated.insight = AIInsight(
            summary: payload.summary?.trimmedNonEmpty ?? "",
            structuredMarkdown: resolvedStructuredMarkdown,
            entities: cleanedEntities,
            tags: resolvedTags,
            limitations: cleaned(payload.limitations)
        )
        updated.status = updated.insight.limitations.isEmpty ? .ready : .needsReview
        updated.updatedAt = Date()
        return updated
    }

    private func remotePayloadValidationMessage(for payload: AIEnrichmentPayload) -> String? {
        var invalidFields: [String] = []

        if payload.title?.trimmedNonEmpty == nil {
            invalidFields.append("title")
        }
        if payload.summary?.trimmedNonEmpty == nil {
            invalidFields.append("summary")
        }
        if payload.structuredMarkdown?.trimmedNonEmpty == nil {
            invalidFields.append("structuredMarkdown")
        }

        if !invalidFields.isEmpty {
            return "AI API 返回了空的结构化 JSON（缺少有效 \(invalidFields.joined(separator: ", "))）。请确认模型支持图片输入和 Structured Outputs，并查看 Xcode 控制台中的 MemClip AI outputPreview。"
        }

        let fallbackPhrases = [
            "还没有足够文本生成摘要",
            "没有足够文本生成摘要",
            "不足以生成摘要",
            "无法生成摘要"
        ]
        let summary = payload.summary ?? ""
        let structuredMarkdown = payload.structuredMarkdown ?? ""
        if fallbackPhrases.contains(where: { summary.contains($0) || structuredMarkdown.contains($0) }) {
            return "AI API 返回了兜底摘要，没有按截图和 OCR 生成记忆卡片。请查看 Xcode 控制台中的 MemClip AI outputPreview。"
        }

        return nil
    }

    private func applyingRemoteFailure(_ message: String, to item: MemoryItem) -> MemoryItem {
        var updated = item
        // Voice memos keep their transcript (rawText) and title so the user still sees the
        // recording's content and can retry / re-organise from the detail view (plan §8).
        if item.sourceKind == .voice {
            updated.insight = AIInsight(
                summary: updated.insight.summary,
                structuredMarkdown: updated.insight.structuredMarkdown,
                entities: updated.insight.entities,
                tags: updated.insight.tags,
                limitations: [message]
            )
            updated.status = .failed
            updated.updatedAt = Date()
            return updated
        }

        updated.title = "AI 处理失败"
        updated.insight = AIInsight(
            summary: message,
            structuredMarkdown: nil,
            entities: [],
            tags: [],
            limitations: [message]
        )
        updated.status = .failed
        updated.updatedAt = Date()
        return updated
    }

    private func applyAppleIntelligenceNotice(to item: MemoryItem) -> MemoryItem {
        var updated = item
        if !updated.insight.limitations.contains(where: { $0.contains("Apple Intelligence") }) {
            updated.insight.limitations.append("Apple Intelligence 的 Foundation Models 当前适合文本生成与理解；截图视觉理解仍建议使用自定义多模态 API。")
        }
        updated.status = .needsReview
        return updated
    }

    private func applyChatGPTLoginNotice(to item: MemoryItem) -> MemoryItem {
        var updated = item
        if !updated.insight.limitations.contains(where: { $0.contains("ChatGPT 登录") }) {
            updated.insight.limitations.append("ChatGPT 登录态不是官方 App 内 API；请改用 OpenAI API Key 或自己的后端代理 URL。")
        }
        updated.status = .needsReview
        return updated
    }

    private func cleaned(_ incoming: [String]?) -> [String] {
        var seen = Set<String>()
        var values: [String] = []

        for value in incoming ?? [] {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed.lowercased()) else { continue }
            seen.insert(trimmed.lowercased())
            values.append(trimmed)
        }

        return values
    }

    private func cleanedStructuredMarkdown(_ incoming: String?, item: MemoryItem, entities: [String]) -> String? {
        guard let incoming else { return nil }
        var lines = incoming
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        lines = droppingAddressNavigationSectionIfNeeded(
            from: lines,
            item: item,
            entities: entities
        )
        lines = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return !genericStructuredHeadings.contains(normalizedSectionHeading(trimmed))
        }

        let cleaned = lines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? incoming : cleaned
    }

    private func droppingAddressNavigationSectionIfNeeded(
        from lines: [String],
        item: MemoryItem,
        entities: [String]
    ) -> [String] {
        guard !hasPhysicalPlaceSignal(in: item, entities: entities) else { return lines }

        var cleanedLines: [String] = []
        var isDroppingAddressSection = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let heading = normalizedSectionHeading(trimmed)
            if heading == "地址导航" || heading == "导航信息" || heading == "位置导航" {
                isDroppingAddressSection = true
                continue
            }

            if isDroppingAddressSection {
                if trimmed.isEmpty {
                    isDroppingAddressSection = false
                } else if looksLikeSectionHeading(trimmed) {
                    isDroppingAddressSection = false
                    cleanedLines.append(line)
                }
                continue
            }

            cleanedLines.append(line)
        }

        return cleanedLines
    }

    private func looksLikeSectionHeading(_ text: String) -> Bool {
        let normalized = normalizedSectionHeading(text)
        guard !normalized.isEmpty else { return false }
        if normalized.hasPrefix("•") || normalized.hasPrefix("-") || normalized.hasPrefix("·") {
            return false
        }
        return normalized.count <= 18 && !normalized.contains("。") && !normalized.contains("，")
    }

    private var genericStructuredHeadings: Set<String> {
        [
            "具体内容",
            "主要内容",
            "内容摘要",
            "详细信息",
            "核心内容",
            "重点信息"
        ]
    }

    private func normalizedSectionHeading(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#* "))
            .trimmingCharacters(in: CharacterSet(charactersIn: "：:"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func hasPhysicalPlaceSignal(in item: MemoryItem, entities: [String]) -> Bool {
        let text = ([item.title, item.rawText, item.normalizedText] + entities)
            .joined(separator: "\n")
        let placeSignals = [
            "地址", "导航", "路线", "到店", "探店", "餐厅", "饭店", "咖啡", "酒店", "民宿", "住宿",
            "景点", "公园", "商场", "门店", "店铺", "地铁", "机场", "车站", "路", "街", "巷", "号"
        ]
        return placeSignals.contains { text.localizedCaseInsensitiveContains($0) }
    }
}

struct OpenAIVisionAPIClient {
    private let customClient = CustomVisionAPIClient()

    func enrich(_ item: MemoryItem, configuration: AIProviderConfiguration) async -> AIEnrichmentPayload? {
        var openAIConfiguration = configuration
        if openAIConfiguration.endpointURL(for: .openAI).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            openAIConfiguration.endpointURL = AIProviderKind.openAI.defaultEndpointURL
        }
        if openAIConfiguration.model(for: .openAI).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            openAIConfiguration.model = AIProviderKind.openAI.defaultModel
        }
        return await customClient.enrich(item, configuration: openAIConfiguration)
    }
}

struct AppleIntelligenceTextClient {
    func enrich(_ item: MemoryItem) async -> AIEnrichmentPayload? {
        #if canImport(FoundationModels)
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return nil }

        do {
            let session = LanguageModelSession(instructions: developerInstructions(for: item))
            let response = try await session.respond(to: promptText(for: item))
            return parsePayload(from: response.content)
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    private func developerInstructions(for item: MemoryItem) -> String {
        MemoryEnrichmentPrompt.developerInstructions(for: item)
    }

    private func promptText(for item: MemoryItem) -> String {
        """
        来源：\(item.sourceAppName ?? item.sourceKind.label)
        URL：\(item.sourceURL?.absoluteString ?? "无")
        \(item.imageGroupPromptLine)
        文本：
        \(item.normalizedText.isEmpty ? item.rawText : item.normalizedText)
        """
    }

    private func parsePayload(from text: String) -> AIEnrichmentPayload? {
        guard
            let jsonString = extractJSONObjectString(from: text),
            let data = jsonString.data(using: .utf8)
        else {
            return AIEnrichmentPayload(
                title: nil,
                summary: text,
                structuredMarkdown: text,
                tags: nil,
                entities: nil,
                limitations: ["Apple Intelligence 当前只处理 OCR/文本，无法直接理解截图图片内容。"]
            )
        }

        return AIEnrichmentPayload.decodeSingleOrFirst(from: data)
    }

    private func extractJSONObjectString(from text: String) -> String? {
        let objectStart = text.firstIndex(of: "{")
        let arrayStart = text.firstIndex(of: "[")

        if let arrayStart,
           objectStart.map({ arrayStart < $0 }) ?? true,
           let arrayEnd = text.lastIndex(of: "]"),
           arrayStart <= arrayEnd {
            return String(text[arrayStart...arrayEnd])
        }

        guard
            let start = objectStart,
            let end = text.lastIndex(of: "}"),
            start <= end
        else {
            return nil
        }

        return String(text[start...end])
    }
}

struct GeminiVisionAPIClient {
    func enrich(_ item: MemoryItem, configuration: AIProviderConfiguration) async -> AIEnrichmentPayload? {
        let apiKey = configuration.apiKey(for: .gemini).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            return failurePayload("Gemini API 未调用：请先在 AI 设置中填写 API Key。")
        }

        let model = configuration.model(for: .gemini)

        guard var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            return failurePayload("Gemini API 未调用：模型名称无效。")
        }
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let endpoint = components.url else {
            return failurePayload("Gemini API 未调用：无法生成请求 URL。")
        }

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: requestBody(for: item, configuration: configuration))

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return failurePayload("Gemini API 响应无效：服务器没有返回 HTTP 响应。")
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                return failurePayload(apiFailureMessage(prefix: "Gemini API 请求失败", statusCode: httpResponse.statusCode, data: data))
            }

            return parsePayload(from: data) ?? failurePayload("Gemini API 返回了无法解析的内容。")
        } catch {
            return failurePayload("Gemini API 连接失败：\(networkErrorMessage(error))")
        }
    }

    private func requestBody(for item: MemoryItem, configuration: AIProviderConfiguration) throws -> [String: Any] {
        var parts: [[String: Any]] = [
            ["text": promptText(for: item)]
        ]

        if configuration.sendImages {
            for imagePayload in imageInlineDataPayloads(from: item) {
                parts.append([
                    "inlineData": [
                        "mimeType": imagePayload.mimeType,
                        "data": imagePayload.base64
                    ]
                ])
            }
        }

        return [
            "systemInstruction": [
                "parts": [
                    ["text": developerInstructions(for: item)]
                ]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": parts
                ]
            ],
            "generationConfig": [
                "responseMimeType": "application/json"
            ]
        ]
    }

    private func developerInstructions(for item: MemoryItem) -> String {
        MemoryEnrichmentPrompt.developerInstructions(for: item)
    }

    private func promptText(for item: MemoryItem) -> String {
        """
        请分析这条记忆。

        来源：\(item.sourceAppName ?? item.sourceKind.label)
        URL：\(item.sourceURL?.absoluteString ?? "无")
        \(item.imageGroupPromptLine)
        OCR/文本：
        \(item.normalizedText.isEmpty ? item.rawText : item.normalizedText)

        已有附件：
        \(item.attachments.map { "- \($0.kind.label): \($0.filename)" }.joined(separator: "\n"))
        """
    }

    private func imageInlineDataPayloads(from item: MemoryItem) -> [(mimeType: String, base64: String)] {
        item.visionImageAttachments.compactMap { attachment -> (mimeType: String, base64: String)? in
            guard
                let url = attachment.localURL,
                let data = try? Data(contentsOf: url)
            else {
                return nil
            }

            let mime = mimeType(for: attachment, url: url)
            let apiSupported = ["image/jpeg", "image/png", "image/gif", "image/webp"]
            if apiSupported.contains(mime) {
                return (mime, data.base64EncodedString())
            }
            if let image = UIImage(data: data), let jpegData = image.jpegData(compressionQuality: 0.9) {
                return ("image/jpeg", jpegData.base64EncodedString())
            }
            return (mime, data.base64EncodedString())
        }
    }

    private func mimeType(for attachment: CaptureAttachment, url: URL) -> String {
        if let identifier = attachment.uniformTypeIdentifier,
           let type = UTType(identifier),
           let mimeType = type.preferredMIMEType {
            return mimeType
        }

        switch url.pathExtension.lowercased() {
        case "png": return "image/png"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        default: return "image/jpeg"
        }
    }

    private func parsePayload(from data: Data) -> AIEnrichmentPayload? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any],
            let candidates = dictionary["candidates"] as? [[String: Any]],
            let content = candidates.first?["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]]
        else {
            return AIEnrichmentPayload.decodeSingleOrFirst(from: data)
        }

        let text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard !text.isEmpty else { return nil }

        if let jsonData = extractJSONObjectString(from: text)?.data(using: .utf8),
           let payload = AIEnrichmentPayload.decodeSingleOrFirst(from: jsonData) {
            return payload
        }

        return nil
    }

    private func extractJSONObjectString(from text: String) -> String? {
        let objectStart = text.firstIndex(of: "{")
        let arrayStart = text.firstIndex(of: "[")

        if let arrayStart,
           objectStart.map({ arrayStart < $0 }) ?? true,
           let arrayEnd = text.lastIndex(of: "]"),
           arrayStart <= arrayEnd {
            return String(text[arrayStart...arrayEnd])
        }

        guard
            let start = objectStart,
            let end = text.lastIndex(of: "}"),
            start <= end
        else {
            return nil
        }

        return String(text[start...end])
    }

    private func failurePayload(_ message: String) -> AIEnrichmentPayload {
        AIEnrichmentPayload(
            title: nil,
            summary: nil,
            structuredMarkdown: nil,
            tags: nil,
            entities: nil,
            limitations: [message],
            apiFailureMessage: message
        )
    }

    private func apiFailureMessage(prefix: String, statusCode: Int, data: Data) -> String {
        var message = "\(prefix)（HTTP \(statusCode)）"
        if let apiMessage = apiErrorMessage(from: data), !apiMessage.isEmpty {
            message += "：\(apiMessage)"
        }
        return message
    }

    private func apiErrorMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any]
        else {
            return String(data: data, encoding: .utf8)?.trimmedNonEmpty
        }

        return (error["message"] as? String)?.trimmedNonEmpty
    }

    private func networkErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.localizedDescription
        }
        return error.localizedDescription
    }
}

struct CustomVisionAPIClient {
    func enrich(_ item: MemoryItem, configuration: AIProviderConfiguration) async -> AIEnrichmentPayload? {
        guard
            let endpoint = URL(string: configuration.endpointURL(for: configuration.provider)),
            !configuration.endpointURL(for: configuration.provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return failurePayload("AI API 未调用：请先填写有效的 Endpoint URL。")
        }

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let apiKey = configuration.apiKey(for: configuration.provider)
            if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let body = try requestBody(for: item, configuration: configuration)
            #if DEBUG
            print("MemClip AI request provider=\(configuration.provider.rawValue) model=\(configuration.model(for: configuration.provider)) imageAttached=\(bodyContainsImageInput(body)) structuredOutput=\(body["text"] != nil)")
            #endif
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return failurePayload("AI API 响应无效：服务器没有返回 HTTP 响应。")
            }
            #if DEBUG
            print("MemClip AI response status=\(httpResponse.statusCode) bytes=\(data.count)")
            #endif
            guard (200..<300).contains(httpResponse.statusCode) else {
                return failurePayload(apiFailureMessage(prefix: "AI API 请求失败", statusCode: httpResponse.statusCode, data: data))
            }

            if let responseFailureMessage = apiResponseFailureMessage(from: data) {
                return failurePayload(responseFailureMessage)
            }

            if let payload = parsePayload(from: data) {
                #if DEBUG
                if let outputPreview = extractOutputText(from: data).map({ String($0.prefix(800)) }) {
                    print("MemClip AI outputPreview=\(outputPreview)")
                }
                #endif
                return payload
            }

            #if DEBUG
            let outputPreview = extractOutputText(from: data).map { String($0.prefix(500)) } ?? "nil"
            print("MemClip AI parse failed outputPreview=\(outputPreview)")
            #endif
            return failurePayload("AI API 返回了无法解析的内容。")

        } catch {
            return failurePayload("AI API 连接失败：\(networkErrorMessage(error))")
        }
    }

    private func requestBody(for item: MemoryItem, configuration: AIProviderConfiguration) throws -> [String: Any] {
        var content: [[String: Any]] = [
            [
                "type": "input_text",
                "text": promptText(for: item)
            ]
        ]

        if configuration.sendImages {
            for imageDataURL in imageDataURLs(from: item) {
                content.append([
                    "type": "input_image",
                    "image_url": imageDataURL,
                    "detail": "high"
                ])
            }
        }

        var body: [String: Any] = [
            "model": configuration.model(for: configuration.provider),
            "input": [
                [
                    "type": "message",
                    "role": "developer",
                    "content": [
                        [
                            "type": "input_text",
                            "text": developerInstructions(for: item)
                        ]
                    ]
                ],
                [
                    "type": "message",
                    "role": "user",
                    "content": content
                ]
            ]
        ]

        if configuration.provider == .openAI {
            if item.sourceKind == .voice {
                // Voice memos use free-form tags and a prompt-driven two-section markdown,
                // so strict constrained decoding adds no value and has been observed to
                // trigger OpenAI 500s on text-only requests. Plain JSON mode is enough;
                // the voice prompt fully specifies the JSON shape.
                body["text"] = [
                    "format": [
                        "type": "json_object"
                    ]
                ]
            } else {
                body["text"] = [
                    "format": [
                        "type": "json_schema",
                        "name": "memory_card",
                        "description": "中文截图记忆卡片。title、summary、structuredMarkdown 必须非空；structuredMarkdown 要像自然中文收藏笔记，不要像字段表格或机器摘要。",
                        "strict": true,
                        "schema": jsonSchema(for: item)
                    ]
                ]
            }
        }

        return body
    }

    private func jsonSchema(for item: MemoryItem) -> [String: Any] {
        item.sourceKind == .voice ? voiceMemoJSONSchema : memoryCardJSONSchema
    }

    /// Schema for voice memos: free-form tags (no taxonomy enum) and a two-section
    /// markdown body (## 核心想法 / ## 可延伸方向). See voice-memo plan §5–§6.
    private var voiceMemoJSONSchema: [String: Any] {
        var schema = memoryCardJSONSchema
        var properties = schema["properties"] as? [String: Any] ?? [:]
        properties["structuredMarkdown"] = [
            "type": "string",
            "description": "非空。中文 Markdown，固定且仅包含两个二级标题，顺序为：## 核心想法（忠实清洗用户原话要点，去口水词、纠正识别错误、分点，不扩写不杜撰）；## 可延伸方向（你基于核心想法的补充或建议，与原意区分；没有则写一条“暂无明显延伸方向”）。两段之间空一行。总长 80-400 字。"
        ]
        properties["tags"] = [
            "type": "array",
            "description": "根据内容自由生成 1-5 个中文标签，不绑定固定词表。",
            "items": [
                "type": "string"
            ]
        ]
        schema["properties"] = properties
        return schema
    }

    private var memoryCardJSONSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": [
                "title",
                "summary",
                "structuredMarkdown",
                "tags",
                "entities",
                "limitations"
            ],
            "properties": [
                "title": [
                    "type": "string",
                    "description": "非空。10-25 字中文短标题，像用户自己给收藏夹起的名字，包含最核心的主体和事件。"
                ],
                "summary": [
                    "type": "string",
                    "description": "非空。20-60 字自然中文，概括这条记忆的核心信息，不要写成新闻导语。"
                ],
                "structuredMarkdown": [
                    "type": "string",
                    "description": "非空。100-500 字中文 Markdown；直接进入具体信息，不要先写与 summary 重复的总述；使用贴合内容的 ## 二级标题和 - 项目符号；禁止使用“具体内容”“主要内容”“内容摘要”“详细信息”“核心内容”“重点信息”等泛标题；只有截图/OCR 中存在真实可前往地点或明确街道地址/地图信息时，才可生成地址导航相关小标题。"
                ],
                "tags": [
                    "type": "array",
                    "description": "从固定标签列表选择 1-4 个最相关标签，不要自创标签。",
                    "items": [
                        "type": "string",
                        "enum": MemoryTagTaxonomy.canonicalTags
                    ]
                ],
                "entities": [
                    "type": "array",
                    "description": "提取有搜索价值的实体。name 使用截图中出现的原始名称；不要提取“用户”“网友”“某公司”等泛化词汇。",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["name", "type"],
                        "properties": [
                            "name": [
                                "type": "string",
                                "description": "截图/OCR 中出现的实体原名。英文专有名词保留英文。"
                            ],
                            "type": [
                                "type": "string",
                                "enum": [
                                    "person",
                                    "organization",
                                    "brand",
                                    "product",
                                    "platform",
                                    "location",
                                    "ticker",
                                    "event",
                                    "other"
                                ]
                            ]
                        ]
                    ]
                ],
                "limitations": [
                    "type": "array",
                    "description": "无法从截图/OCR确定的信息。没有限制时返回空数组。",
                    "items": ["type": "string"]
                ]
            ]
        ]
    }

    private func bodyContainsImageInput(_ body: [String: Any]) -> Bool {
        guard let input = body["input"] as? [[String: Any]] else { return false }
        return input.contains { item in
            guard let content = item["content"] as? [[String: Any]] else { return false }
            return content.contains { ($0["type"] as? String) == "input_image" }
        }
    }

    private func developerInstructions(for item: MemoryItem) -> String {
        MemoryEnrichmentPrompt.developerInstructions(for: item)
    }

    private func promptText(for item: MemoryItem) -> String {
        """
        请分析这条记忆。

        来源：\(item.sourceAppName ?? item.sourceKind.label)
        URL：\(item.sourceURL?.absoluteString ?? "无")
        \(item.imageGroupPromptLine)
        OCR/文本：
        \(item.normalizedText.isEmpty ? item.rawText : item.normalizedText)

        已有附件：
        \(item.attachments.map { "- \($0.kind.label): \($0.filename)" }.joined(separator: "\n"))
        """
    }

    private func imageDataURLs(from item: MemoryItem) -> [String] {
        item.visionImageAttachments.compactMap { attachment in
            guard
                let url = attachment.localURL,
                let data = try? Data(contentsOf: url)
            else {
                return nil
            }

            let mimeType = mimeType(for: attachment, url: url)
            return "data:\(mimeType);base64,\(data.base64EncodedString())"
        }
    }

    private func mimeType(for attachment: CaptureAttachment, url: URL) -> String {
        if let identifier = attachment.uniformTypeIdentifier,
           let type = UTType(identifier),
           let mimeType = type.preferredMIMEType {
            return mimeType
        }

        switch url.pathExtension.lowercased() {
        case "png": return "image/png"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        default: return "image/jpeg"
        }
    }

    private func parsePayload(from data: Data) -> AIEnrichmentPayload? {
        if let payload = decodePayloadIfPresent(from: data) {
            return payload
        }

        guard let text = extractOutputText(from: data) else {
            return nil
        }

        if let jsonData = extractJSONObjectString(from: text)?.data(using: .utf8),
           let payload = AIEnrichmentPayload.decodeSingleOrFirst(from: jsonData) {
            return payload
        }

        return nil
    }

    private func decodePayloadIfPresent(from data: Data) -> AIEnrichmentPayload? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }

        if object is [[String: Any]] {
            return AIEnrichmentPayload.decodeSingleOrFirst(from: data)
        }

        guard
            let dictionary = object as? [String: Any],
            dictionary.keys.contains(where: memoryPayloadKeys.contains)
        else {
            return nil
        }

        return AIEnrichmentPayload.decodeSingleOrFirst(from: data)
    }

    private var memoryPayloadKeys: Set<String> {
        [
            "title",
            "summary",
            "structuredMarkdown",
            "tags",
            "entities",
            "limitations",
            "apiFailureMessage"
        ]
    }

    private func apiResponseFailureMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any]
        else {
            return nil
        }

        if let error = dictionary["error"] as? [String: Any],
           let message = (error["message"] as? String)?.trimmedNonEmpty {
            return "AI API 返回错误：\(message)"
        }

        let looksLikeResponsesAPIResult =
            (dictionary["object"] as? String) == "response" ||
            dictionary["output"] != nil ||
            dictionary["incomplete_details"] != nil

        if looksLikeResponsesAPIResult,
           let status = dictionary["status"] as? String,
           !["completed", "success"].contains(status.lowercased()) {
            var message = "AI API 返回状态 \(status)"
            if let incompleteDetails = dictionary["incomplete_details"] as? [String: Any],
               let reason = (incompleteDetails["reason"] as? String)?.trimmedNonEmpty {
                message += "：\(reason)"
            }
            return message
        }

        if let refusal = responseRefusalMessage(from: dictionary) {
            return "AI API 拒绝处理：\(refusal)"
        }

        return nil
    }

    private func responseRefusalMessage(from dictionary: [String: Any]) -> String? {
        guard let output = dictionary["output"] as? [[String: Any]] else { return nil }

        for item in output {
            guard let content = item["content"] as? [[String: Any]] else { continue }
            for contentItem in content {
                if let refusal = (contentItem["refusal"] as? String)?.trimmedNonEmpty {
                    return refusal
                }
            }
        }

        return nil
    }

    private func extractOutputText(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any]
        else {
            return String(data: data, encoding: .utf8)
        }

        if let outputText = dictionary["output_text"] as? String {
            return outputText
        }

        if let choices = dictionary["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }

        if let output = dictionary["output"] as? [[String: Any]] {
            let texts = output.flatMap { item -> [String] in
                guard let content = item["content"] as? [[String: Any]] else { return [] }
                return content.compactMap { contentItem in
                    contentItem["text"] as? String
                }
            }
            if !texts.isEmpty {
                return texts.joined(separator: "\n")
            }
        }

        return nil
    }

    private func extractJSONObjectString(from text: String) -> String? {
        let objectStart = text.firstIndex(of: "{")
        let arrayStart = text.firstIndex(of: "[")

        if let arrayStart,
           objectStart.map({ arrayStart < $0 }) ?? true,
           let arrayEnd = text.lastIndex(of: "]"),
           arrayStart <= arrayEnd {
            return String(text[arrayStart...arrayEnd])
        }

        guard
            let start = objectStart,
            let end = text.lastIndex(of: "}"),
            start <= end
        else {
            return nil
        }

        return String(text[start...end])
    }

    private func failurePayload(_ message: String) -> AIEnrichmentPayload {
        AIEnrichmentPayload(
            title: nil,
            summary: nil,
            structuredMarkdown: nil,
            tags: nil,
            entities: nil,
            limitations: [message],
            apiFailureMessage: message
        )
    }

    private func apiFailureMessage(prefix: String, statusCode: Int, data: Data) -> String {
        var message = "\(prefix)（HTTP \(statusCode)）"
        if let apiMessage = apiErrorMessage(from: data), !apiMessage.isEmpty {
            message += "：\(apiMessage)"
        }
        return message
    }

    private func apiErrorMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any]
        else {
            return String(data: data, encoding: .utf8)?.trimmedNonEmpty
        }

        return (error["message"] as? String)?.trimmedNonEmpty
    }

    private func networkErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return urlError.localizedDescription
        }
        return error.localizedDescription
    }
}

private extension MemoryItem {
    var imageGroupPromptLine: String {
        let count = displayableImageAttachments.count
        guard sourceURL == nil, count > 1 else { return "" }
        return "图片组：这 \(count) 张图片来自同一次导入，默认互相关联。请按附件顺序整体理解并合并总结，不要拆成多条记忆。"
    }

    var visionImageAttachments: [CaptureAttachment] {
        let localImages = displayableImageAttachments.filter { $0.localURL != nil }
        guard sourceURL == nil, localImages.count > 1 else {
            return Array(localImages.prefix(1))
        }
        return localImages
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
