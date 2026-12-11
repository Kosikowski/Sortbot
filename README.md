# Sortbot

A macOS app that tidies messy folders. Files are sorted into category subfolders, with a **preview before anything moves** and **undo that survives restarts**. Native to macOS 26, and everything runs on your Mac: no cloud, no account.

```
┌─────────────┐    drop / choose     ┌─────────────┐      Tidy       ┌─────────────┐
│    DROP     │ ──────────────────▶  │   PREVIEW   │ ──────────────▶ │    DONE     │
│ (empty hero)│                      │  (the plan) │                 │  (receipt)  │
└─────────────┘  ◀── Back/Cancel ──  └─────────────┘  ◀── Undo ───── └─────────────┘
```

## What it does

- **Preview first.** Choose or drop a folder and Sortbot shows the plan: which file goes where, and why. Nothing moves until you approve it.
- **Undo that lasts.** Every tidy is written to a journal before it runs, so it can be put back after a quit, a crash or a restart.
- **Rules you can edit.** Built-in categories (documents, images, installers, archives and more), plus your own rules by name, kind, size, date, Finder tag or image dimensions, for all folders or one.
- **Careful with your files.** Protected locations such as your home folder and `~/Library` are refused, iCloud placeholders are downloaded before they move, links move as links, and a name clash asks before anything is replaced.
- **On-device suggestions.** On a Mac with Apple Intelligence, Sortbot can suggest categories for files the rules miss, using Foundation Models and Vision on your Mac.
- **Stays out of the way.** A menu bar icon, optional launch at login, folders it watches and reminders when they need a tidy.
- **English and Polish.**

## Use the modules in your own app

Every module is also a library product of one Swift package, `Sortbot`, declared in the root [`Package.swift`](Package.swift). Add the repository and pick the products you need:

```swift
dependencies: [
    .package(url: "https://github.com/Kosikowski/Sortbot.git", branch: "main"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "TidyWorkflow", package: "Sortbot"),
        .product(name: "TidyUI", package: "Sortbot"),
    ]),
]
```

Pin it to a tag or a revision once one exists that you have tested against; `branch: "main"` follows whatever is pushed.

`TidyWorkflow` is the place to start. Its `AppTidyWorkflow` is the full preview → tidy → undo flow that Sortbot's window drives, built only from protocols you can supply: your own folder access, your own access gate (`TidyAccessGating`; return `.unlocked` to have no paywall), and callbacks in place of Sortbot's menu bar and watch. To show it, `TidyUI`'s `TidyPanelView` draws the plan, the tidy and the receipt without Sortbot's window around them; set `tidyShortcutsEnabled` to whether your panel has the keyboard, since SwiftUI shortcuts belong to the whole window. The lower modules work on their own too: `TidyDomain` plans a tidy with no file access at all, and `TidyApplication`'s `TidyCoordinator` runs one against any `FolderScanning` and `FileMoving`.

Requires macOS 26 and Swift 6.2 tools. `scripts/check-package-consumer.sh` builds a throwaway package that depends on this one, to check that the products stay usable from outside.

## Architecture

Clean layering, one Swift package per module, dependencies pointing inward only. Every port a layer needs is declared in that layer, never in whatever happens to implement it, which keeps `TidyUI` free of Foundation Models and `TidyPersistence` free of the file system. `scripts/check-layering.sh` fails a build that breaks this.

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

Each module has its own `Package.swift` under `Modules/`, which the Xcode project and the scripts build. The root `Package.swift` points at the same sources and sets no unsafe flags, because SwiftPM refuses a dependency that has them. A target added or changed in a module's manifest has to be changed in the root one too.

## Building

Requires Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.45.1 or later. `project.yml` is the source of truth; `Sortbot.xcodeproj` is generated and never committed.

```sh
xcodegen generate                                   # make Sortbot.xcodeproj from project.yml
xcodebuild -scheme Sortbot -destination 'platform=macOS' build
```

The app's entitlements and Info.plist files live in `Config/`, which is not in the repository; you need your own to sign and run it.

## Testing

Use `xcrun swift` so tests run on the same toolchain as Xcode.

```sh
xcrun swift test                                    # every module's tests, through the root package
xcrun swift test --package-path Modules/TidyDomain  # one module
scripts/test-modules.sh                             # every module, each against a time limit
scripts/test-sanitised.sh                           # every module and the app's tests under Thread Sanitizer
scripts/check-layering.sh                           # module dependencies point inward only
scripts/check-localisation.sh                       # every string a module says, it has
scripts/check-package-consumer.sh                   # another package can depend on this one
scripts/smoke-test.sh                               # cold launch, bootstrap and quit in every language
scripts/ui-tests.sh                                 # UI tests on an invented Mac; takes over the desktop
scripts/screenshots.sh                              # App Store panels (docs/06)
```

On a Mac without Apple Intelligence, set `SORTBOT_SKIP_ON_DEVICE_AI=1` and the tests that need the on-device model skip.

### Dependencies

- [swift-bookmarks](https://github.com/Kosikowski/swift-bookmarks): security-scoped bookmarks. Pinned to `0.2.1` in `project.yml`, the root `Package.swift`, `Modules/TidyFileSystem/Package.swift` and `Modules/TidyWorkflow/Package.swift`. Change them together.
- [swift-storekit](https://github.com/Kosikowski/swift-storekit): the in-app purchase. Pinned to `0.3.0` in `project.yml`, the root `Package.swift` and `Modules/TidyUI/Package.swift`, because its API may still move before 1.0 and `Package.resolved` is not committed.

### Payments

Five free tidies, then a one-time unlock (spec 03 §6), through swift-storekit.

- **Running from Xcode** uses `StoreKit/Sortbot.storekit`, so purchases are local and free. The scheme sets it; nothing else needs setting up.
- **Settings › StoreKit**, in a debug build only, uses up or gives back the free tidies, shows what the store says, opens the store package's purchase panel, and picks the store the next launch runs on: the StoreKit file, or a simulated store that is empty, already unlocked, unlocked by Family Sharing, or never answers. On a simulated store the panel refunds, approves Ask to Buy and scripts the next purchase, and the main window's subtitle says *Simulated store*.
- **In a debug build**, `-PurchaseScenario "owns=com.codeitltd.sortbot.unlock"` starts the app already unlocked, against a simulated store. A release build ignores the argument.
- The product ID lives in `TidyProducts`; a test fails if the StoreKit file sells something else.

## Design decisions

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

## Licence

Copyright © 2026 Mateusz Kosikowski. All rights reserved. The source is public for reference; using it needs written permission. See [LICENSE](LICENSE).
