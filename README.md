# Sortbot

A simple, modern macOS app that tidies messy folders — files sorted into clean category subfolders, with a **preview before anything moves** and **undo that survives restarts**. Native to macOS 26 (Liquid Glass), five free tidies then a one-time unlock, 100% on-device.

> Folder Tidy's simplicity and one-time price, a genuine preview-first trust model, and modern macOS 26 design — no subscription, no cloud, no account.

**Status:** Every feature in spec 03 §4 and §5 is built and tested, and five full code reviews are closed — 2,994 tests, both gate scripts clean, no race reported in any package under the Thread Sanitizer, and a clean cold launch and quit in English and Polish. Nothing is left that is code. What remains before 1.0 needs a person: signing, the in-app purchase in App Store Connect, the accent colour, and a read-through of the Polish UI. [docs/TODO.md](docs/TODO.md) is the feature-by-feature ledger.

## Build

```sh
xcodegen generate                                  # regenerate Sortbot.xcodeproj from project.yml
xcodebuild -scheme Sortbot -destination 'platform=macOS' build
xcrun swift test --package-path Modules/TidyDomain  # …and each other module
scripts/test-modules.sh                            # every package, each against a time limit
scripts/check-layering.sh                          # module dependencies point inward only
scripts/check-localisation.sh                      # every string a module says, it has
scripts/check-package-consumer.sh                  # another package can depend on this one and use TidyWorkflow
scripts/test-sanitised.sh                          # every package and the app's tests under Thread Sanitizer
scripts/smoke-test.sh                              # cold-launch gate
scripts/ui-tests.sh                                # UI tests on the invented Mac; takes over the desktop
scripts/screenshots.sh --build-only                # the screenshot configuration still compiles
scripts/screenshots.sh                             # App Store panels, English and light (docs/06)
```

Requires Xcode 26+ and XcodeGen ≥ 2.45.1. Use `xcrun swift` so tests run on the same toolchain as Xcode.

Bookmarks and security-scoped access come from [swift-bookmarks](https://github.com/Kosikowski/swift-bookmarks), pinned to `0.2.1` in `project.yml`, `Modules/TidyFileSystem/Package.swift` and `Modules/TidyWorkflow/Package.swift`. Change the three together.

### Payments

Five free tidies, then a one-time £3.99 unlock (spec 03 §6). The store comes from [swift-storekit](https://github.com/Kosikowski/swift-storekit), pinned to `0.3.0` in both `project.yml` and `Modules/TidyUI/Package.swift`, because its API may still move before 1.0 and `Package.resolved` is gitignored: a range would ship whichever release was newest on the day of the archive. Change the two together.

- **Running from Xcode** uses `StoreKit/Sortbot.storekit`, so purchases are local and free. The scheme sets it; nothing else needs setting up.
- **Settings › StoreKit**, in a debug build only, uses up or gives back the free tidies, shows what the store says, opens the store package's purchase panel, and picks the store the next launch runs on: the StoreKit file, or a simulated store that is empty, already unlocked, unlocked by Family Sharing, or never answers. On a simulated store the panel refunds, approves Ask to Buy and scripts the next purchase, and the main window's subtitle says *Simulated store*.
- **In a debug build**, `-PurchaseScenario "owns=com.codeitltd.sortbot.unlock"` starts the app already unlocked, against a simulated store. A release build ignores the argument.
- The product ID lives in `TidyProducts`; a test fails if the StoreKit file sells something else.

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
| `Modules/TidyUI` | Presentation | `MainViewModel`, `SettingsViewModel` + SwiftUI views, the unlock sheet (`TidyAccess`, `TidyProducts`), behind the `TidyWorkflowProviding` / `SettingsStoring` ports |
| `Modules/TidyWorkflow` | Composition | `AppTidyWorkflow` (the `TidyWorkflowProviding` the window drives) and its seams (`TidyCoordinating`, `FolderStateStoring`, `BookmarkMaking`, `FinderRevealing`, `SuggestionProviding`, `TidyAccessGating`), `Filing`, `UserHome` — no menu bar, watch, reminders or store, so another app can host the tidy |
| `Sources/Sortbot` | Composition root | `MenuBarExtra` + `Settings` scenes, `AppDelegate`, `MainWindowController`, `AppComposition` (builds an `AppTidyWorkflow` with the watch, menu bar and store callbacks), `AppSettingsStore`, `StoreTidyAccessGate` (the unlock, and the free tidies used) |

**Using the modules from another app.** The root [`Package.swift`](Package.swift) exposes every module as a library of one package, `Sortbot`, pointing at the same sources as the module manifests. Another app depends on the repository and picks products, e.g. `.product(name: "TidyWorkflow", package: "Sortbot")`. It sets no unsafe flags, which SwiftPM refuses in a dependency. A target added or changed in a module's own `Package.swift` has to be mirrored there; `xcrun swift test` at the root runs every module's tests through it.

**Key decisions (2026-09-02):**
- **Single release:** 1.0 ships only when the complete feature set (Phase 1 core + Phase 2 extended) is delivered — no MVP-then-update releases.
- **Menu-bar resident from 1.0:** `MenuBarExtra` icon visible whenever the app runs; launch-at-login is user-controlled (`SMAppService`, default off); hidden Dock icon while no window is open; single process, no helper agent, no XPC service (rationale in docs/05 §3).
- **Project generation:** [`project.yml`](project.yml) (XcodeGen ≥ 2.45.1) is the source of truth; `Sortbot.xcodeproj` is generated via `xcodegen generate` and never committed.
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
| [docs/06-app-store-screenshots.md](docs/06-app-store-screenshots.md) | How the App Store panels are made: the screenshot configuration, the invented Mac, the UI tests, the composer, and what captions may claim |
| [docs/TODO.md](docs/TODO.md) | The ledger: every feature in spec 03 §4/§5 audited against the code, what the latest closed review turned into, and the traps worth remembering |

## The product in one diagram

```
┌─────────────┐    drop / choose     ┌─────────────┐      Tidy       ┌─────────────┐
│    DROP     │ ──────────────────▶  │   PREVIEW   │ ──────────────▶ │    DONE     │
│ (empty hero)│                      │  (the plan) │                 │  (receipt)  │
└─────────────┘  ◀── Back/Cancel ──  └─────────────┘  ◀── Undo ───── └─────────────┘
```

Reference screenshots of the original Folder Tidy app (feature baseline) are in `docs/reference/` — local only, excluded from git.
