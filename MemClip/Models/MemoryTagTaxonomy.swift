import Foundation

enum MemoryTagTaxonomy {
    static let maxTags = 5

    static let canonicalTags = [
        "账号",
        "购物",
        "快递",
        "票据",
        "餐饮",
        "旅行",
        "课程",
        "工作",
        "任务",
        "日程",
        "文章",
        "视频",
        "社交内容",
        "图片",
        "文件",
        "代码",
        "健康",
        "金融",
        "地点",
        "灵感",
        "娱乐"
    ]

    static var promptInstruction: String {
        """
        tags 必须从固定词表中选择，最多 \(maxTags) 个，不要创造新标签。
        固定词表：\(canonicalTags.joined(separator: "、"))。
        具体人物、地点、品牌、店名、平台名、课程名、日期和金额放入 entities，不要当作 tag。
        如果没有足够把握，少选 tag；不要用近义词替代固定词表。
        """
    }

    static func normalizedTags(
        from incoming: [String]?,
        required requiredTags: [String] = [],
        limit: Int = maxTags
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()

        for value in requiredTags + (incoming ?? []) {
            guard let tag = canonicalTag(for: value) else { continue }
            let key = normalizedKey(tag)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(tag)
            if result.count >= limit { break }
        }

        return result
    }

    static func tags(matching text: String, seedTags: [String] = []) -> [String] {
        let normalizedText = normalizedKey(text)
        var candidates = seedTags

        for rule in keywordRules {
            if rule.keywords.contains(where: { normalizedText.contains(normalizedKey($0)) }) {
                candidates.append(rule.tag)
            }
        }

        return normalizedTags(from: candidates)
    }

    private static func canonicalTag(for value: String) -> String? {
        let key = normalizedKey(value)
        guard !key.isEmpty else { return nil }

        if let exact = canonicalByKey[key] {
            return exact
        }

        if let alias = aliasMap[key] {
            return alias
        }

        for rule in keywordRules {
            if rule.keywords.contains(where: { key.contains(normalizedKey($0)) }) {
                return rule.tag
            }
        }

        return nil
    }

    private static let canonicalByKey = Dictionary(
        uniqueKeysWithValues: canonicalTags.map { (normalizedKey($0), $0) }
    )

    private static let aliasMap: [String: String] = {
        var aliases: [String: String] = [:]
        for rule in keywordRules {
            for alias in rule.aliases + [rule.tag] {
                aliases[normalizedKey(alias)] = rule.tag
            }
        }
        return aliases
    }()

    private static let keywordRules: [TagRule] = [
        TagRule(tag: "快递", aliases: ["物流", "包裹", "取件", "取件码", "运单", "快递单"], keywords: ["快递", "物流", "包裹", "取件码", "运单"]),
        TagRule(tag: "票据", aliases: ["账单", "小票", "收据", "发票", "凭证", "报销"], keywords: ["发票", "小票", "收据", "报销", "凭证"]),
        TagRule(tag: "餐饮", aliases: ["美食", "外卖", "探店", "餐厅", "饭店", "咖啡", "奶茶"], keywords: ["餐厅", "美食", "探店", "外卖", "咖啡", "奶茶", "菜单", "饿了么", "美团"]),
        TagRule(tag: "旅行", aliases: ["行程", "酒店", "机票", "火车票", "民宿", "景点", "攻略"], keywords: ["旅行", "酒店", "机票", "火车票", "行程", "民宿", "景点", "路线", "攻略"]),
        TagRule(tag: "课程", aliases: ["学习", "作业", "考试", "论文", "讲义", "教程"], keywords: ["课程", "作业", "考试", "论文", "学习", "讲义", "教程", "lecture", "homework", "canvas"]),
        TagRule(tag: "工作", aliases: ["会议", "项目", "需求", "方案", "客户", "同事"], keywords: ["会议", "项目", "需求", "方案", "客户", "同事", "邮件"]),
        TagRule(tag: "购物", aliases: ["订单", "电商", "商品", "购买", "下单"], keywords: ["订单", "价格", "优惠", "购买", "购物", "商品", "下单", "淘宝", "京东", "拼多多", "amazon"]),
        TagRule(tag: "任务", aliases: ["待办", "提醒", "todo", "deadline"], keywords: ["待办", "提醒", "截止", "deadline", "todo"]),
        TagRule(tag: "日程", aliases: ["日历", "预约", "活动", "时间安排"], keywords: ["日程", "日历", "预约", "活动", "时间安排"]),
        TagRule(tag: "视频", aliases: ["字幕总结", "直播", "播放", "影片"], keywords: ["视频", "直播", "字幕", "播放", "youtube", "bilibili", "b站"]),
        TagRule(tag: "社交内容", aliases: ["微博", "小红书", "推文", "帖子", "评论", "社媒"], keywords: ["微博", "小红书", "推文", "帖子", "评论", "instagram", "threads", "twitter"]),
        TagRule(tag: "图片", aliases: ["截图", "照片", "相册"], keywords: ["截图", "图片", "照片", "相册"]),
        TagRule(tag: "文件", aliases: ["PDF", "文档", "表格", "幻灯片"], keywords: ["pdf", "文档", "文件", "表格", "幻灯片"]),
        TagRule(tag: "文章", aliases: ["链接", "网页", "博客", "新闻", "阅读", "稍后读"], keywords: ["文章", "链接", "网页", "博客", "新闻", "阅读"]),
        TagRule(tag: "代码", aliases: ["编程", "开发", "bug", "API", "GitHub", "PR"], keywords: ["代码", "编程", "开发", "github", "api", "bug", "pull request"]),
        TagRule(tag: "健康", aliases: ["医疗", "体检", "药品", "运动"], keywords: ["健康", "医疗", "医院", "体检", "药", "运动"]),
        TagRule(tag: "金融", aliases: ["支付", "消费", "预算", "投资", "银行", "股票"], keywords: ["支付", "消费", "金额", "银行", "预算", "股票", "投资", "支付宝", "微信支付", "¥", "￥"]),
        TagRule(tag: "地点", aliases: ["地址", "导航", "地图", "位置"], keywords: ["地址", "导航", "地图", "位置", "路线"]),
        TagRule(tag: "账号", aliases: ["登录", "密码", "验证码", "账户"], keywords: ["账号", "账户", "登录", "密码", "验证码"]),
        TagRule(tag: "灵感", aliases: ["想法", "idea", "设计", "素材"], keywords: ["灵感", "想法", "idea", "设计", "素材"]),
        TagRule(tag: "娱乐", aliases: ["电影", "游戏", "音乐", "演出", "综艺"], keywords: ["电影", "游戏", "音乐", "演出", "综艺"])
    ]

    private static func normalizedKey(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .joined()
    }
}

private struct TagRule {
    let tag: String
    let aliases: [String]
    let keywords: [String]
}
