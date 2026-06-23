# MemClip 强化方向 TODO

> 这三个方向是简历竞争力最直接的加分项，按优先级排列。每项都附有具体的实现路径，不是方向性描述。

---

## 1. 向量检索（Upgrade Retrieval to Vector Search）

**目标**：把当前的 FTS5 关键词检索升级为语义向量检索，让用户能用自然语言找到记忆（"上周存的那个关于 M4 芯片性能的东西"），而不只是精确关键词匹配。

**为什么重要**：这是从"功能可用"到"AI 产品"最核心的跨越。面试官一看就知道你理解 RAG 的检索侧。

### 实现路径

- [ ] **选型**：优先用 Apple `FoundationModels` 的 embedding 接口（本地，隐私友好）；备选 OpenAI `text-embedding-3-small` API。
  - 本地方案：`FoundationModels.EmbeddingSession`（iOS 18+，需真机）
  - 远端方案：`/v1/embeddings` 端点，存向量到 SQLite（BLOB 列）

- [ ] **SQLite 向量存储**：在 `MemorySQLiteStore` 增加 `embedding BLOB` 列，存 Float32 数组（序列化为 Data）。
  - 迁移：`schemaVersion` 从 2 升到 3，`ALTER TABLE memories ADD COLUMN embedding BLOB`
  - 备选：引入 [sqlite-vec](https://github.com/asg017/sqlite-vec) 扩展（需要处理 iOS 静态链接）

- [ ] **索引时机**：在 `AIEnrichmentService.applying(_:to:)` 完成后，异步对 `title + summary + tags` 拼接文本生成 embedding，写回 SQLite。

- [ ] **检索时机**：在 `MemorySQLiteStore.searchItemIDs` 中，对查询文本生成 embedding，做余弦相似度排序，FTS5 和向量结果做 RRF（Reciprocal Rank Fusion）融合。

- [ ] **Collection Q&A 升级**：Q&A 检索从"同 collection 的所有 item"改为"向量最近邻 top-k item"，context 更精准。

**验收标准**：搜"价格对比"能找到标题叫"MacBook Pro M4 规格整理"的记忆；搜"上海吃饭"能找到标签含"餐厅"的记忆。

---

## 2. Provider Evaluation 机制（比较不同 AI 后端的抽取质量）

**目标**：在 App 内或开发阶段，能对同一条记忆用不同 provider 跑抽取，并排比较输出质量。

**为什么重要**：这说明你不只是调 API，而是像 AI 工程师一样思考 prompt 和模型选型。面试时可以直接展示"我测了 GPT-4o vs Gemini 1.5 Flash 在截图理解上的差异"。

### 实现路径

- [ ] **开发者隐藏入口**：在设置页加一个长按 10 次触发的隐藏入口（或 `#if DEBUG` 专属菜单）。

- [ ] **EvalRunner**：新建 `Services/EvalRunner.swift`，接收一个 `MemoryItem`，对所有已配置的 provider 并发跑 `AIEnrichmentService.enrich()`，收集各自的 `AIEnrichmentPayload`。

- [ ] **EvalResultView**：SwiftUI sheet，左右滑动对比两个 provider 的输出：
  - 对比维度：title 长度/具体度、summary 是否有幻觉、tags 精准度、entities 数量
  - 可选：加一个"哪个更好"的手动打分按钮，结果写入本地 eval log

- [ ] **Eval Log**：把每次 eval 结果（item id、provider、payload、打分、时间戳）append 到 `eval_log.jsonl`，可以导出分析。

- [ ] **（进阶）Prompt 版本控制**：给 `MemoryCardPrompt.developerInstructions` 加版本号，eval log 里记录 prompt 版本，便于追踪 prompt 迭代效果。

**验收标准**：对同一张截图，能在 App 内看到 OpenAI 和 Gemini 各自生成的卡片，能手动标注哪个更好，log 文件可导出。

---

## 3. GitHub README 优化（已完成初版）

**目标**：让 GitHub 主页成为简历的延伸——访问者（HR、工程师）30 秒内能看懂这个项目的技术含量。

- [x] 写 AI Pipeline 架构图（ASCII 流程图 + 分层说明）
- [x] 写各阶段技术决策说明（为什么用 FTS5、为什么 actor、为什么 App Group）
- [ ] 录一个 30 秒 GIF/视频：截图分享 → MemClip 打开 → AI 卡片生成完成（放在 README 顶部）
- [ ] 加 Screenshots 区块：展示记忆列表、详情卡片、Q&A 界面的截图
- [ ] 加 "Design Decisions" 小节：解释为什么选择本地 SQLite 而不是 CoreData，为什么 Share Extension 不做处理直接透传

---

## 其他潜在方向（暂不排期）

- **Siri / 语音快记**：`AppIntents` 扩展支持语音输入，结构化转写 + AI 整理成待办/日程
- **Weibo 专项解析**：针对 `m.weibo.cn/status/<id>` 尝试移动端 JSON API，解决 visitor redirect 问题（见 docs/ios-memclip-todo.md 的 Deferred URL Content Extraction Plan）
- **iCloud Drive 同步启用**：购入 Apple Developer Program 后，去掉 `isICloudDriveSyncEnabled = false` flag，做多设备冲突测试
- **TestFlight 内测**：邀请小范围用户，收集真实使用数据，用 eval log 发现 AI 抽取的高频失败场景
