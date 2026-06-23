# MemClip

**随手存，AI 记** — An iOS AI memory assistant that captures content from any app, understands it with multimodal AI, and makes it searchable and answerable later.

> Personal project, actively developed. Built to solve a gap in the iOS ecosystem: a privacy-respecting, fully local-first memory layer with a pluggable AI backend.

---

## What It Does

MemClip lets you save anything — a URL, a screenshot, a document, a piece of text — and transforms it into a structured memory card using a multimodal AI pipeline. Later, you can search your memories or ask questions across a collection of saved items.

---

## AI Pipeline

The core of MemClip is a multi-stage processing pipeline that turns raw captured content into structured, queryable knowledge.

```
┌─────────────────────────────────────────────────────────────────┐
│                        CAPTURE LAYER                            │
│  URL Share Extension │ Document Import │ Screenshot │ AppIntent │
└───────────────────────────────┬─────────────────────────────────┘
                                │
                                ▼
┌─────────────────────────────────────────────────────────────────┐
│                      EXTRACTION LAYER                           │
│                                                                 │
│  ┌──────────────────────┐    ┌──────────────────────────────┐  │
│  │   WebContentFetcher  │    │     Local OCR (Vision)       │  │
│  │  • HTML parsing      │    │  • Screenshot text extraction│  │
│  │  • Platform detection│    │  • Image-to-text baseline    │  │
│  │    (Weibo / 小红书)  │    │                              │  │
│  │  • Image URL harvest │    └──────────────────────────────┘  │
│  └──────────────────────┘                                       │
└───────────────────────────────┬─────────────────────────────────┘
                                │  rawText + images
                                ▼
┌─────────────────────────────────────────────────────────────────┐
│                     AI ENRICHMENT LAYER                         │
│                   (AIEnrichmentService)                         │
│                                                                 │
│   Prompt: structured memory card with type classification       │
│   Input:  OCR text + source images (multimodal)                 │
│                                                                 │
│   ┌──────────────┐ ┌──────────────┐ ┌──────────┐ ┌─────────┐  │
│   │Apple Intel.  │ │   OpenAI     │ │  Gemini  │ │ Custom  │  │
│   │FoundationMod.│ │Responses API │ │native API│ │endpoint │  │
│   └──────────────┘ └──────────────┘ └──────────┘ └─────────┘  │
│                                                                 │
│   Output (structured JSON):                                     │
│     title · summary · structuredMarkdown                        │
│     tags · entities · limitations                               │
└───────────────────────────────┬─────────────────────────────────┘
                                │
                                ▼
┌─────────────────────────────────────────────────────────────────┐
│                      STORAGE LAYER                              │
│                                                                 │
│   SQLite3  ──  FTS5 full-text index + LIKE fallback search      │
│   File system  ──  attachment files (images, PDFs)              │
│   CloudKit  ──  cross-device sync (architecture complete;       │
│                 enabled when paid dev account is available)     │
└───────────────────────────────┬─────────────────────────────────┘
                                │
                                ▼
┌─────────────────────────────────────────────────────────────────┐
│                      RETRIEVAL LAYER                            │
│                                                                 │
│   Keyword search  ──  FTS5 with LIKE fallback                   │
│   Tag / entity filter  ──  structured metadata query            │
│   Collection Q&A  ──  retrieve relevant memories → LLM answer  │
│                         with citations back to source items     │
└─────────────────────────────────────────────────────────────────┘
```

### Stage 1 — Capture

Four entry points feed a unified pipeline:

- **URL Share Extension** (`MemClipURLShareExtension`): appears in the iOS share sheet horizontal app row for URL/webpage shares. Uses an App Group shared container to pass a pending-share payload to the main app, then opens `memclip://share?id=...` to trigger the import confirmation flow.
- **Document Import**: the main app registers as a document handler for images, PDFs, and plain text, so any app that can share files can push content directly to MemClip.
- **Screenshot Import**: the user takes a screenshot, shares it to MemClip. The pipeline runs local OCR before sending to the AI.
- **App Intent** (`ImportURLToMemClipIntent`): the official system-facing entry for Shortcuts, Siri, and Spotlight, using the same import router as the other paths.

### Stage 2 — Extraction

`MemoryProcessingPipeline` dispatches based on content type:

