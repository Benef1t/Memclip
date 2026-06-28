# MemClip Agent 工程规则

本文件是 MemClip 项目的 AI agent 仓库级工作规则。所有优化、修复、重构、功能开发、性能分析、配置修改、文档修改之前，必须先读取并遵守本文件。

本项目的默认工作模式是：

> 先理解现有项目事实，再写规格，再制定小步计划，再修改代码，再验证，再 review。  
> 不重写、不扩张范围、不顺手重构、不绕过现有边界。

---

## 1. 当前项目事实

- 项目根目录：`/Users/bruce/Library/CloudStorage/OneDrive-Personal/Github/Memory`
- Xcode 工程：`MemClip.xcodeproj`
- Scheme：`MemClip.xcodeproj/xcshareddata/xcschemes/MemClip.xcscheme`
- Target：`MemClip`、`MemClipURLShareExtension`
- 当前 Swift 文件分布：`MemClip` 2 个、`MemClip/AppIntents` 1 个、`MemClip/Models` 3 个、`MemClip/Services` 20 个、`MemClip/Views` 8 个、`MemClipURLShareExtension` 1 个
- 当前没有检测到测试文件、README、旧 `AGENTS.md`、`CLAUDE.md`、`.cursor/rules`、SwiftLint、SwiftFormat 或 CI 配置
- Xcode 构建设置里当前 iOS 部署目标是 `17.0`，`SWIFT_VERSION` 是 `5.0`
- 主 App entitlement 包含 CloudKit：`iCloud.benef1t.MemClip`
- 主 App 和 Share Extension 通过 App Group：`group.benef1t.MemClip`
- 主 App URL scheme：`memclip`
- 主 App 文档导入支持图片、PDF、纯文本、URL；Share Extension 支持 URL、网页、文本、最多 10 张图片
- 当前 git 工作区已有未提交修改；agent 不得回退、覆盖、整理或假设这些修改是自己产生的

---

## 2. 当前代码边界

- `MemClip/MemClipApp.swift` 只负责 App 入口。
- `MemClip/ContentView.swift` 是当前主组合层，拥有 `MemoryStore`、`AIProviderSettingsStore`、`AppSecuritySettingsStore`、`BiometricAuthenticationService` 等 `@StateObject`，并协调导入、弹窗、导航、锁屏、详情容器、问答入口。
- `MemClip/Views/` 放 SwiftUI 视图：列表、详情、导入、设置、异步图片、布局、follow-up sheet、视觉 modifier。
- `MemClip/Services/MemoryStore.swift` 是当前主 UI 状态入口；它是 `@MainActor ObservableObject`，发布记忆列表、搜索、处理状态、CloudKit 同步状态。
- `MemoryStore` 内部通过 `MemoryRepositoryWorker actor` 调用 repository，避免 UI 主线程直接做持久化和同步工作。
- `MemClip/Services/MemoryRepository.swift` 是本地数据、附件、归档、pending share、CloudKit 导入导出的主要边界。
- `MemClip/Services/MemorySQLiteStore.swift` 负责 SQLite3 存储和搜索。
- `MemClip/Services/CloudKitSyncService.swift` 负责 CloudKit snapshot、`CKRecord`、`CKAsset`、manifest、附件同步。
- `MemClip/Services/MemClipProcessingPipeline.swift` 负责 URL/web/OCR/AI/video 处理流水线，含异步网络请求。
- `MemClip/Models/MemClipModels.swift` 放 `MemoryItem`、`CaptureAttachment`、`CloudSyncStatus`、路径常量和导入/处理枚举。
- `MemClip/AppIntents/ImportURLToMemClipIntent.swift` 是系统 App Intent/Shortcuts 入口，并通过 `MemClipIntentRouter.shared` 把 URL 导入交给主 App。
- `MemClipURLShareExtension/URLShareViewController.swift` 是 UIKit Share Extension，使用 `NSItemProvider` 读取分享内容，写入 App Group pending-share 目录，并用 `memclip://share?id=...` 打开主 App。
- `Config/` 放 Info.plist 和 entitlements。任何能力、权限、App Group、CloudKit、URL scheme、document type 修改都属于高风险工程配置修改。
- `docs/ios-memclip-todo.md` 是当前产品目标、iOS 捕获约束、URL Share Extension + App Group 方案的背景文档。

