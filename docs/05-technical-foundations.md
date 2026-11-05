# Sortbot — Technical Foundations

Constraints and architecture notes that shape the product and design specs. Not a full architecture document — a record of the load-bearing technical decisions.
Companion docs: [03-product-spec.md](03-product-spec.md) · [04-design-spec.md](04-design-spec.md)

---

## 1. Platform baseline

- **Minimum OS:** macOS 26 (Tahoe). No availability checks, no legacy UI paths.
- **Stack:** Swift 6 (strict concurrency), SwiftUI app lifecycle, macOS 26 SDK / Xcode 26.
- **Scenes:** `MenuBarExtra` + `Settings` — the app is menu-bar resident from 1.0, and the main window is an `NSWindowController` rather than a `WindowGroup` (see §3).
- **Distribution:** Mac App Store → **App Sandbox is mandatory** and shapes everything below.
- **Project definition (decision, 2026-09-02):** the Xcode project is **generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen)** from `project.yml` at the repo root. `project.yml` is the single source of truth for targets, settings, entitlements, and Info.plist properties; `Sortbot.xcodeproj` is a build artifact — regenerate with `xcodegen generate`, never edit or commit it. **Minimum XcodeGen 2.45.1** — 2.44.x silently destroys the Icon Composer `.icon` package (loose-copied, actool never runs, green build, no app icon; upstream issue #1556). XcodeGen's failure modes are silent across the board (unknown keys ignored, no validate mode, `INFOPLIST_KEY_*` settings dropped, version strings frozen unless wired via `info.properties`) — the traps and their fixes are commented in `project.yml` itself.

## 2. Sandbox & file-access model (the load-bearing constraint)

- The app can only touch files the user grants via **NSOpenPanel/fileImporter or drag-and-drop** — the system issues a sandbox extension for the selected tree ([Accessing files from the macOS App Sandbox](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)). This is why "drop a folder" *is* the permission model, and why there are no permission dialogs in the core flow.
- **Security-scoped bookmarks** (`com.apple.security.files.bookmarks.app-scope` entitlement) persist grants across launches: store bookmark data for every tidied folder; wrap access in `startAccessingSecurityScopedResource()` / `stop…` ([docs](https://developer.apple.com/documentation/foundation/nsurl/startaccessingsecurityscopedresource())). Needed for: recent-folder chips, "Tidy again," and **post-relaunch undo** (bookmark both source and destination at tidy time).
- **Full Disk Access does not help a sandboxed app** — TCC and the sandbox are separate layers; never design a feature assuming "just ask for FDA." Direct Developer ID distribution (the Hazel path) is a deferred business decision — see the distribution policy in [03-product-spec.md](03-product-spec.md) §6.
- **Bookmark lifecycle (a first-class component, not scattered calls).** One `BookmarkStore` owns every grant in the app:
  1. **Mint** — only from panel- or drop-obtained URLs, with `.withSecurityScope`; immediately persisted.
  2. **Persist** — bookmark data lives in the JSON store as a *value* on the folder's UUID-keyed remembered folder; never used as a key. Journals name folders by that UUID, and undo resolves them through the store.
  3. **Resolve** — on use, not at launch; always check `bookmarkDataIsStale` and **re-mint + re-persist on stale** (stale-but-resolvable is routine after renames/moves, not an error).
  4. **Access** — one long-lived scope per root per operation (see scope discipline below); the extra balancing `stop` after drops.
  5. **Fail** — a bookmark that no longer resolves (folder deleted, grant revoked) degrades that profile to a visible "access lost — reopen to re-grant" state in Settings → Folders and the chips row; watching for it stops until the folder is granted again, which starts it again; nothing is silently dropped. A volume that is not mounted is *not* a failed grant: the folder is "out of reach", is not flagged, and is watched again when the volume mounts. A bookmark that resolves into a Trash is refused as a protected location (§4.10 of spec 03), so a folder thrown away is neither watched, reminded about nor tidied.
  6. **Delete** — forgetting a folder removes it from every list, every rule's scope and its watch and reminder, but keeps its grant apart (`AppState.retiredFolders`) for as long as History names it, so its tidies can still be undone; the grant goes at once when no record names the folder, and otherwise when History is cleared (launch also lets go of any no record names). Granting the same directory again (matched by its volume identity, or by path) brings it back under the same UUID, so History reconnects — with a fresh profile.
  Tested end-to-end in §8.3.
- Default destination = inside the granted source folder → no second grant needed. A custom destination requires its own panel grant. Subtree coverage is verified empirically: a directory bookmark grants the whole subtree, including items created later, on this and future launches — which is what makes in-place category folders and post-relaunch undo work. Caveat: mint bookmarks only from URLs obtained via an open panel or a drop; a constructed `URL(fileURLWithPath:)` carries no access.
- **Scope discipline:** there is an undocumented cap on simultaneously open security scopes (reported as low as ~340), and hitting it makes `startAccessingSecurityScopedResource()` return a silent `false`. The rule is therefore **exactly one long-lived scope per tidied/watched root — acquired once, held for the whole operation, never per-file.** The naive per-move bracketing looks more correct and is the documented failure pattern for exactly this kind of bulk-file app.
- **Drag-and-drop hazards:** (a) inspecting dropped file URLs during drag *validation* silently voids the subsequent grant (FB13520048) — so the system-folder refusal check (spec §4.10) runs on the URL *after* the drop is accepted, never during validation; (b) on macOS, dropped URLs arrive with their scope already auto-started — `startAccessingSecurityScopedResource()` returning `false` there means "already open," not "denied," and one extra `stopAccessingSecurityScopedResource()` is needed to balance the implicit start, or every drop leaks a scope toward the cap.

## 3. Residency & live watching architecture (decision, 2026-09-02)

The app is a **menu-bar-resident single process from 1.0** — no helper agent, no XPC service.

- **Mechanics:** login-item registration via `SMAppService.mainApp.register()` is **user-initiated and default off** — offered with a one-line explanation when watch mode or a schedule is first enabled, toggleable in Settings → General. `SMAppService.mainApp.status` is the source of truth (revocable in System Settings → Login Items — a trust feature, not a bug), and any `register()` failure surfaces on the toggle instead of silently reverting. The app runs `.accessory` (menu-bar icon via `MenuBarExtra`, no Dock icon); opening the main window switches to `NSApp.setActivationPolicy(.regular)`, closing the last window drops back. Because the app declares no `WindowGroup` (window presentation below), nothing is auto-presented at launch — "launches hidden at login, opens visibly on manual launch" follows from the app opening its window explicitly on launch/reopen when the launch was user-initiated.
- **Icon presence (canonical rule):** the menu-bar icon is visible whenever the app is running; watching adds a badge; the user removing the icon (⌘-drag) is treated as Quit.
- **Concurrency contract (manual tidy × watching):** operations serialize per folder. While a folder is being previewed or tidied, its watcher pauses and its schedule/watch notifications are held; FSEvents generated by the app's own moves are not filtered out: the stream keeps only the newest event, so a tidy's hundreds of moves leave one behind, and that one is what makes the watcher recompute its pending set from scratch once the tidy releases the folder, resetting the folder's settle timer. Time passing is not an event any stream reports, so each watched folder also keeps one wake-up, for the moment its next waiting file settles, and every watched folder is read again on wake, mount and clock change. (Matching events against the journal was specified and never needed.)
- **Watching:** FSEvents on security-scoped-bookmarked folders (verified working in the sandbox on bookmark-only directories), in-process, with the grace-period and debounce logic owned by the same rules engine the manual flow uses. Event *delivery* is filtered by POSIX permissions, not the sandbox layer — hold the scope for the file I/O; holding it for the stream's lifetime is harmless and simplest. Not `DispatchSource`: one fd per node, no subtree support, ~2.5k-fd wall. One process = one set of bookmarks, one journal, identical undo for manual and automatic tidies.
- **Why not a separate launchd helper agent:** app-scoped security bookmarks can only be resolved by the app that created them — a helper with its own bundle ID can't reuse the main app's folder grants without fragile workarounds; it also doubles targets, signing, and review surface. The only benefit (watching survives quitting the UI) is actually undesirable: quit-means-stop matches the trust pillar.
- **Why not an XPC service:** an embedded XPC service is launched on demand *by the app's own connections* and lives with the app — it is a privilege-separation tool, not an always-on runtime. It solves a problem Sortbot doesn't have.
- **Visibility rule:** whenever watch mode is enabled for at least one folder, the menu-bar icon is always present — it is the proof of life, the status surface ("Desktop: 34 new files — Preview"), and the kill switch.
- **Window presentation: `NSWindowController`, not `WindowGroup`** (decided 2026-09-02 from the day-1 spike + the developer's shipped Pier app). The only SwiftUI scene is `MenuBarExtra`; the main window is an `NSWindowController` hosting a SwiftUI view, presented with the proven recipe — **raise the policy, show, then activate**:
  ```swift
  func show() {
      NSApp.setActivationPolicy(.regular)
      showWindow(nil)
      NSApp.activate()          // activate(ignoringOtherApps:) is deprecated on macOS 14+
  }
  ```
  On the last window closing, drop back to `.accessory`. This buys precise lifecycle control (policy flip, frame autosave) that `openWindow` does not offer.
- **Spike results (throwaway app, LaunchServices launch, macOS 26.6):** `MenuBarExtra` works in an `LSUIElement` app ✓ · a `WindowGroup` with `.defaultLaunchBehavior(.suppressed)` correctly does *not* appear at launch ✓ · `openWindow` called while `.accessory` **does** create a visible window ✓ · `.accessory` ⇄ `.regular` switching works and `NSApp.mainMenu` stays populated (6 items) in both ✓ · **but** neither `NSApp.activate()` nor `makeKeyAndOrderFront(_:)` could make the window key in any ordering — macOS grants activation only to user-initiated actions, so an unattended probe cannot front a window. Practical consequence: window fronting rides on the user's menu-bar click; never assume programmatic activation from a timer or a background event.
- **`SMAppService.mainApp.register()` succeeds from outside `/Applications`** (measured: status `.notRegistered` → `register()` OK → `.enabled` → `unregister()` OK → `.notRegistered`). This **corrects the earlier review claim** that it throws for non-`/Applications` builds; still surface errors, but do not design a UX around that specific failure.
- **Remaining day-1 spike items (need a user-driven build, not an unattended probe):** three runtime behaviors that documentation cannot settle and whose failure would force a scene-architecture change — (1) `.accessory` ⇄ `.regular` switching alongside a live `MenuBarExtra`: does the main menu populate correctly, and is `NSApp.activate()` needed to front the window; (2) `openWindow` from inside the MenuBarExtra panel while `.accessory` (a known-flaky pattern): must both open *and* front; (3) `SMAppService.mainApp.register()`/`.status` from a sandboxed, MAS-signed build in /Applications, including status drift after the user revokes in System Settings. (The *policy* half of (3) is settled — Guideline 2.4.5(iii) requires the user opt-in this doc already specifies; only the mechanics are open.) Verified separately: an `LSUIElement` app registers no Dock tile (the old Dock-drag idea is confirmed impossible) and *does* register as a Finder "Open With" folder handler via `CFBundleDocumentTypes` — the specced replacement works.

## 4. Scanning & classification

- Enumerate with `FileManager.enumerator(at:includingPropertiesForKeys:options:)` fetching `contentTypeKey`, `fileSizeKey`, `creationDateKey`, `isPackageKey`, `isHiddenKey`, `ubiquitousItemDownloadingStatusKey` up front — **never Spotlight/NSMetadataQuery** (Folder Tidy's documented silent-failure mode).
- Classification by `UTType.conforms(to:)` hierarchy first, extension fallback second, name patterns (screenshots) as an override layer.
- **Rule resolution is one list, narrowed per folder:** every rule carries a `RuleScope` — `.allFolders`, or `.folders(Set<FolderID>)` (empty means no folder, never every folder). `AppState.ruleSet(forFolder:)` is the one place a scope is honoured: the list, in its order, filtered to the rules that include the folder, with the archive sweep ahead of all of them when the folder's profile asks for it; first match wins. A folder the app does not remember gets only the rules for every folder. Folders are keyed by a stable UUID (the security-scoped bookmark is stored as a *value* alongside last-known path and file ID, since bookmark data mutates on refresh and cannot be a key); `FolderProfile` holds what is the folder's own — destination, sweep, watch and schedule — and no rules. Forgetting a folder takes it out of every scope (a rule given only to it stays, on no folder); folding a folder remembered twice points the scopes at the one kept.
- Off-main actor; results stream to the UI via `AsyncSequence` so the preview populates progressively. Target: 10k files scanned + classified < 2 s on M-series.

## 5. Move engine & undo journal

- Plan → execute: the preview *is* the plan object; execution consumes it verbatim (what you saw is exactly what runs).
- Same-volume: `FileManager.moveItem` (atomic rename). Cross-volume: copy → verify size/attrs → delete, flagged in the journal.
- Collision policy applied per plan entry (keep-both ` 2` suffix / skip / replace), decided at preview time, not at execution time.
- **Journal:** one manifest per tidy (JSON in Application Support): entries of `(relativeSourcePath, relativeDestPath, strategy, resolvedName, timestamp)` + security-scoped bookmarks for both roots + the list of directories the tidy created + app version. Paths are **relative to the bookmarked roots** — bookmarks resolve by file identity, so absolute URLs would go stale exactly when the folder was renamed/moved; absolute URLs are rebuilt from the resolved bookmark at undo time. Undo replays in reverse, reporting per-file success; partial undo is a first-class state; undo removes only directories this tidy created and only once empty (never a folder the user has since added files to).
- Failures never cascade: a failed entry is recorded and skipped; the receipt surfaces it.
- **App state persistence (everything that isn't a journal):** custom rules, folder profiles, exclusions, learned exceptions, and the recents list live in one schema-versioned JSON store in Application Support; `UserDefaults` only for trivial view state. No SwiftData/Core Data — the data is small, and a versioned document keeps migration and debugging trivial.

## 6. iCloud / cloud files

- Detect dataless items via `ubiquitousItemDownloadingStatus`. Default policy: **skip dataless files** (badged in preview); optional policy: download-then-move. Never move a dataless placeholder blindly (data-loss class of bugs; Hazel only fixed this in 6.1).
- Detection covers third-party File Providers too (verified live against Dropbox): dataless items report `isUbiquitousItem == true` and `.notDownloaded` regardless of provider, despite Apple's iCloud-flavored prose. Ground truth, if wanted, is the public `SF_DATALESS` bit in `st_flags`. Note `fileSize` is *not* a materialization signal — dataless files report their full logical size; `totalFileAllocatedSize == 0` is.
- **The scan itself must not trigger downloads:** enumeration and stat-level calls don't materialize dataless files, but `read()` does — and a preview that silently downloads gigabytes is the same trust failure as a bad move. The app sets `setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)` once at launch (verified callable inside the sandbox; TN3150). Process scope, not thread scope: the file-system work runs on a dispatch queue whose blocks land on whichever thread is free, and a thread-scoped policy would be in force on some of them only. With it off, touching a dataless file fails with `EDEADLK` — which converts directly into the "☁︎ skipped" badge.

## 7. On-device AI (Phase 2): Foundation Models framework

Natural-language rule creation and smart categorization suggestions both use the **Foundation Models framework** (macOS 26): direct app access to the on-device Apple Intelligence LLM (~3B parameters) — free, offline, nothing leaves the Mac, so the no-network privacy posture (§9) holds.

- **Guided generation is the whole trick.** Declare the rule shape as a `@Generable` type with `@Guide` constraints; the framework constrains decoding so output always conforms — no JSON parsing, no malformed results. The app's closed rule vocabulary (kind, extension, name-contains, relative dates, size, tag → destination) is exactly the regime where the small model is reliable.

  ```swift
  @Generable
  struct DraftRule {
      @Guide(description: "File category", .anyOf(["pdf", "image", "archive", /* … */]))
      var kind: String?
      var nameContains: String?
      @Guide(description: "Only files older than this many days", .range(1...3650))
      var olderThanDays: Int?
      @Guide(description: "Destination subfolder path, e.g. Finance/Invoices")
      var destination: String
  }

  let session = LanguageModelSession(
      instructions: "Convert the user's request into a file-sorting rule.")
  let rule = try await session.respond(
      to: "put invoices older than a month in Finance",
      generating: DraftRule.self).content
  ```

- **The AI is an input method, not an authority.** The `DraftRule` is rendered in the standard sentence-builder UI for the user to review/edit/confirm — the visible rule stays the contract (product pillar: transparency > magic).
- **Availability is not guaranteed:** requires an Apple Silicon Mac with Apple Intelligence enabled and the model downloaded. Check `SystemLanguageModel.default.availability` and fall back to the manual sentence builder (which exists anyway from Phase 1). The NL field is progressive enhancement, never a dependency.
- **Language gating (decided):** Foundation Models does **not** support Polish (verified Sept 2026: `supportsLocale(pl-PL)` == false; 23 supported locales, no announced timeline). NL rule creation is therefore unavailable in the Polish localization — Polish users get the manual sentence builder, which exists from Phase 1, so nothing breaks. Gate on `supportsLocale`, not `availability` alone (availability happily reports `.available` on a Polish user's Mac), and never fall back to prompting in an unsupported language — Apple warns the safety guardrails are unreliable there.
- When switching over `availability`, note `UnavailableReason` is not `@frozen` — use `@unknown default` or bind the reason without enumerating cases.
- No extra entitlement needed; App Store compatible; sessions are short single-turn structured extractions, so context limits are irrelevant.

## 8. Testing focus (risk-ranked)

1. Move engine + journal round-trip (property-based: tidy → undo → tree identical, including timestamps/xattrs; cross-volume runs get a carve-out — copy-verify-delete cannot round-trip every xattr, so assert content + basic attributes there).
2. Collision matrix (keep-both/skip/replace × same/cross volume × case-insensitive FS).
3. Sandbox bookmark expiry/staleness (revoked grants, renamed folders, ejected volumes).
4. Classification table (golden-file test over a fixture folder).
5. Cancellation mid-tidy (plan partially executed → journal consistent).
6. Watch mode: FSEvents debounce/coalescing, grace-period timing across sleep/wake and relaunch, drag-back exception learning, login-item registration state drift.
7. Dataless-file policy: scans under the materialization opt-out never trigger downloads; `EDEADLK` reliably converts to the "☁︎ skipped" badge; scope-cap regression (bulk tidy under one root scope, drop-leak balance).

## 9. Privacy posture

- No networking entitlement at all (`com.apple.security.network.client` absent) — "your files never leave your Mac" is enforced by the sandbox itself, and reviewers can verify it.
- No analytics, no third-party SDKs. App Store privacy label: Data Not Collected.

## Where Sortbot will not go

`ProtectedLocationPolicy` refuses, by path alone, when a folder is added and again before every preview and sort: the startup disk (`/Volumes/Macintosh HD` resolves to it), system trees, `/Volumes` itself, `/Users` and other people's homes (`/Users/Shared` is allowed), the home folder, `~/Library` apart from cloud folders, hidden folders directly in the home folder, Trash folders, packages, Time Machine backups, and `/Volumes/<drive>/System`.

The top level of any other drive, external or network, is allowed. Path alone cannot tell a bootable drive from a data drive with a folder called Library, so `FileSystemScanner` decides that at the top of a drive: it always skips macOS's housekeeping folders there, and skips the system folders too when `System/Library/CoreServices/SystemVersion.plist` exists. It can only see that with access to the drive's top level: a folder chosen directly inside a clone, other than `System`, is not recognised. The coordinator refuses read-only drives, source or destination, by asking the drive. Watching works on any drive, says so when it is a network drive, whose changes may send no event, and shows a drive that is away as out of reach.

## Moving files and quarantine

Measured on macOS 26.6 in ad-hoc signed sandboxed test apps, reading flags from outside the sandbox:

| | Without `files.user-selected.executable` | With it |
|---|---|---|
| Clean file, rename or copy | gains the flag | stays clean |
| Flagged file, rename | keeps the flag | **loses the flag** |
| Flagged file, copy | keeps the flag | keeps the flag; an app bundle's and a cross-volume copy's are rewritten |

Fresh folder choices and saved bookmarks agreed in the rename tests, and `setxattr` and `removexattr` on the flag were refused. So Sortbot carries the entitlement, and `FileSystemMover` copies, verifies and deletes anything flagged, including a folder or package with a flagged item inside, on any volume. Everything else is renamed.

Not yet proven: that Gatekeeper still stops a real unopened app after a move, the copy route through a saved bookmark, a TestFlight build, and what the Trash does to a flag when Replace sends a file there and undo brings it back. A flagged cloud placeholder that has not downloaded fails to copy and stays where it is, reported.
