# MemClip Todo

## Product Goal

Build MemClip, an iOS AI memory assistant inspired by OPPO XiaoBu Memory: capture information from other apps, understand it with AI, organize it automatically, and make it searchable and answerable later. Product subtitle: 随手存，AI 记.

## Full Feature Backlog

- [ ] One-tap flash save: quickly save content from the current context.
- [ ] Screen content recognition and saving: capture shared text, links, images, screenshots, and documents into memory records.
- [ ] AI summary, extraction, and tags: generate concise summaries, key points, entities, dates, tasks, and smart tags.
- [ ] Smart collections: automatically group related memories by topic, scene, source, or user intent.
- [ ] MemClip search: support keyword, semantic, tag, source, time, and collection search.
- [ ] Collection Q&A: ask questions against one collection and answer from saved memories.
- [ ] MemClip recommendations: surface relevant saved information proactively when useful.
- [ ] Long article and note organization: transform long text/image content into structured notes.
- [ ] Video memory: summarize videos, chapters, transcripts, and useful tables when possible.
- [ ] Voice quick note: record spoken ideas, todos, schedules, and convert them into polished text.
- [ ] Bill memory: capture receipts/orders, classify expenses, detect duplicates, and show monthly trends.
- [ ] Pickup code memory: save pickup codes and surface them while waiting.
- [ ] Structured recognition: detect schedules, todos, contacts, locations, links, prices, and other entities.
- [ ] Cloud sync: sync recognized memories and local attachments through iCloud Drive.

## Phase 1 Scope

- [x] One-tap flash save.
- [x] Screen content recognition and saving.
- [x] AI summary, extraction, and tags.
- [x] Smart collections.
- [x] MemClip search.
- [x] Collection Q&A.

## Phase 1 iOS Capture Strategy

- [x] Main app document import as the primary capture entry.
  - Register supported document types so the system can open MemClip directly from the share sheet.
  - Accept images, screenshots, PDFs, and text files shared from other apps.
  - Copy incoming file URLs into the app store and start the existing recognition pipeline.
- [x] URL share hybrid entry.
  - Use a URL-only Share Extension for share sheet visibility when another app shares a webpage URL.
  - Pass the URL through the App Group pending-share directory and open the main app with `memclip://share?id=...`.
  - Add an App Intent as the official system-facing URL import entry for Shortcuts, Siri, Spotlight, and newer intent surfaces.
- [x] Screenshot import as the main screen-capture workaround.
  - User takes a screenshot, taps Share, and chooses the MemClip app entry.
  - Run OCR on screenshot images before AI summarization.
  - Preserve original screenshot for traceability.
- [x] In-app import for fallback.
  - Manual file picker for screenshots and documents.
  - Manual flash-save form for copied text/links.
- [ ] Future optional shortcuts.
  - Broader App Intents / Shortcuts actions beyond URL import.
  - Siri phrase support for quick note capture.

## URL Share Hybrid Plan

Status: active for URL shares. Image and file shares still use the existing main-app import flows.

Goal: reproduce the Claude/Obsidian-style URL share flow where the app appears in the system share sheet, the user taps it once, iOS opens MemClip, and the shared URL is already available inside the app for confirmation and recognition.

Proposed implementation:

1. Add a URL-only Share Extension so MemClip can appear in the horizontal app row for webpage/URL shares.
2. Configure the extension activation rule for URL-like payloads:
   - `NSExtensionActivationSupportsWebURLWithMaxCount = 1`
   - `NSExtensionActivationSupportsWebPageWithMaxCount = 1`
   - text/plain URL fallback for hosts that share links as text.
3. Use an App Group shared container to pass a small pending-share payload from the extension to the containing app.
4. Use a `memclip://share?id=...` deep link to route the containing app to the pending URL import flow.
5. In the app, show the same confirmation page used by image/file imports before recognition starts.
6. If the user confirms, fetch the source page, summarize it, and preserve original images when the URL is identifiable as Weibo/Xiaohongshu and exposes usable image metadata.
7. If the user cancels, delete the pending-share payload and keep no selected URL/image data.
8. Add an App Intent, such as `ImportURLToMemClipIntent`, as the official system-facing entry and fallback for Shortcuts, Siri, Spotlight, and iOS 18+ intent surfaces.

Risk notes:

- Apple documentation is conservative about Share Extensions directly opening the containing app; this path needs real device and App Store/TestFlight validation before treating it as production-safe.
- The App Intent path is more official, but it may not replace Share Extension visibility in the share sheet's horizontal app row.
- Keep image/file import separate from this URL path so URL share changes do not alter photo sharing behavior.

## Platform Media Capture Notes

- If another app shares original media as files, the main app document-import entry opens directly and copies the temporary file before processing it.
- If a user shares a Weibo post URL, the main app attempts public web extraction and records discovered remote image URLs as `remoteImage` attachments.
- If a user only shares a screenshot, iOS only gives this app the screenshot pixels. The app can OCR visible text, but it cannot reconstruct original large images from thumbnails inside the screenshot.
- For Weibo original images, the reliable paths are:
  - The user shares the original images directly from Weibo or Photos.
  - Weibo's share sheet includes the image attachments.
  - The shared post URL is publicly accessible and exposes image metadata or image tags.
  - A future authenticated Weibo integration/API is added with user permission.