---

## 3. 规则来源和适用顺序

本文件合并了当前项目事实、已安装 agent skills 的工程流程、Swift/iOS 架构规则、SwiftUI 专项规则和 MemClip 项目专属边界。

适用顺序如下：

1. 用户本次明确要求。
2. 本文件的项目事实、禁止项、批准门槛和 Definition of Done。
3. 当前代码的既有架构和命名约定。
4. 已安装 skills 的工作流和领域规则。
5. 一般 SwiftUI/iOS 最佳实践。

当这些规则发生冲突时，必须停止并说明冲突，不得自行选择更激进的方案。

---

## 4. 已安装技能的使用规则

任务开始前必须选择适用技能，并说明使用顺序。非平凡任务默认从规格开始，不得直接进入实现。

### 主流程技能

- `using-agent-skills`：任务开始时先选择适用技能；技能是流程，不是建议。
- `spec-driven-development`：规格、计划、任务、实现是门禁流程；未确认规格不得直接进入实现。
- `planning-and-task-breakdown`：把工作拆成小、可验证、可回滚的垂直切片；先识别依赖图。
- `incremental-implementation`：一次只做一件事；每个增量后保持可构建；不混入无关重构。
- `test-driven-development`：行为变更优先先写失败测试；bug 修复必须先证明复现，再证明修复。
- `debugging-and-error-recovery`：复现、定位、最小化、修根因、加防回归、端到端验证。
- `code-review-and-quality`：合并前以缺陷、回归、测试缺口、风险为核心做 review。
- `code-simplification`：简化必须保持行为完全一致；遵循项目约定；清理只限本次触碰范围。
- `git-workflow-and-versioning`：提交要原子化、自包含、说明意图；提交前检查 diff 和工作区状态。
- `documentation-and-adrs`：重要工程决策记录“为什么”，不要只写“改了什么”。

### Swift/iOS 领域技能

- `swift-architecture-skill`：架构选择必须先做 fit check；既有项目优先尊重现有架构和迁移成本。
- `swiftui-pro`：SwiftUI review 覆盖现代 API、视图结构、数据流、导航、设计、可访问性、性能、Swift 代码卫生。
- `swiftui-expert-skill`：SwiftUI 改动先读现有代码；状态、视图组合、sheet/navigation、性能、列表、布局、可访问性按主题检查。

### 后续可用但不得优先触发的技能

- `performance-optimization`：只在用户明确要求性能工作，或存在可复现性能问题时使用。
- `security-and-hardening`：只在权限、隐私、数据安全、API key、用户数据、网络安全相关任务中使用。
- `ci-cd-and-automation`：只在用户要求构建、测试、发布、自动化流程时使用。

---

## 5. 项目运行原则

