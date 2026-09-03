# TidyFolder

A simple, modern macOS app that tidies messy folders — files sorted into clean category subfolders, with a **preview before anything moves** and **undo that survives restarts**. Native to macOS 26 (Liquid Glass), one-time purchase, 100% on-device.

> Folder Tidy's simplicity and one-time price, a genuine preview-first trust model, and modern macOS 26 design — no subscription, no cloud, no account.

**Status:** Every feature in spec 03 §4 and §5 is built and tested (897 tests). Two full code reviews are closed ([docs/06](docs/06-code-review-2026-09-02.md), [docs/07](docs/07-code-review-2026-09-03.md)); a third ([docs/08](docs/08-code-review-2026-09-03.md)) is open, and its two Criticals both concern the preview's fidelity — where a file goes, and what it will be called. Beyond that, what remains before 1.0 needs a person rather than more code: signing, and a read-through of the Polish UI. See [docs/TODO.md](docs/TODO.md).

## Build

```sh
xcodegen generate                                  # regenerate TidyFolder.xcodeproj from project.yml
xcodebuild -scheme TidyFolder -destination 'platform=macOS' build
xcrun swift test --package-path Modules/TidyDomain  # …and each other module
scripts/check-layering.sh                          # module dependencies point inward only
scripts/check-localisation.sh                      # every string a module says, it has
scripts/test-sanitised.sh                          # every package under Thread + UB sanitizers
scripts/smoke-test.sh                              # cold-launch gate
```

Requires Xcode 26+ and XcodeGen ≥ 2.45.1. Use `xcrun swift` so tests run on the same toolchain as Xcode.

## Architecture

Clean layering, one SPM package per layer, dependencies pointing inward only. Every port a layer needs is declared in that layer, never in whatever happens to implement it — which is what keeps `TidyUI` free of Foundation Models and `TidyPersistence` free of the file system:

| Module | Layer | Contains |
|---|---|---|
| `Modules/TidyDomain` | Domain (pure Swift, no I/O) | `FileCandidate`, `FileCondition`/`TidyRule`/`RuleSet`, `BuiltInCategories`, `TidyPlanner`, `TidyPlan`, `ExclusionPolicy`, `ProtectedLocationPolicy`, `TidyRecord` |
| `Modules/TidyApplication` | Application | Ports (`FolderScanning`, `FileMoving`, `FileMaterializing`, `JournalStoring`, `FolderAccessing`, `BookmarkStoring`, `FileCategorising`, `RuleSuggesting`) and `TidyCoordinator` (preview → execute → journal → undo) |
| `Modules/TidyIntelligence` | Infrastructure | `FoundationModelsFileCategoriser`, `FoundationModelsRuleSuggester`, `VisionTextExtractor` — the on-device model and Vision, behind the ports above |
| `Modules/TidyFileSystem` | Infrastructure | `FileSystemScanner`, `FileSystemMover`, `SecurityScopedFolderAccess`, `CloudFileMaterializer`, `DatalessMaterialization` |
| `Modules/TidyLoginItem` | Infrastructure | `LoginItemService` over `SMAppService`, behind a `LoginItemBackend` seam |
| `Modules/TidyWatch` | Infrastructure | `FSEventsFolderObserver` — reports that a watched folder changed |
| `Modules/TidyNotifications` | Infrastructure | `ReminderScheduler` over `UNUserNotificationCenter`, behind a `ReminderBackend` seam |
| `Modules/TidyPersistence` | Data | `JSONDocumentStore`, `JournalStore`, `AppStateStore` (also the bookmark store) — depends on Domain and Application only |
| `Modules/TidyUI` | Presentation | `MainViewModel`, `SettingsViewModel` + SwiftUI views, behind the `TidyWorkflowProviding` / `SettingsStoring` ports |
| `Sources/TidyFolder` | Composition root | `MenuBarExtra` + `Settings` scenes, `AppDelegate`, `MainWindowController`, `AppComposition`, `AppSettingsStore` |

**Key decisions (2026-09-02):**
- **Single release:** 1.0 ships only when the complete feature set (Phase 1 core + Phase 2 extended) is delivered — no MVP-then-update releases.
- **Menu-bar resident from 1.0:** `MenuBarExtra` icon visible whenever the app runs; launch-at-login is user-controlled (`SMAppService`, default off); hidden Dock icon while no window is open; single process, no helper agent, no XPC service (rationale in docs/05 §3).
- **Project generation:** [`project.yml`](project.yml) (XcodeGen ≥ 2.45.1) is the source of truth; `TidyFolder.xcodeproj` is generated via `xcodegen generate` and never committed.
- **App Store distribution for 1.0:** every shipped feature is sandbox-audited (docs/03 §6); security-scoped bookmark handling is a first-class component (docs/05 §2); features that can't pass App Review are deferred to a non-MAS candidate list, and a possible second Developer ID release is a post-1.0 decision kept open via a capability layer.

## Documentation

Read in order:

| Doc | What it covers |
|---|---|
| [docs/01-competitive-research.md](docs/01-competitive-research.md) | Folder Tidy, Hazel, Sparkle, smaller utilities, AI organizers — features, pricing, user complaints, gap analysis |
| [docs/02-macos26-design-research.md](docs/02-macos26-design-research.md) | Liquid Glass design system, macOS 26 SwiftUI APIs, utility-app patterns, do/don't list |
| [docs/03-product-spec.md](docs/03-product-spec.md) | Vision, pillars, personas, release policy, the Drop → Preview → Done flow, full feature spec (Phase 1 core + Phase 2 extended — both gate 1.0), pricing |
| [docs/04-design-spec.md](docs/04-design-spec.md) | Visual design: window anatomy, wireframes for every state, typography, color, motion, app icon, accessibility, API mapping |
| [docs/05-technical-foundations.md](docs/05-technical-foundations.md) | Sandbox/file-access model, residency & watching architecture, scanning engine, undo journal, on-device AI, testing focus, privacy posture |
| [docs/06-code-review-2026-09-02.md](docs/06-code-review-2026-09-02.md) | First full review — silent failure, check-then-act races, the composition root, asymmetric test coverage. Closed. |
| [docs/07-code-review-2026-09-03.md](docs/07-code-review-2026-09-03.md) | Second full review — capabilities the engine builds that nothing reaches, two layering inversions, blocking I/O on the cooperative pool. Closed. |
| [docs/08-code-review-2026-09-03.md](docs/08-code-review-2026-09-03.md) | Third full review — the same theme landing on the preview itself: the destination it promises, and the names it never shows. **Open.** |

## The product in one diagram

```
┌─────────────┐    drop / choose     ┌─────────────┐      Tidy       ┌─────────────┐
│    DROP     │ ──────────────────▶  │   PREVIEW   │ ──────────────▶ │    DONE     │
│ (empty hero)│                      │  (the plan) │                 │  (receipt)  │
└─────────────┘  ◀── Back/Cancel ──  └─────────────┘  ◀── Undo ───── └─────────────┘
```

Reference screenshots of the original Folder Tidy app (feature baseline) are in `docs/reference/` — local only, excluded from git.
