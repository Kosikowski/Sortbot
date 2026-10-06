# Sortbot — Product Specification

Working title: **Sortbot** · Platform: macOS 26+ · Distribution: Mac App Store (sandboxed) · Pricing: five free tidies, then a one-time £9.99 unlock
Companion docs: [01-competitive-research.md](01-competitive-research.md) · [04-design-spec.md](04-design-spec.md) · [05-technical-foundations.md](05-technical-foundations.md)

---

## 1. Vision

**One click from mess to order — and you see exactly what will happen before it does.**

Sortbot takes a cluttered folder (Downloads, Desktop, a project dump) and sorts its files into clean category subfolders. It differs from every incumbent in one deliberate way: **nothing ever moves without a preview**. The preview *is* the product; the move is just confirmation.

### Positioning
> Folder Tidy's simplicity and one-time price, a genuine preview-first trust model, and modern macOS 26 design — 100% on-device, no subscription, no account.

### Design pillars
1. **Preview first.** Every tidy is a reviewed plan, not an act of faith. (Direct answer to Folder Tidy's "files disappeared" reviews and its act-then-undo model.)
2. **Reversible always.** Journaled undo that survives quit and restart, for any past tidy.
3. **Your folders, your structure.** Sortbot organizes *within* the folder you give it. It never imposes a taxonomy across your Mac (anti-Sparkle).
4. **Simple with no cliff.** Zero configuration required; light customization one click away; never a rule-scripting manual (anti-Hazel).
5. **Private by architecture.** No network, no accounts, no telemetry. "Your files never leave your Mac" is structurally true.

### Release policy (decision, 2026-09-02)
**Sortbot 1.0 ships only when the complete feature set — Phase 1 (§4) and Phase 2 (§5) — is delivered.** There is no MVP release with a paid follow-up; the phases below are development milestones, not release stages. The app is **menu-bar resident from day one** (see §4.8).

### Non-goals
- No forced automation — background watching exists, but only opt-in, per folder, with a visible menu-bar presence. Sortbot never rearranges anything the user didn't explicitly delegate.
- No cloud AI — all intelligence is on-device (Foundation Models, Vision). Nothing ever leaves the Mac.
- No duplicate finding, disk cleaning, or app uninstalling — this is a folder organizer, not a "Mac cleaner."
- No Windows/cross-platform.

---

## 2. Target users

| Persona | Situation | What they need |
|---|---|---|
| **The Overwhelmed Downloader** | Downloads has 1,400 files going back years | One safe click; visible proof nothing was lost |
| **The Desktop Piler** | Desktop is a working surface that silts up weekly | Fast repeat tidies of the same folder; screenshots handled specially |
| **The Occasional Organizer** | Tidies before a backup, handoff, or new machine | Preview + undo confidence; no learning curve |
| **The Ex-Hazel Curious** | Wanted Hazel, bounced off the manual | Sensible defaults, then *light* custom rules |

---

## 3. Core user flow

A single window with three states. No wizard, no steps counter.

```
┌─────────────┐    drop / choose     ┌─────────────┐      Tidy       ┌─────────────┐
│  1. DROP    │ ──────────────────▶  │ 2. PREVIEW  │ ──────────────▶ │  3. DONE    │
│ (empty hero)│                      │  (the plan) │                 │  (receipt)  │
└─────────────┘  ◀── Back/Cancel ──  └─────────────┘  ◀── Undo ───── └─────────────┘
```

1. **Drop.** The empty state is the hero: "Drop a folder to tidy." Also: a `Choose Folder…` button and quick-access chips for previously granted folders (Downloads, Desktop, …). Dropping or choosing a folder *is* the sandbox permission grant — no permission dialogs.
2. **Preview.** Sortbot scans instantly (direct filesystem enumeration — never Spotlight) and shows the plan: category groups with file counts, expandable to individual files, each with a source → destination line. Everything is opt-out-able via checkboxes at the category or file level. Unmatched files are shown honestly in an "Unsorted — will not move" group. The primary button reads exactly what it will do: **"Tidy 214 Files."**
3. **Done.** A receipt: "Downloads is now tidy — 214 files sorted into 9 folders, 0.8 s." Buttons: `Undo`, `Show in Finder`, `New Tidy`. The tidy is journaled; undo works now or weeks later from History.

**Repeat use** (the retention loop): reopening the app shows recent folders as chips (up to 5, LRU-evicted) with a one-click `Tidy again` that jumps straight to a fresh preview. A chip's context menu removes it, deleting its stored bookmark and profile.

---

## 4. Feature specification — Phase 1: core

### 4.1 Scanning & categorization
- **Direct enumeration** via `FileManager`/`NSDirectoryEnumerator` with UTType-based classification. No Spotlight dependency (Folder Tidy's documented silent-failure mode).
- **16 kind rules ship in the rule list**, enabled, in a priority order (first match wins) that resolves the overlaps below. They are ordinary rules: editable, reorderable, deletable, restored by Restore Default Rules. The shipped order is the one that keeps a `.psd` out of Images; a user who reorders them takes that on, which is why the list says so:

  | # | Category | Matches (examples) | Default subfolder |
  |---|---|---|---|
  | 1 | Screenshots | image + name pattern (`Screenshot`, `CleanShot`, `Zrzut ekranu`, localized) | Screenshots |
  | 2 | Design | psd, ai, sketch, fig, xd, afdesign, indd | Design |
  | 3 | Images | public.image (jpg, png, heic, webp, raw…) | Images |
  | 4 | Videos | public.movie | Videos |
  | 5 | Audio | public.audio | Audio |
  | 6 | PDFs | com.adobe.pdf | PDFs |
  | 7 | Ebooks | epub, mobi, azw3 | Ebooks |
  | 8 | Fonts | public.font, ttf, otf, woff2 | Fonts |
  | 9 | 3D Models | usdz, obj, stl, blend, gltf | 3D Models |
  | 10 | Installers | dmg, pkg, mpkg, iso | Installers |
  | 11 | Apps | .app bundles | Apps |
  | 12 | Spreadsheets | excel, numbers, csv, tsv | Spreadsheets |
  | 13 | Presentations | powerpoint, keynote | Presentations |
  | 14 | Code | source files, json/yaml/xml, notebooks | Code |
  | 15 | Documents | word, pages, txt, rtf, md (explicit allow-list) | Documents |
  | 16 | Archives | zip, rar, 7z, tar, gz | Archives |

  - Screenshots ranked above Images deliberately — the #1 Desktop pain point gets its own bucket.
  - **Priority order guards against UTType conformance traps** (verified against the macOS 26 SDK, pinned by ordering tests in `BuiltInCategoriesTests`):
    - `.psd` conforms to `public.image` and `.ai` conforms to `com.adobe.pdf` → **Design outranks Images and PDFs**.
    - Source files and `.csv` conform to `public.plain-text` → **Code, Spreadsheets and Presentations outrank Documents**, and Documents matches an explicit extension allow-list, never a bare plain-text conformance test.
    - `.epub` and `.usdz` are zip containers → **Ebooks, 3D Models and Installers outrank Archives**.
    - `.ipynb` has no registered UTType and is caught by the extension-fallback layer.
  - Packages (`isPackageKey == true` — `.app` and friends) count as *files* for the move rule; enumeration uses `.skipsPackageDescendants` (never descends into bundles, §4.4).
  - Every rule's folder is editable; nested paths allowed (`Media/Images`). Moving a rule's folder offers to take along the other rules that file into the same folder.
  - There is no separate "category" concept: every rule is conditions → a folder, and several rules may share one folder.
- **Folders inside the source are not moved by default** (only loose files). An option enables recursive tidying of files inside subfolders.

### 4.2 Preview (the differentiator)
- Grouped by destination folder, expandable: `▸ Images (142) → Images/`, expandable to per-file rows with name, size, and destination. Rules that share a folder share one group, titled with their names; a file names the rule that took it on hover. Accepted suggestions and rename-in-place rules keep groups of their own.
- **Per-category and per-file checkboxes** — deselect anything before it moves.
- **Unsorted group** always visible: files no rule matched; they stay put. (Honesty beats a fake 100% success feel.)
- **Conflict badges** shown *in the preview*: name collision at the destination → badge with resolution (default: keep both via ` 2` suffix; per-file override: skip / replace).
- iCloud dataless files badged (`☁︎ will download` or `☁︎ skipped`, per setting).
- Summary bar: "214 of 229 files will move into 9 folders."

### 4.3 Destination
- **Default: in-place** — category subfolders are created inside the source folder itself (no second permission grant, matches the mental model "tidy *this* folder").
- Optional: a different destination folder (chosen via open panel → its own grant), with an optional date-stamped wrapper folder (`Tidied 2026-09-02/`).

### 4.4 Tidy engine & safety
- Same-volume moves are atomic renames; cross-volume falls back to copy-verify-delete, recorded as such in the journal.
- If any individual move fails, that file stays put and appears in the receipt under "Skipped (3)" with reasons. Never a silent partial.
- Never descends into bundles (.app, .photoslibrary, packages).
- Hidden files untouched by default.
- Empty-folder cleanup only when enabled, and only for folders emptied *by this tidy*.

### 4.5 Undo & History
- Every tidy writes a **journal manifest**: per-file source → destination pairs (stored *relative* to bookmarked roots, so undo survives the folder being renamed or moved), conflict renames, copy-vs-move, timestamps, the directories the tidy created, plus security-scoped bookmarks for both trees so undo works after relaunch.
- Undo removes exactly the directories this tidy created — and only once they are empty; a category folder the user has since put their own files into is never deleted.
- `Undo` on the Done screen reverts immediately.
- **History** (toolbar) lists past tidies: folder, date, file count, status — each with `Undo` and `Show in Finder`. Partially undoable states (some files since moved/deleted by the user) are reported per file, never all-or-nothing.
- Journals are pruned manually (`Clear History…`) — never silently.

### 4.6 Exclusions
- **Ignore list**: drag files/folders in (Settings → Exclusions), or right-click → "Never move this" directly in the preview.
- **Pinned tag**: files with a chosen Finder tag (default: none; user picks e.g. 📌) are always left alone.
- Glob-style name exclusions for power users (`*.tmp`, `~$*`).

### 4.7 Custom rules (light, sentence-based)
- A rule is a sentence, built from menus — not a predicate editor:
  > Move **[PDFs ▾]** **[whose name contains ▾]** "**invoice**" **[older than ▾]** **[30 days ▾]** to **[Finance/Invoices]**
- Conditions: kind, extension, name contains/begins/ends, date created/modified/added (relative), size, an image's width or height in pixels, Finder tag. Multiple condition rows = AND; that's the ceiling (no nested OR groups in 1.0).
- **Image size** (added 2026-10-05): "narrower / wider / shorter / taller than *N* px", measured as displayed — after the camera's orientation tag, so a portrait phone photo is taller than wide. "Smaller than 800×600" is narrower than 800 and shorter than 600. Sizes are read from the image header (ImageIO, nothing decoded; a millisecond or two for a phone's HEIC) only for local images the plan will consider, and only when an active rule for that folder uses a size clause; the scanner remembers each file's size by its identity on the volume (device and inode, from the same `stat()` that checks the dataless flag), validated by modification time to the nanosecond and length, so a watched folder's refreshes do not read them again; up to 50,000 files (about 16 MB, measured), making room from files the current scan has not touched, and never remembering a read that failed outright. A file with no readable size — not an image, damaged, a header claiming zero pixels, or still in the cloud (by its cloud status *and* the file system's dataless flag) — never matches a size clause, negated or not, and nothing is downloaded to be measured. Limits are strict, like megabytes, so "at least 1920" is "wider than 1919": the Wallpapers example is written that way, and Fill In may propose that one step for "at least" and "at most" phrasing, and keeps a pixel limit only when the request names its number (not one tied to days, megabytes or a percentage), its side (width or height words, or pixels and resolutions — "800x600", "800 by 600", "800 na 600"), and its direction (below or above), so an invented "wider than 800" cannot sit beside "narrower than 800". The Wallpapers example is named "Wallpapers (1920×1080 or larger)" so its 1919 reads as meant.
- One ordered list, first match wins, holding the shipped kinds, the example rules and the user's own alike; drag to reorder. The shipped list puts the (disabled) specific examples first, the kinds next, and "Large files" last, so it only catches what no kind took.
- Conditions are all-of by default; "A file must fit: any of these" makes them any-of — what a kind like Fonts needs (a font type, or one of a list of extensions).
- Ships with 2–3 disabled example rules users can enable or copy.
- **Designed for scoping from day one:** there is one rule list, in one priority order, and each rule says which folders it applies to — every folder, or a chosen set. A folder's rules are the list narrowed to the ones it is given, so per-folder profiles (§5.3) are purely additive and a rule can never become two diverging copies.

### 4.8 App shape & system integration
- **Menu-bar resident from 1.0.** The app lives in the menu bar via `MenuBarExtra` — **the icon is visible whenever the app is running** (watching adds a badge); removing the icon (⌘-drag) or choosing Quit stops everything. It runs with the `.accessory` activation policy; the Dock icon appears dynamically (`NSApp.setActivationPolicy(.regular)`) only while the main window is open. Architecture rationale (including why not a separate helper agent or XPC service) in [05-technical-foundations.md](05-technical-foundations.md) §3.
- **Launch behavior:** a manual launch — including the very first after purchase — always opens the main window in the Drop state. Only a *login* launch starts hidden. Since there is no `WindowGroup` to suppress (below), nothing is auto-presented at all: the app reads `NSApplication.launchIsDefaultUserInfoKey` in `applicationDidFinishLaunching` and opens its window explicitly when the launch was user-initiated, and again on activation/reopen.
- **Launch at login is user-initiated, default off.** Enabling watch mode or a schedule offers to turn it on with a one-line explanation; a toggle lives in Settings → General. `SMAppService.mainApp.status` is the source of truth (the user can revoke in System Settings at any time), and registration failures (e.g. the app not in /Applications) surface inline instead of silently reverting the toggle.
- Scenes: `MenuBarExtra` + `Settings` (⌘,). There is deliberately **no `WindowGroup`** — an accessory app has to control its own activation policy and fronting, so the main window is owned by an `NSWindowController` instead (rationale in [05-technical-foundations.md](05-technical-foundations.md) §3).
- **Finder integration:** drop a folder on the main window, or Finder "Open With" (the app registers as a folder viewer via `CFBundleDocumentTypes`). The Dock icon also accepts drags whenever it is visible — but it is not the primary path, since in the resident-idle state there is no Dock icon.
- **Shortcuts action:** `Tidy Folder (with confirmation)` — its parameter is a `RememberedFolderEntity` (an AppEntity enumerating folders the user has already granted); running it foregrounds the app in Preview for that folder and returns nothing; a never-granted folder returns an error telling the user to open it in Sortbot once. Keeps automation inside the sandbox rules.
- Localized: English + Polish at launch, via String Catalogs (`.xcstrings`). The localized screenshot-name patterns (§4.1) ship as a localized resource list, not hard-coded strings.

### 4.9 Settings (⌘,)
- **General:** destination mode, subfolder recursion, empty-folder cleanup, conflict default, iCloud dataless policy, launch-at-login toggle (default off, backed by `SMAppService.mainApp.status`).
- **Rules:** one ordered list of every rule, shipped and the user's own — toggle, edit, drag, delete — plus Restore Default Rules.
- **Folders:** remembered folders, each with its profile — which rules of the list it uses (Phase 2), the archive sweep, watch mode, grace period, schedules, learned exceptions.
- **Exclusions:** ignore list, pinned tag, name patterns.
- **Pro:** the unlock — free tidies left or unlocked, Buy, Restore Purchases.
- No accounts and no update tab (MAS); Pro is a StoreKit purchase, not a licence key.

### 4.10 Out-of-scope guardrails for 1.0
System folders (~, /, Library, iCloud Drive root, Photos library) are refused with a friendly explanation. (The refusal check runs on the URL *after* a drop is accepted — inspecting URLs during drag validation silently voids the sandbox grant; see [05-technical-foundations.md](05-technical-foundations.md) §2.) Source == destination of another app's live data (e.g. active Xcode project detection via `.xcodeproj` in root) → soft warning, not a block.

---

## 5. Feature specification — Phase 2: extended (also gates the 1.0 release)

Built after Phase 1 is stable, but **1.0 does not ship without them** (release policy, §1). The menu-bar extra itself is Phase 1 baseline (§4.8); these features light it up.

1. **Tidy again, on a schedule** — "Re-tidy Downloads every Friday at 5 pm": a notification with `[Preview]` — *never* an unattended move. Runs in the resident app on bookmarked folders. Notification authorization (a TCC prompt) is requested the first time a schedule or watch notification is configured, with a one-line pre-prompt explanation; a denial gets inline recovery guidance to System Settings, never a dead end. The reminder is a system calendar notification, so it is withdrawn when the user quits (quitting stops everything, §4.8) and registered again at the next launch; one already delivered stays in Notification Centre until the user deals with it, and is cleared only when its folder no longer has a reminder.
2. **Gentle watch mode (opt-in, per folder)** — FSEvents watching from the resident app; grace period (1 h – 3 days, steal Sparkle's "Recents" insight) before a file is eligible; dragging a file back out teaches a permanent exception. Menu-bar icon state + menu ("Desktop: 34 new files — Preview") is the visibility surface. Both are kept by the plan itself, not only by the count: any preview of a watched folder — from the menu bar, a chip, a drop or a reminder — leaves a file still inside its grace period, or one the user moved back, where it is, and says why beside it ("Still settling", with the moment it will be offered; "You moved it back"). A file counts as moved back when it stands where a tidy took one from *and* the file that tidy filed is no longer where it was filed — or under the name the tidy gave it, for a file that was renamed — so a second download of a common name is not mistaken for one. The counts are read again when the next file settles, when the Mac wakes, when a disk mounts and when the clock changes; a folder on a disk that is not connected says so ("Waiting for its disk to be connected") rather than asking to be re-granted, and is watched again when the disk mounts or the folder is granted again.
3. **Folder profiles (per-folder rules)** — every rule applies to every folder by default; a rule can instead be given to chosen folders. A rule is defined once and *assigned*, never copied: a folder ticks or unticks rules of the list, editing a rule changes it in every folder it applies to (the editor says so first), and deleting one names the folders that lose it. There are deliberately no per-folder edits of a rule — two versions of one rule drift apart and nothing on screen says they were meant to be the same. A folder can also change its destination mode and be swept instead of sorted (§5.7). The sentence editor gains one extra selector: *applies to* **[Every folder / Only the folders ticked below]**, with a box per remembered folder; a new rule written from a folder starts given to that folder and goes first in the list, so the kinds do not claim its files ahead of it. The preview always names its rule sources ("Using: every rule", "Rules used for Downloads: 16 of 18") so per-folder differences are never mysterious. Global-by-default deliberately avoids Hazel's blank-slate problem — per-folder depth exists only where the user asks for it. A profile is keyed by a stable folder UUID (the security-scoped bookmark is stored as a value — bookmark data mutates on refresh and can't serve as a key) and also holds that folder's watch/schedule settings (Settings → Folders).
4. **On-device smart categorization** — filename + Vision OCR + on-device models propose categories ("Looks like a receipt → Finance/Receipts"), always as *suggestions in the preview*, never forced. Explicitly local — the anti-Sparkle privacy story. Implementation path: the same Foundation Models guided-generation approach as rule creation (below) — feed filenames/OCR text in, get a typed category suggestion out.
5. **Natural-language rule creation** — type "put invoices older than a month in Finance"; it compiles into a visible, editable sentence rule (transparency > magic). Implementation path: the **Foundation Models framework** (macOS 26, on-device Apple Intelligence LLM) with guided generation — a `@Generable` draft-rule type constrains the model's output to the app's closed rule vocabulary, so the result is always a valid, typed rule rendered in the standard sentence-builder UI for confirmation. The AI is an *input method*; the visible rule remains the contract. Requires an availability check with fallback to the manual builder. **Language decision:** Foundation Models does not support Polish (verified Sept 2026), so NL rule creation is unavailable in the Polish localization — Polish users get the manual sentence builder; gate on `supportsLocale`. Details in [05-technical-foundations.md](05-technical-foundations.md) §7.
6. **Smart renaming per rule** — date prefixes, `Screenshot 2026-09-02 at…` → `2026-09-02 Screenshot`.
7. **Desktop archive sweep** — "Clean"-style dated archive (`Desktop Archive/2026-09/`) as a special built-in rule.

---

## 6. Business model

- **A free download with five free tidies, then a one-time £9.99 unlock** (decision, 2026-09-22). One non-consumable in-app purchase, `com.mateuszkosikowski.Sortbot.unlock`, with Family Sharing on. No subscription, no trial clock: research says users reject subscriptions for utilities, and a count of tidies lets someone judge the app on their own folders at their own pace.
- **Only the Tidy button is gated.** Everything that shows what the app would do, or takes it back, stays free for good: the preview, undo, History, watching and reminders. The paywall appears on the preview the person just approved, so they are asked to pay while looking at exactly what they would get — and dismissing it leaves that preview where it was.
- **What counts as a tidy:** one that moved at least one file. A tidy that moved nothing costs nothing, and a tidy undone in full gives its free tidy back, since it delivered nothing. A partial undo keeps it counted. The count is kept in the app's own state by record ID, so it is idempotent and survives restarts. A state file that has to be started fresh starts the count fresh with it — accepted: an on-device count has nothing to check it against, and the alternative is a server.
- **Whether it is bought is the App Store's answer, never a guess.** The gate waits for StoreKit's first answer before deciding, because assuming "not bought" would show a paying customer the paywall. Restore Purchases is on the sheet and in Settings.
- Privacy label: **"Data Not Collected."** No analytics SDK. Crash reports only via Apple's opt-in system.

---

### Distribution & App Store compliance (decision, 2026-09-02)

**The App Store is the distribution channel for 1.0.** Every feature in §4/§5 has been audited for App Review acceptability:

| Feature | MAS status |
|---|---|
| One-shot tidy on user-granted folders | ✅ Sandbox-native (grants via drop/open panel) |
| Persistent grants, restart-proof undo | ✅ Security-scoped bookmarks with the app-scope entitlement (lifecycle contract in [05](05-technical-foundations.md) §2) |
| Menu-bar residency, hidden Dock icon | ✅ `LSUIElement` accessory apps are accepted |
| Launch at login | ✅ User-opted-in via `SMAppService` — satisfies Guideline 2.4.5(iii) (mandatory: never auto-register) |
| Watch mode / schedules (Phase 2) | ✅ FSEvents on bookmarked folders, in-sandbox (verified) |
| Notifications, Shortcuts action | ✅ Standard frameworks, standard consent |
| On-device AI (Foundation Models, Vision) | ✅ No entitlement needed; verified working in-sandbox |
| Free download, one non-consumable unlock via StoreKit, restore offered, no accounts, no server of our own | ✅ Simplest possible review posture (Guideline 3.1.1) |

**Deferred — would not pass (or fit) App Review, parked on a non-MAS candidate list, not in 1.0:**
- Whole-Mac / cross-folder organization without per-folder grants (Hazel-style FDA workflows) — FDA cannot widen a sandbox.
- Cleaning arbitrary system locations, app-uninstall sweeps, Trash management by age/size.
- Anything requiring a non-sandboxed helper or script execution.

**Dual-release decision is explicitly deferred:** whether to later ship a second, Developer ID–signed direct build (unlocking the non-MAS list) is a post-1.0 business decision. To keep that door open cheaply, distribution-specific capabilities live behind a small capability layer from day one — feature code asks "can I?", not "am I the MAS build?" — so a direct-distribution target would be additive, not a fork.

## 7. Success metrics (self-measurable without telemetry)

Because there is no telemetry, success is measured via App Store metrics and reviews:
- Ratings ≥ 4.7★ with "preview"/"trust"/"undo" appearing organically in reviews.
- Refund rate below MAS category norm.
- Review complaints about lost files: **zero tolerance** — any such report is a P0.

---

## 8. Risks

| Risk | Mitigation |
|---|---|
| Sandbox blocks a planned interaction | Every flow was designed sandbox-first (drop/open-panel = grant); see [05-technical-foundations.md](05-technical-foundations.md) |
| Preview on 50k-file folders is slow | Enumerate + classify off-main with streaming UI; category counts appear progressively; target < 2 s for 10k files |
| iCloud dataless edge cases corrupt trust | Explicit per-file badges + conservative default (skip dataless unless user opts in) |
| Crowded low-end market | Differentiation is preview UX + Tahoe-native design; ship screenshots that show the preview |
| macOS updates break behavior | Minimal API surface, no private APIs, no Spotlight dependency; CI on beta seeds |
| Release gated on the full feature set → long time-to-market, scope creep | Phases are hard milestones with the feature list frozen in this spec; TestFlight beta from end of Phase 1; anything not in §4/§5 goes to a post-1.0 list |
| Signature glass morph relies on under-documented behavior (`glassEffectID` on glass buttons) | Week-1 spike; documented fallback is the `.materialize` glass transition |
| Menu-bar scene mechanics misbehave at runtime (policy switching, `openWindow` from accessory, `SMAppService` under MAS) | Day-1 throwaway spike app before any product code ([05](05-technical-foundations.md) §3) |
