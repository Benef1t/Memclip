# 语音快记（Voice Memo）功能规划

> 状态：规划定稿，待实现。本文档由一次 grilling 设计访谈整理而来，记录所有已拍板的设计决策与理由。
> 定位：App 内主动新建入口，面向**快速记灵感**——不是会议纪要，因此抽取逻辑与现有截图/网页 pipeline 完全独立。

---

## 核心数据流

```
新建菜单「语音」
      │
      ▼
全屏录制 sheet（计时 + 波形 + 本地实时转写预览 + 停止/取消）
      │  停止瞬间
      ▼
即时落地占位：本地预览文字 + 原始 m4a → 创建 MemoryItem（状态=处理中）→ 用户立即可走
      │  后台
      ▼
OpenAI /v1/audio/transcriptions 云端定稿 → 覆盖 rawText
      │
      ▼
独立语音 enrichment（默认只清洗不扩写）→ title/summary/structuredMarkdown/tags → 状态=完成
      │  失败（离线 / 无 key / 超时）
      ▼
状态=待重试，保留本地预览版占位 + 重试按钮；原始音频永不丢
```

---

## 决策清单

### 1. STT 路径 —— 方案 C：本地实时预览 + 云端定稿
- 录制时用本地 `SFSpeechRecognizer` 做**实时预览**，仅供用户边说边看，**不作最终数据**。
- 停止后**无条件上传 OpenAI 云端定稿**，以云端结果为准。

### 2. STT 服务 —— 固定 OpenAI
- 固定走 OpenAI `/v1/audio/transcriptions`（Whisper / gpt-4o-transcribe）。
- 与文本 enrichment 选的 provider（OpenAI/Gemini/Apple/Custom）**解耦**，不随其切换。

### 3. API Key —— 复用 OpenAI provider 的 key
- 优先复用 `AIProviderSettings` 中 OpenAI 栏已存的 key。
- 缺失时在设置页语音区块单独提供一个「语音转写 API Key」输入框兜底。

### 4. 原始音频存储
- 录制格式 **`.m4a`（AAC）**，单声道，约 0.5MB/分钟。
- 作为新的 `MemorySourceKind.voice` 类型 `CaptureAttachment`，接入现有附件目录体系（`MemClipStoragePaths.attachmentDirectory(for: itemID)`）。
- **永久保留**，随该 memory 一起删除，不做自动清理（原音频是整理版丢信息时的兜底证据）。
- CloudKit 同步：单条上限 **50MB**。超限的录音只同步转写文本，原音频留本机，卡片标注「原音频仅在本机」。

### 5. 抽取逻辑 —— 独立一套
- 不复用截图/网页的通用 prompt，**单独建语音专属 prompt**。
- **默认只清洗不扩写**（去口水词、纠识别错误、结构化）。
- 输出结构：
  - `title`
  - `summary`
  - `structuredMarkdown`：固定两段
    - `## 核心想法`（用户原意）
    - `## 可延伸方向`（AI 的补充发挥，视觉上与原意分开）
  - `tags`：模型自由生成
- 接到 `MemClipProcessingPipeline` 的 extraction 层，与 OCR、网页抽取并列（前置多一步「音频 → 文字」）。

### 6. tags —— 完全自由
- 不绑 `MemoryTagTaxonomy` 固定词表。
- 背景：现有标签筛选体系将来整体让位给向量搜索（见 TODO #1）。**语音功能不阻塞在向量搜索上**——先按自由 tags 存着、暂不做标签筛选，等向量检索做好后由语义搜索覆盖。

### 7. 入口与录制 UI
- 入口：列表页新建菜单里加一项「语音」。
- 录制界面：全屏 sheet，含计时、波形、本地实时转写预览、停止、取消。
- **录完即走、零确认**：停止后直接后台处理，不打断用户、不出确认页。

### 8. 失败与时序 —— 即时落地占位 + 后台定稿 + 可重试
- 停止瞬间**立刻**用本地预览文字 + m4a 创建 memory，状态「处理中」，用户立即看到卡片可离开。
- 后台：OpenAI 定稿 → 覆盖 `rawText` → 跑独立 enrichment → 状态「完成」。
- 失败（离线 / 无 key / 超时）→ 状态「待重试」，保留本地预览版作占位内容，卡片给「重试」按钮（联网后手动或自动重试）。
- **原始音频始终在，永不丢数据。**
- 需求：给 `MemoryItem` 增加**处理状态字段**（处理中 / 完成 / 待重试），列表与 detail 均展示。

### 9. detail 页布局与事后编辑
- **整理版置顶**：title / summary / `## 核心想法` / `## 可延伸方向` / tags。
- 下方**折叠区**：转写原文（可编辑）+ 音频播放器。
- 用户改完原文后**不自动重跑**，提供「根据修改重新整理」按钮手动触发；重跑时音频不动，仅重新 enrich（避免无谓 API 消耗 / 覆盖用户已认可的整理版）。

### 10. 录音时长 —— 10 分钟软上限
- 录制 sheet 计时到 10 分钟自动停并保存。
- 目的：从源头避开 **OpenAI 转写端点 25MB 单文件上限**（m4a ≈ 0.5MB/分钟，25MB ≈ 50 分钟，10 分钟远在安全区），并防止误触长录音吃满存储。
- 真有长录音需求时，未来再考虑「超 25MB 分片转写再拼接」方案。

### 11. 服务结构 —— 两步走
- **第一步**：照 `SpeechQuestionInputService` 复制一个独立 `VoiceMemoCaptureService` 快速跑通整个新功能，**不碰 Q&A 路径、零回归风险**。
- **第二步**：功能稳定后，把两者公共的「录音 + 实时转写 + 音频文件管理」逻辑抽成底层 `AudioCaptureService`（对应仓库既有的 `actor` / 关注点分离风格），Q&A 与语音快记各自接不同后处理。
- 原则：先交付、后收敛。

---

## 待实现时确认的小项

- **权限**：麦克风 + 语音识别权限，直接复用 `SpeechQuestionInputService` 已有的请求/降级处理。
- **状态字段同步**：处理状态字段是否纳入 CloudKit 同步（跨设备看到「处理中/待重试」是否有意义）。
- **旧机型稳定性**：10 分钟连续本地实时识别在旧机型上的稳定性（仅影响预览，非致命，必要时缩短预览或分段刷新）。

---

## 涉及改动的主要文件（预估）

| 模块 | 改动 |
|---|---|
| `Models/MemClipModels.swift` | `MemorySourceKind` 加 `.voice`；`MemoryItem` 加处理状态字段 |
| `Services/VoiceMemoCaptureService.swift` | 新建（第一步复制自 `SpeechQuestionInputService`） |
| `Services/AudioCaptureService.swift` | 新建（第二步抽公共内核） |
| `Services/MemClipProcessingPipeline.swift` | extraction 层增加「音频 → OpenAI 定稿」分支 + 后台队列/重试 |
| `Services/AIEnrichmentService.swift` | 增加语音专属 prompt 分支（只清洗不扩写、两段式 markdown、自由 tags） |
| `Services/AIProviderSettings.swift` | 语音转写 key 兜底输入项 |
| `Views/`（录制 sheet、detail 页折叠区/播放器/状态、新建菜单入口） | 新建/改动若干 SwiftUI 视图 |
| `Services/MemClipRepository` / `MemorySQLiteStore` / `CloudKitSyncService` | 状态字段持久化；m4a attachment 与 50MB 同步上限处理 |