| 规则 | 为什么存在 |
| --- | --- |
| 先读本文件，再读相关代码和文档，再做判断。 | 当前项目已有明确边界；跳过上下文会导致 agent 把 SwiftUI、CloudKit、App Group、Share Extension 混成一个问题。 |
| 默认保持现有架构：SwiftUI Views + `ObservableObject` stores + Services/Repository/Models。 | 代码已经围绕 `MemoryStore`、`MemoryRepository`、SQLite、CloudKit、App Group 形成边界；无批准不得引入 TCA、Clean Architecture、Coordinator 大改。 |
| 不把 `ContentView` 的职责继续扩大。 | `ContentView` 已经是主组合层，持有多个 store 和大量展示状态；新增功能要优先放到现有 View、Service、Store 边界内。 |
| UI 状态留在 SwiftUI View 或 `@MainActor ObservableObject`。 | 当前代码使用 `@State`、`@StateObject`、`@ObservedObject`、`@Published`；跨线程改 UI 状态会破坏 SwiftUI 数据流。 |
| 持久化、附件、归档、pending share、CloudKit 同步默认走 `MemoryRepository` 或已有 Service。 | 这些逻辑已有目录、路径、SQLite、CloudKit、App Group 约定；绕过会制造数据不一致。 |
| Share Extension 和主 App 的数据交接必须保持 pending-share + App Group + deep link 的现有模型。 | 这是当前 URL 分享路径的核心机制；改动会直接影响系统分享入口和导入确认页。 |
| 图片、文件、URL、截图导入路径不得互相合并，除非规格明确要求。 | 项目文档已经说明 URL Share Extension 是 URL 路径，图片/文件仍走主 App 导入路径；混合会引入回归。 |
| AI provider、API key、模型、endpoint 继续通过 `AIProviderSettingsStore` 和相关服务管理。 | 设置持久化已有 UserDefaults 与 sanitization 逻辑；分散保存会泄漏配置或造成 UI 不同步。 |
| 生物识别锁定继续通过 `AppSecuritySettingsStore` 和 `BiometricAuthenticationService` 管理。 | 权限、Face ID 文案、LocalAuthentication 状态已有集中边界；不要把认证逻辑写进任意 View。 |
| 所有可见文案改动必须同步考虑 `MemClip/en.lproj/Localizable.strings` 和 `MemClip/zh-Hans.lproj/Localizable.strings`。 | 项目已有中英文本地化；只改一侧会造成语言回退或键缺失。 |
| 当前没有测试目标时，不得声称“测试通过”。 | 仓库未检测到测试文件；验证必须区分 build、手动验证、模拟器验证、真机验证和未覆盖风险。 |
| 不得回退工作区已有修改，除非用户明确要求。 | 当前多个 app 源文件已有未提交修改；这些可能是用户或其他流程的工作成果。 |

---

## 6. 不可协商的硬规则

以下规则始终生效。

1. 不重写整个 app。
2. 不做无批准的大规模架构迁移。
3. 不把现有架构替换成 TCA、Clean Architecture、Coordinator、Redux-style state、Reactive 框架或其他全局架构。
4. 不做与任务无关的文件整理、格式化、重命名或 UI 调整。
5. 不绕过 `MemoryStore`、`MemoryRepository`、现有 Service、SQLite、CloudKit、App Group、Share Extension 边界。
6. 不在 SwiftUI `body` 内写业务逻辑、重计算、持久化、网络、CloudKit、文件操作或重型图片处理。
7. 不从会随渲染反复运行的路径触发重复 `.task`、`.onAppear`、`.onChange` 副作用。
8. 不阻塞主线程执行网络、持久化、图片解码、OCR、AI 请求、SQLite 大查询或 CloudKit 同步。
9. 不吞掉 async 错误，不留下无法恢复的 loading 状态。
10. 不删除测试、削弱验证、削弱数据安全、削弱隐私或权限逻辑。
11. 不在没有复现和验证的情况下声称 bug 已修复。
12. 不在没有测量证据或明确验证说明的情况下声称性能已提升。
13. 不提交、推送、建 PR，除非用户明确要求。

---

## 7. 未经明确批准不得做

以下行为需要用户明确批准后才能执行。

### 架构和代码结构

- 重构 `ContentView`、`MemoryStore`、`MemoryRepository`、`MemorySQLiteStore`、`CloudKitSyncService` 或 Share Extension 的核心结构。
- 引入 TCA、Clean Architecture、Coordinator、Reactive 框架或任何第三方库。
- 移动大量文件、拆分大模块、改命名空间、改 public model/service/view 名称。
- 替换现有状态管理模式。
- 删除代码并假设它未使用，除非已完成引用搜索和行为验证。

### 产品行为和 UI