- **URLs**: `WebContentFetcher` fetches the page, detects the platform (generic / Weibo / Xiaohongshu), parses HTML/metadata, and harvests up to 8 remote image URLs. For recognized video URLs, `VideoTranscriptService` handles summarization separately.
- **Images / screenshots**: Apple's Vision framework runs on-device OCR to extract raw text before any network call.
- Extracted text and images are merged into a single payload handed to the enrichment layer.

### Stage 3 — AI Enrichment

`AIEnrichmentService` routes to one of four backends based on the user's provider selection:

| Provider | API | Notes |
|---|---|---|
| Apple Intelligence | `FoundationModels` (on-device) | Privacy-first; no network call |
| OpenAI | Responses API | Multimodal: text + images |
| Gemini | `generateContent` | Multimodal: text + images |
| Custom | OpenAI-compatible endpoint | User-supplied URL / key / model |

The prompt instructs the model to classify content into one of ~10 types (social post, news, order, receipt, finance, etc.) and then extract fields appropriate for that type. Output is strict JSON:

```json
{
  "title": "10–25 char headline",
  "summary": "one-sentence recap",
  "structuredMarkdown": "## Specific headings\n- key facts",
  "tags": ["from fixed taxonomy"],
  "entities": [{"name": "...", "type": "person|org|brand|..."}],
  "limitations": ["what could not be confirmed from the screenshot"]
}
```

A self-check pass is built into the prompt to prevent hallucinated addresses, generic section headings, and facts not present in the source material.

### Stage 4 — Storage

`MemorySQLiteStore` persists every memory item as a JSON payload in SQLite with two search indexes:

- **FTS5 virtual table** (`memory_fts`): fast full-text search across title, summary, tags, and raw text.
- **LIKE fallback**: used when the query is short or FTS returns no results.

Attachments (images, thumbnails, downloaded web images) live on the file system under the app's store directory with paths relative to the item ID.

### Stage 5 — Retrieval and Q&A

Search combines FTS results with tag/entity metadata filters. Collection Q&A retrieves the most relevant memory items within a collection and sends them as context to the AI to produce a cited answer — a lightweight RAG pattern over the user's personal memory store.

---

## Architecture

```
MemClip/
├── MemClipApp.swift              # App entry
├── ContentView.swift             # Main composition layer
├── AppIntents/
│   └── ImportURLToMemClipIntent  # Siri / Shortcuts / Spotlight
├── Models/
│   └── MemClipModels             # MemoryItem, CaptureAttachment, enums
├── Services/
│   ├── MemoryStore               # @MainActor ObservableObject — UI state
│   ├── MemoryRepository          # Persistence boundary (local + CloudKit)
│   ├── MemoryRepositoryWorker    # actor — off-main-thread persistence
│   ├── MemorySQLiteStore         # SQLite3 + FTS5
│   ├── CloudKitSyncService       # CKRecord, CKAsset, manifest sync
│   ├── MemClipProcessingPipeline # Orchestrates extraction → enrichment
│   ├── AIEnrichmentService       # Multi-provider AI dispatch
│   ├── WebContentFetcher         # HTML extraction + platform detection
│   ├── OCR / VideoTranscript     # On-device Apple Vision / transcripts
│   └── ...                       # API clients, settings stores, auth
└── Views/
    └── ...                       # SwiftUI views
MemClipURLShareExtension/
└── URLShareViewController        # UIKit Share Extension
```

**Key design decisions:**

- `MemoryRepositoryWorker` is a Swift `actor`: all file I/O, SQLite, and CloudKit work runs off the main thread without any manual `DispatchQueue` management.
- The AI provider is runtime-swappable without restarting the app — useful for comparing output quality across backends.
- The share extension writes a tiny JSON payload to the App Group container and immediately hands off to the main app via deep link; no heavyweight processing runs inside the extension.

---

## Tech Stack

- **Language**: Swift 5, iOS 17+
- **UI**: SwiftUI + UIKit (share extension)
- **Storage**: SQLite3 (direct C API), file system
- **AI**: OpenAI Responses API, Google Gemini API, Apple FoundationModels, custom OpenAI-compatible endpoints
- **OCR**: Apple Vision framework (on-device)
- **Sync**: CloudKit (CKRecord + CKAsset)
- **System integration**: Share Extension, App Intents, App Groups, deep links, document types

---

## Status

Phase 1 complete: capture → AI enrichment → search → collection Q&A.

Actively working on: vector retrieval, provider evaluation tooling, and broader Shortcuts integration.

See [TODO.md](./TODO.md) for the roadmap.
