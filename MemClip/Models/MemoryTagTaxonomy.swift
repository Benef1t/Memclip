import Foundation

nonisolated enum MemoryTagTaxonomy {
    static let maxTags = 4

    static let canonicalTags = [
        "社交媒体",
        "新闻",
        "政策法规",
        "监管处罚",
        "聊天记录",
        "购物",
        "优惠促销",
        "美食",
        "餐厅",
        "酒店住宿",
        "旅行",
        "景点",
        "地址导航",
        "科技数码",
        "汽车",
        "房产",
        "金融投资",
        "加密货币",
        "税务",
        "保险",
        "医疗健康",
        "教育学习",
        "职场工作",
        "法律",
        "娱乐",
        "影视音乐",
        "游戏",
        "体育",
        "时尚穿搭",
        "家居生活",
        "宠物",
        "出行交通",
        "航空里程",
        "酒店会员",
        "信用卡",
        "订单票据",
        "日程提醒",
        "待办事项",
        "截图备忘",
        "知识收藏"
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
        TagRule(tag: "社交媒体", aliases: ["社交内容", "微博", "小红书", "推文", "帖子", "评论", "社媒"], keywords: ["微博", "小红书", "推文", "帖子", "评论", "instagram", "threads", "twitter", "x.com"]),
        TagRule(tag: "新闻", aliases: ["文章", "公告", "报道", "网页", "博客", "阅读", "稍后读"], keywords: ["新闻", "公告", "报道", "文章", "网页", "博客", "阅读"]),
        TagRule(tag: "政策法规", aliases: ["政策", "法规", "条例", "规定"], keywords: ["政策", "法规", "条例", "规定", "法律法规"]),
        TagRule(tag: "监管处罚", aliases: ["处罚", "罚单", "监管", "违规"], keywords: ["处罚", "罚单", "证监会", "银保监", "监管", "违规", "没收", "违法所得"]),
        TagRule(tag: "聊天记录", aliases: ["聊天", "微信", "群聊", "私聊"], keywords: ["聊天", "微信", "iMessage", "Telegram", "群聊", "私聊"]),
        TagRule(tag: "购物", aliases: ["电商", "商品", "购买", "下单"], keywords: ["购物", "商品", "购买", "下单", "淘宝", "京东", "拼多多", "amazon"]),
        TagRule(tag: "优惠促销", aliases: ["优惠", "折扣", "促销", "券", "返现"], keywords: ["优惠", "折扣", "促销", "券", "返现", "立减"]),
        TagRule(tag: "美食", aliases: ["餐饮", "外卖", "菜单", "菜品", "奶茶", "咖啡"], keywords: ["美食", "外卖", "菜单", "菜品", "奶茶", "咖啡", "饿了么", "美团"]),
        TagRule(tag: "餐厅", aliases: ["探店", "饭店", "餐馆"], keywords: ["餐厅", "探店", "饭店", "餐馆"]),
        TagRule(tag: "酒店住宿", aliases: ["酒店", "住宿", "民宿", "入住", "房型"], keywords: ["酒店", "住宿", "民宿", "入住", "房型"]),
        TagRule(tag: "旅行", aliases: ["旅游", "行程", "攻略"], keywords: ["旅行", "旅游", "行程", "攻略"]),
        TagRule(tag: "景点", aliases: ["景区", "公园", "博物馆"], keywords: ["景点", "景区", "公园", "博物馆"]),
        TagRule(tag: "地址导航", aliases: ["地点", "地址", "导航", "地图", "位置", "路线"], keywords: ["地址", "导航", "地图", "位置", "路线"]),
        TagRule(tag: "科技数码", aliases: ["科技", "数码", "电脑", "手机"], keywords: ["科技", "数码", "电脑", "手机", "MacBook", "iPhone", "iPad"]),
        TagRule(tag: "汽车", aliases: ["车", "车辆", "新能源车"], keywords: ["汽车", "车辆", "新能源车", "特斯拉", "Tesla"]),
        TagRule(tag: "房产", aliases: ["买房", "租房", "楼盘"], keywords: ["房产", "买房", "租房", "楼盘", "房贷"]),
        TagRule(tag: "金融投资", aliases: ["金融", "投资", "证券", "银行", "股票", "基金", "持仓", "行情"], keywords: ["金融", "投资", "证券", "银行", "股票", "基金", "持仓", "行情", "¥", "￥"]),
        TagRule(tag: "加密货币", aliases: ["crypto", "bitcoin", "ethereum"], keywords: ["crypto", "bitcoin", "ethereum", "BTC", "ETH", "加密货币"]),
        TagRule(tag: "税务", aliases: ["税", "报税", "退税"], keywords: ["税务", "报税", "退税", "税率"]),
        TagRule(tag: "保险", aliases: ["保单", "理赔"], keywords: ["保险", "保单", "理赔"]),
        TagRule(tag: "医疗健康", aliases: ["健康", "医疗", "医院", "药品", "体检"], keywords: ["健康", "医疗", "医院", "体检", "药", "药品"]),
        TagRule(tag: "教育学习", aliases: ["课程", "学习", "作业", "考试", "论文", "讲义", "教程"], keywords: ["课程", "作业", "考试", "论文", "学习", "讲义", "教程", "lecture", "homework", "canvas"]),
        TagRule(tag: "职场工作", aliases: ["工作", "会议", "项目", "需求", "方案", "客户", "同事"], keywords: ["工作", "会议", "项目", "需求", "方案", "客户", "同事", "邮件"]),
        TagRule(tag: "法律", aliases: ["诉讼", "合同", "法务"], keywords: ["法律", "诉讼", "合同", "法务"]),
        TagRule(tag: "娱乐", aliases: ["演出", "综艺"], keywords: ["娱乐", "演出", "综艺"]),
        TagRule(tag: "影视音乐", aliases: ["电影", "音乐", "剧集", "视频", "直播", "字幕总结"], keywords: ["电影", "音乐", "剧集", "视频", "直播", "字幕", "youtube", "bilibili", "b站"]),
        TagRule(tag: "游戏", aliases: ["手游", "主机"], keywords: ["游戏", "手游", "主机", "Steam"]),
        TagRule(tag: "体育", aliases: ["运动", "比赛"], keywords: ["体育", "运动", "比赛", "NBA", "足球", "篮球"]),
        TagRule(tag: "时尚穿搭", aliases: ["穿搭", "服饰"], keywords: ["时尚", "穿搭", "服饰", "衣服", "鞋"]),
        TagRule(tag: "家居生活", aliases: ["家居", "生活", "家具"], keywords: ["家居", "家具", "生活", "收纳"]),
        TagRule(tag: "宠物", aliases: ["猫", "狗"], keywords: ["宠物", "猫", "狗"]),
        TagRule(tag: "出行交通", aliases: ["机票", "火车票", "地铁", "机场", "车站", "航班"], keywords: ["机票", "火车票", "地铁", "机场", "车站", "航班", "交通"]),
        TagRule(tag: "航空里程", aliases: ["里程", "航司", "航空积分"], keywords: ["里程", "航司", "航空", "积分"]),
        TagRule(tag: "酒店会员", aliases: ["酒店积分", "IHG", "Marriott", "Hilton"], keywords: ["酒店会员", "酒店积分", "IHG", "Marriott", "Hilton"]),
        TagRule(tag: "信用卡", aliases: ["刷卡", "年费", "信用卡积分"], keywords: ["信用卡", "刷卡", "年费", "积分"]),
        TagRule(tag: "订单票据", aliases: ["订单", "快递", "物流", "包裹", "取件", "票据", "账单", "小票", "收据", "发票", "凭证", "报销"], keywords: ["订单", "快递", "物流", "包裹", "取件码", "发票", "小票", "收据", "报销", "凭证", "账单"]),
        TagRule(tag: "日程提醒", aliases: ["日程", "日历", "预约", "活动", "时间安排"], keywords: ["日程", "日历", "预约", "活动", "时间安排"]),
        TagRule(tag: "待办事项", aliases: ["任务", "待办", "提醒", "todo", "deadline"], keywords: ["待办", "提醒", "截止", "deadline", "todo"]),
        TagRule(tag: "截图备忘", aliases: ["图片", "截图", "照片", "相册"], keywords: ["截图", "图片", "照片", "相册"]),
        TagRule(tag: "知识收藏", aliases: ["文件", "笔记", "知识", "收藏", "资料", "教程", "PDF", "文档", "表格", "幻灯片", "灵感"], keywords: ["笔记", "知识", "收藏", "资料", "教程", "pdf", "文档", "文件", "表格", "幻灯片", "灵感", "想法", "idea"])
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