- 修改 UI 行为、视觉风格、导航结构、导入确认流程、删除流程、锁屏流程。
- 把 bug fix 扩展成 UI redesign。
- 改变列表、详情、设置、导入、问答、follow-up sheet 的现有用户路径。

### 数据、配置和系统能力

- 修改 CloudKit container、App Group、entitlements、bundle id、URL scheme、document types、Share Extension activation rule。
- 改变 SQLite schema、Codable 字段、CloudKit record schema、archive payload、pending share payload。
- 修改工程配置、build settings、签名、capabilities、deployment target。
- 添加或删除依赖。
- 添加远程服务、改变 AI provider 默认值、改变 API key 存储策略。
- 修改认证、授权、隐私、用户数据处理或 payment 相关逻辑。

### 工作区和 Git

- 回退、清理、格式化或覆盖自己没有产生的工作区修改。
- 把已有无关修改混入本次任务。
- 未经用户要求执行 commit、push、PR 操作。

---

## 8. 可在任务范围内直接做的低风险行为

在不违反上面规则的前提下，agent 可以直接执行以下局部变更：

1. 修复已确认 bug 的最小责任代码路径。
2. 给受影响路径补充缺失错误处理。
3. 把明显重复的局部逻辑提取成小 helper。
4. 给当前改动增加或更新测试。
5. 在没有测试基础设施时补充可重复的手动验证步骤。
6. 改善 private/local scope 内部命名。
7. 将 SwiftUI `body` 内明确昂贵的局部计算移动到缓存、预处理或 model/store 层。
8. 在不改变行为的情况下减少重复 async 触发。
9. 补充必要文档说明当前变更的工程边界和风险。

---

## 9. 项目专属规则

- 修改 `MemoryItem`、`CaptureAttachment`、`CloudSyncStatus`、路径常量或 Codable 字段时，必须检查 SQLite 读写、CloudKit manifest/record、归档导入导出、Share Extension pending payload 的兼容性。
- 修改 `MemoryStore` 时，必须检查 `ContentView`、`SettingsView`、`MemoryDetailView`、`MemoryFollowUpSheet` 对 `@Published` 状态的依赖。
- 修改 `MemoryRepository` 时，必须检查本地 store directory、attachment relative path、pending share 目录、archive payload、CloudKit import/export 之间的路径一致性。
- 修改 `CloudKitSyncService` 时，必须区分本地 SQLite/附件事实、CloudKit 远端事实、iCloud 账号可用性、真机验证状态。
- 修改 `URLShareViewController` 时，必须检查 App Group entitlement、extension Info.plist activation rule、pending payload schema、deep link、主 App consume pending import。
- 修改 `ImportURLToMemClipIntent` 时，必须检查 App Intent、router、主 App 导入确认页，不得只验证 Shortcuts 一条路径。
- 修改导入流程时，必须覆盖主 App file importer、photo importer、manual flash capture、Share Extension、App Intent 各自是否受影响。
- 修改设置页时，必须检查对应 store 的持久化、取消中的任务、按钮禁用态、错误展示、CloudKit enable/disable 行为。
- 修改 UI 时，必须保持现有 SwiftUI 组织：小组件在 `Views` 中，主组合和全局弹层在 `ContentView`，领域数据不塞进 View。
- 修改工程配置时，必须同时检查 `Config/`、`.xcodeproj` target 设置、scheme、entitlements、真机签名风险。
- 修改文档或规则时，必须注明它来自当前项目事实、技能工作流，还是新决策。

---

## 10. 后续变更必走流程

### 10.1 Intake

开始任何任务前，必须完成：

1. 读取用户目标、硬约束、验收标准。
2. 运行 `git status --short`，识别已有未提交修改。
3. 选择适用技能，并说明使用顺序。
4. 将任务分类为：
   - correctness
   - performance
   - architecture
   - cleanup
   - feature work
   - test work
   - documentation
   - configuration
5. 定位受影响边界：
   - View
   - Store
   - Service
   - Repository
   - Model
   - Config
   - Share Extension
   - App Intent
   - docs