## Deferred URL Content Extraction Plan

Status: deferred after the 0.1 baseline. Do not implement until reviewed again.

Observed issue: a Weibo URL such as `https://m.weibo.cn/status/QELNwgSqY?jumpfrom=weibocom` can reach MemClip but still produce a weak summary because the public request is redirected to `visitor.passport.weibo.cn` and returns no post body or image metadata. In that state the AI only receives the URL, not the original post content.

Likely causes:

- Weibo mobile pages can require a visitor/login flow before returning the post body.
- The current extractor mainly parses static HTML, metadata, and generic JSON-like fields, which is not enough when the shared page returns an empty redirect response.
- Some Weibo share IDs may need platform-specific resolution before long-text or image metadata can be fetched.
- Permission-limited, deleted, or anti-crawling responses must be treated as extraction failures instead of analyzed content.

Proposed solution for a future pass:

1. Add extraction diagnostics to URL imports, including status code, final URL, content type, redirect target, extractor source, and failure reason.
2. Add a Weibo-specific public extractor that recognizes `m.weibo.cn/status/<id>` links, tries mobile JSON endpoints, prefers `text_raw`, falls back to cleaned `text`, and collects image URLs from `pics`, `pic_infos`, and related page metadata.
3. Keep the extractor unauthenticated for the first pass. If Weibo still returns a visitor/login/permission response, show an explicit limitation instead of asking AI to summarize only the link.
4. Preserve the existing image and screenshot share flow. URL extraction changes must not alter photo import behavior.
5. Add parser-level fixture tests for Weibo JSON responses and a small diagnostic path for real network failures.

## AI Recognition Strategy

- [x] Local OCR remains the baseline extraction layer.
- [x] Custom multimodal API URL provider is available for screenshot understanding.
  - The app sends OCR text plus the screenshot image as an OpenAI Responses-compatible request.
  - The expected model output is JSON with title, summary, structuredMarkdown, keyPoints, tags, collections, entities, and limitations.
- [x] OpenAI API provider is available through the Responses API.
- [x] Gemini API provider is available through Gemini's native `generateContent` endpoint.
- [x] Provider selection lives in the home toolbar.
  - The settings sheet no longer includes the provider picker.
  - The settings sheet only edits the selected provider's endpoint/key/model options.

## iOS Constraints To Design Around

- iOS apps cannot freely read the current screen across other apps.
- iOS does not provide a system-wide three-finger flash-save gesture for third-party apps.
- Reliable capture must be user-initiated through document sharing, screenshot sharing, Shortcuts, or in-app import.
- Share Extensions are only used for the URL share path; image/file capture remains on the main app document/photo import paths.

## Proposed Phase 1 Data Flow

1. User shares a supported file type to the MemClip app entry in the system share sheet, or shares a webpage URL to the URL-only share extension/App Intent entry.
2. iOS launches the main app and delivers the shared file URL, or the URL path creates a pending-share payload and opens `memclip://share?id=...`.
3. Main app copies the file into its store and creates a memory item.
4. OCR runs for images/screenshots; text extraction runs for URLs/files where available.
5. AI pipeline generates summary, key points, entities, tags, and collection candidates.
6. Search index and vector embeddings are updated.
7. Collection Q&A retrieves relevant memories and generates an answer with citations back to saved records.

## Version 0.1 Baseline

- Supports screenshot recognition through shared image import, local OCR, and AI enrichment.
- Provides OpenAI API configuration through the Responses API.
- Provides custom OpenAI-compatible API configuration for user-supplied endpoints, keys, and models.
- Keeps URL content extraction best-effort; richer Weibo/Xiaohongshu extraction is deferred to the plan above.

## iCloud Drive Sync

Status: code retained but disabled until a paid Apple Developer Program team is available.

- MemClip keeps the local App Group store as the primary runtime store so share imports keep working offline.
- When iCloud is available, the app mirrors `memories.json` and local attachment files into `iCloud.benef1t.MemClip/Documents/MemClipStore`.
- On launch, MemClip restores the newer iCloud snapshot into the local store and rewrites attachment paths to the current device's local container.
- API keys and custom API provider settings are intentionally not included in iCloud Drive sync.
- Current conflict policy is latest snapshot wins. A future multi-device editing pass should add tombstones and item-level merge metadata if deletion/edit conflicts become common.
- The feature is currently disabled with `AppConstants.isICloudDriveSyncEnabled = false`, and iCloud entitlements / `NSUbiquitousContainers` are intentionally omitted to keep the app usable with a free Personal Team.

## Personal Team Test Mode

Status: active until a paid Apple Developer Program team is available.

- URL Share Extension source and target are retained, but the main `MemClip` target no longer embeds or depends on the extension while testing with a free Personal Team.
- App Group entitlements are intentionally omitted from the main app and URL Share Extension entitlements files.
- Runtime App Group lookup is disabled with `AppConstants.isAppGroupSharingEnabled = false`, so the repository uses the local Application Support fallback.
- Re-enable URL sharing later by restoring the App Group entitlement, setting `isAppGroupSharingEnabled = true`, and adding the extension back to the main app's embedded app extensions/dependencies.