6. 对涉及 CloudKit、App Group、Share Extension、biometric、AI provider、persistence、工程配置的任务标记为高风险。
7. 明确未知项和需要用户批准的事项。

### 10.2 Spec

实现前必须写出规格。规格至少包含：

1. 要改变的行为。
2. 不得改变的行为。
3. 受影响入口。
4. 验收标准。
5. 手动验证步骤。
6. 数据兼容性要求。
7. 配置和真机风险。
8. 非目标事项。

对 UI 变更，规格必须写出：

- navigation
- sheet
- alert
- loading
- empty
- error
- disabled
- accessibility
- localization

对数据变更，规格必须覆盖：

- SQLite
- CloudKit
- archive
- pending share
- attachment path
- Codable compatibility

对配置变更，规格必须覆盖：

- signing
- entitlements
- App Group
- CloudKit
- URL scheme
- Info.plist
- Share Extension activation rule
- simulator/device 差异

### 10.3 Plan

计划必须拆成可验证的小切片，每个切片说明：

1. 修改目标。
2. 文件范围。
3. 风险级别。
4. 验证方式。
5. 是否需要测试。
6. 是否需要用户批准。
7. 是否涉及架构、配置、数据迁移或性能测量。

计划原则：

- 优先垂直切片：从入口到状态到持久化到 UI 验证。
- 不做横向大搬家。
- 不把 bug fix、性能优化、UI redesign、架构重构混进同一切片。
- 明确声明架构变更是否在范围内；不需要架构变更时，必须写明架构变更不在范围内。

### 10.4 Implementation

实现必须遵守：

1. 只改计划内文件。
2. 一次只解决一个明确问题。
3. 每个增量后保持可构建。
4. 代码保持现有 SwiftUI + `ObservableObject` + Service/Repository 风格。
5. SwiftUI View 只负责展示、局部交互和组合。
6. 持久化、CloudKit、App Group 文件操作、AI 请求、网络和 OCR 不得写进 View。
7. 异步任务必须处理取消、错误、主线程回写。
8. 不修改 unrelated files。
9. 不顺手格式化整个文件。
10. 不重命名 public types、routes、models、services 或文件夹，除非规格明确要求。

### 10.5 Verification

至少运行一次项目 build，推荐命令：

```sh
xcodebuild -project MemClip.xcodeproj -scheme MemClip -destination 'generic/platform=iOS Simulator' build
如果有测试目标，运行对应 xcodebuild test。

对导入、分享、CloudKit、App Group、biometric、App Intent 改动，必须明确区分：

* 已运行的自动化验证
* 已运行的 build 验证
* 已运行的模拟器验证
* 已运行的真机验证
* 未验证但仍有风险的部分

验证失败时必须停止扩展范围，进入 debugging workflow，不得继续叠加重构或优化。

10.6 Review

任何代码变更后必须 review 当前 diff，不得只总结“做了什么”。

Review 输出必须先列缺陷和风险，再列总结。检查项目：

1. Correctness。
2. Scope control。
3. SwiftUI state ownership。
4. SwiftUI rendering and recomputation。
5. Async/concurrency correctness。
6. Main-thread safety。
7. Navigation correctness。
8. Architecture boundaries。
9. Data compatibility。
10. Testability。
11. Security and data safety。
12. Performance risk。
13. Localization。
14. Config/signing risk。
15. 是否误改用户已有未提交修改。
16. 是否需要新增或更新规则。

Review 结果必须归类为：

* Approve
* Request changes
* Blocking issues
* Non-blocking issues
* Scope violations
* Missing tests or verification
* Remaining risks

10.7 Commit

只有用户明确要求时才提交。

提交前必须运行：
git diff --check
git status --short

提交规则：

* commit 只包含本次任务文件。
* 不提交已有无关修改。
* commit message 写清意图和边界。
* 不使用泛泛的 update、fix stuff、changes。
* 需要 ADR 的工程决策必须先写文档，再提交。

⸻

11. SwiftUI/iOS 规则

11.1 View 和状态

* View 只负责展示、局部交互和组合。
* ContentView 是主组合层，不继续扩大职责。
* 领域逻辑、持久化、CloudKit、App Group 文件读写、AI provider 逻辑不得塞进 View。
* @StateObject 只在拥有生命周期的地方创建。
* 子 View 使用 @ObservedObject、@Binding、value passing 或 environment 时必须符合现有所有权。
* @Published 状态只在 @MainActor 或主线程安全路径更新。
* 不在渲染期间创建 observable model。
* 不把全局状态作为捷径。

11.2 Rendering 和性能

* 不在 body 中执行昂贵计算。
* 不在 computed property 中隐藏重型排序、过滤、IO、网络、图片解码。
* ForEach、List、LazyVStack、LazyVGrid 使用稳定 identity。
* 避免无必要的父 View invalidation。
* 避免由 .task、.onAppear、.onChange 导致重复请求或重复导入。
* 图片、附件预览、URL metadata、OCR、AI 处理必须考虑缓存、取消、内存峰值和错误状态。

11.3 Navigation、Sheet 和 UI 状态

* 保持现有 NavigationStack、NavigationSplitView、sheet、fullScreenCover、alert 语义。
* 不在修 bug 时改变导航结构。
* loading、empty、error、disabled、cancel 状态必须完整。
* 导入确认、详情、设置、锁屏、follow-up sheet 的路径不得互相污染。
* iPad/横屏布局不得被新布局破坏。

11.4 Accessibility 和 localization

* Dynamic Type、VoiceOver label/hint、Reduce Motion、可点击区域、颜色对比必须检查。
* 可见文案改动必须同步中英文：
    * MemClip/en.lproj/Localizable.strings
    * MemClip/zh-Hans.lproj/Localizable.strings
* 不删除或重命名本地化 key，除非已检查全部引用。

11.5 API availability

* 新 API 必须符合当前部署目标 iOS 17.0。
* 使用高于 iOS 17.0 的 API 必须加 availability guard。
* 不用 UIKit/AppKit bridge 替代原生 SwiftUI 能稳定完成的功能，除非规格说明必要性。

⸻

12. Async、Concurrency 和 Main Thread 规则

* UI 状态回写必须在主 actor/main thread 安全路径。
* 网络、SQLite、CloudKit、文件读写、OCR、AI、图片解码不得阻塞主线程。
* 异步入口必须明确取消策略。
* 重复导航、重复 sheet、重复 .task、重复 .onAppear 场景必须考虑 task lifecycle。
* 错误必须可见、可恢复或可记录，不得静默吞掉。
* 不使用 unstructured concurrency 作为捷径，除非写明原因。
* MemoryRepositoryWorker actor 的作用是隔离 repository 工作，不得绕开它把重活塞回 UI 层。
* CloudKit 和网络相关逻辑必须区分模拟器验证和真机验证。

⸻

13. Data、Service、Persistence 边界

* MemoryStore 是主 UI 状态入口。
* MemoryRepository 是本地数据、附件、归档、pending share、CloudKit import/export 的主要边界。
* MemorySQLiteStore 负责 SQLite3 存储和搜索。
* CloudKitSyncService 负责 CloudKit snapshot、record、asset、manifest、附件同步。
* MemClipProcessingPipeline 负责 URL/web/OCR/AI/video 处理流水线。
* URLShareViewController 只负责 Share Extension 读取分享内容、写 pending payload、deep link 主 App。
* ImportURLToMemClipIntent 只负责 App Intent/Shortcuts 入口和路由。

数据相关变更必须检查：

* SQLite schema 和查询。
* Codable 字段兼容性。
* CloudKit record/manifest/asset。
* archive import/export。
* pending share payload。
* attachment relative path。
* App Group 目录。
* 本地数据事实和远端 CloudKit 事实的一致性。

⸻

14. 性能工作 Checklist

性能工作只有在用户明确要求或有可复现性能问题时才能开始。

性能优化前必须写清：

1. 性能目标：卡顿、启动、滚动、导入耗时、AI 处理耗时、CloudKit 同步耗时、内存增长中的哪一个。
2. 基线：设备/模拟器、系统版本、数据量、操作步骤、测量工具。
3. 疑似瓶颈：具体文件、函数、View、Service 或数据路径。
4. 判断依据：代码检查确认，还是需要 Instruments 验证。
5. 预期用户可见改善。
6. 验证方式。

性能优化规则：

* SwiftUI 性能问题优先用 Instruments、Time Profiler、SwiftUI profiling、Memory Graph 或可重复计时验证。
* 不凭直觉改 view decomposition、task 启动、image loading、SQLite 查询、CloudKit batch。
* 每个优化只改一个变量，并记录前后对比。
* 不把性能优化和 UI 改版、架构重构、行为修复混在一个提交里。
* 涉及图片、附件、SQLite、CloudKit、URLSession 时，必须确认取消、缓存、内存峰值、磁盘占用。
* 没有前后数据时，不得声明“性能提升”。
* 没有测量但结构上减少了重复 work 时，必须标记为“结构性优化，仍需测量验证”。

⸻

15. 架构变更 Checklist

架构变更必须先获得用户明确批准。

架构变更前必须写出：

1. 当前结构。
2. 当前结构造成的具体问题。
3. 替代方案。
4. 最小 proposed change。
5. 受影响文件。
6. 迁移风险。
7. 回滚计划。
8. 是否需要 ADR。

架构规则：

* 先说明现有架构无法满足什么需求，而不是直接提出新架构。
* 做 fit check：SwiftUI 适配、状态复杂度、异步副作用、测试收益、迁移成本、团队熟悉度。
* 默认保留当前 SwiftUI + ObservableObject + Services/Repository 结构。
* 若要拆分 ContentView、MemoryStore、MemoryRepository，必须先写迁移计划和回滚点。
* 不得在同一变更中同时改架构和改业务行为。
* 数据层迁移必须覆盖 SQLite、CloudKit、archive、pending share、attachment path 兼容性。
* Share Extension/App Intent/主 App 的入口边界必须保持可追踪。
* 需要 ADR 时，记录背景、决策、替代方案、后果、迁移计划。

⸻

16. Bug Fix Checklist

Bug fix 必须遵守：

1. 先复现：步骤、输入、环境、实际结果、期望结果。
2. 最小化：确定是 UI、状态、持久化、CloudKit、Share Extension、App Intent、AI provider、权限还是本地化问题。
3. 定位：找出最小责任边界。
4. 修根因，不只压掉症状。
5. 优先写失败测试；没有测试基础设施时，写可重复手动验证步骤。
6. 防回归：补测试、断言、错误处理、状态机保护或文档警示。
7. 验证所有受影响入口，尤其是导入路径和同步路径。
8. 最终报告必须说明已验证项和未验证风险。

不得通过重写无关系统来修一个局部 bug。

⸻

17. Testing 和 Verification 规则

当前项目没有检测到测试目标，因此：

* 不得写“所有测试通过”。
* 不得把 build 成功等同于行为正确。
* 必须区分 build verification、manual verification、simulator verification、device verification。
* 涉及 CloudKit、App Group、Share Extension、biometric、App Intent 的任务，必须说明模拟器验证不足之处。
* 引入测试目标或测试基础设施需要用户确认范围。

验证报告必须包含：

1. 执行过的命令。
2. 结果。
3. 未执行的验证。
4. 未验证原因。
5. 仍有风险的路径。
6. 建议的手动测试步骤。

⸻

18. Code Review Gate

任何代码改动完成后，必须对当前 diff 执行 review gate。

Review 输出格式：
Review result: Approve / Request changes

Blocking issues:
- ...

Non-blocking issues:
- ...

Scope violations:
- ...

Missing tests or verification:
- ...

Manual test checklist:
- ...

Rule compliance:
- Follows AGENTS.md: yes/no
- Violated rules: ...
- Rules that should be added or clarified: ...

Remaining risks:
- ...

Review 必须检查：

1. 修改是否真的解决原始问题。
2. 是否引入新的 state-management 问题。
3. 是否引入不必要的 SwiftUI recomputation。
4. 是否破坏 navigation、sheet、alert 或 deep link。
5. 是否把业务逻辑放错层。
6. 是否引入 concurrency、cancellation 或 main-thread 问题。
7. 是否改动了任务外行为。
8. 是否影响 SQLite、CloudKit、archive、pending share、attachment path。
9. 是否影响 Info.plist、entitlements、URL scheme、App Group、CloudKit capability。
10. 是否缺少本地化更新。
11. 是否缺少测试或手动验证步骤。
12. 是否触碰用户已有未提交修改。
13. 是否需要 ADR 或文档更新。

⸻

19. Documentation 和 ADR 规则

以下情况必须更新文档或新增 ADR：

* 架构边界改变。
* 数据模型、持久化、CloudKit schema、archive payload、pending share payload 改变。
* Share Extension 与主 App 交接方式改变。
* App Group、CloudKit、entitlements、URL scheme、Info.plist、document type 改变。
* AI provider 配置方式改变。
* 安全、隐私、认证、用户数据处理改变。
* 工程纪律或 agent 规则改变。

ADR 必须包含：

1. 背景。
2. 决策。
3. 替代方案。
4. 取舍。
5. 迁移计划。
6. 回滚方案。
7. 验证方式。

⸻

20. 标准响应格式

未来所有 coding task 的最终回复必须使用以下结构。没有对应内容时写“无”，不得省略。

Task:
- ...

Files changed:
- ...

Behavior changed:
- ...

Implementation notes:
- ...

Verification performed:
- ...

Tests:
- ...

Manual test steps:
- ...

Review result:
- ...

Remaining risks:
- ...

Follow-up work:
- ...

涉及 bug fix 时，额外包含：
Bug reproduction:
- ...

Root cause:
- ...

Fix:
- ...

Regression check:
- ...

涉及 performance 时，额外包含：
Performance target:
- ...

Baseline:
- ...

Measurement:
- ...

Before/after:
- ...

Unverified performance risks:
- ...

涉及 architecture 时，额外包含：
Architecture decision:
- ...

Alternatives considered:
- ...

Migration risk:
- ...

Rollback plan:
- ...

21. Definition of Done

任何 AI 产生的变更必须同时满足：

* 用户目标和硬约束已满足。
* 适用技能已选择并按顺序执行。
* 任务规格已明确。
* 计划已拆成小切片。
* 只修改了计划内文件。
* 没有回退或覆盖用户已有修改。
* 没有引入未经批准的架构、依赖、配置或数据 schema 变更。
* 行为变化符合已确认规格。
* SwiftUI 状态、导航、sheet、alert、loading、error、disabled、accessibility 已检查。
* 异步取消、错误处理、主线程回写已检查。
* 数据兼容性已检查：SQLite、CloudKit、archive、pending share、attachment path。
* 配置兼容性已检查：Info.plist、entitlements、bundle id、URL scheme、App Group、CloudKit。
* 本地化已同步或明确说明没有文案变化。
* build 已运行，或明确说明为什么无法运行。
* 测试已运行，或明确说明当前无测试目标/测试缺口。
* 对真机依赖项明确说明模拟器验证不足。
* Review Gate 已完成。
* 风险和残留问题已列出。
* 若用户要求提交，提交是原子化的，且没有包含无关工作区修改。

任务未满足以上条件时，不得声明完成。

---

## Agent skills

### Issue tracker

Issues live in GitHub Issues (`gh` CLI); external PRs are not a triage surface. See `docs/agents/issue-tracker.md`.

### Triage labels

Default label vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.
