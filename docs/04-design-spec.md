# Sortbot — Visual Design Specification

Target: macOS 26+ (Liquid Glass native, no fallbacks) · SwiftUI, macOS 26 SDK
Companion docs: [02-macos26-design-research.md](02-macos26-design-research.md) · [03-product-spec.md](03-product-spec.md)

---

## 1. Design intent

Sortbot should feel like a **native macOS 26 system utility Apple forgot to ship**: one calm window, standard glass chrome, a single accent used with intent, and typography doing the hierarchy work. The wow moment is not decoration — it's the preview reorganizing itself with a fluid glass morph when the user hits Tidy.

Three words: **calm, honest, fluid.**

Anti-goals: dashboard-y density, decorative gradients, custom chrome, tinted everything, onboarding screens.

---

## 2. Window anatomy

One main window, standard traffic lights, unified toolbar, hidden title (the content states the context).

```
┌──────────────────────────────────────────────────────────────┐
│ ● ● ●                                    (⟲ History) (⚙ ) │  ← system toolbar, glass pods
│                                                              │
│                                                              │
│                        CONTENT LAYER                         │  ← opaque window background
│                 (drop zone / preview / receipt)              │
│                                                              │
│                                                              │
│              ╭──────────────────────────────╮                │
│              │      floating action bar     │                │  ← Liquid Glass layer
│              ╰──────────────────────────────╯                │
└──────────────────────────────────────────────────────────────┘
```

- **Window:** an `NSWindowController`-owned window (see §9), min 780 × 520 pt under the toolbar — one minimum for every layout (`MainWindowLayout.minimumSize`) — resizable (preview state benefits). Each layout has an ideal size the window grows to when the user switches to it; Ledger and Classic open at 780 × 560 pt. At the minimum size only the Preview list compresses and scrolls; the summary, destination line, and action bar are fixed-height. (The hosting view's `sizingOptions = [.minSize]` derives the window's minimum from SwiftUI's `frame(minWidth:minHeight:)` and adds the toolbar's height, so the content is never squeezed under the toolbar.) The window drags by its title bar only — `windowBackgroundDragBehavior` is a whole-scene modifier and would make Preview-list drags ambiguous, so it is not used.
- **Toolbar:** two trailing items only — History (`clock.arrow.circlepath`) and Settings shortcut (`gearshape`) — separated from nothing else; monochrome; grouped on one glass pod (the macOS 26 default for adjacent items; `ToolbarSpacer` exists to split, which we don't need). No leading toolbar items; `.navigationTitle` shows "Sortbot" in the Drop state and the folder name once loaded, with `.navigationSubtitle` ("Downloads · 1,429 items").
- **Glass layer:** exactly one custom glass element per state (see §4) inside a single `GlassEffectContainer`. Everything else is standard components.
- **Content background:** default window background (opaque). No full-window material, no glass on content — per HIG.

---

## 3. Foundations

### 3.1 Typography — system all the way
SF Pro via semantic styles only. No bundled fonts, no fixed point sizes in code.

| Role | Style | Rendering (approx.) |
|---|---|---|
| Hero title (Drop state) | `.title` semibold | 22 pt |
| State heading (Preview summary) | `.title2` semibold | 17 pt |
| Category row title | `.body` medium | 13 pt |
| File rows, controls | `.body` | 13 pt |
| Counts, metadata, paths | `.callout` / `.caption` + `.secondary` | 12 / 10 pt |
| Big numbers (receipt: "214") | `.system(.largeTitle, design: .rounded)` semibold | 26 pt, rounded — the one expressive touch |

Numbers in summaries use `.monospacedDigit()` so counts don't jitter while scanning streams in.

### 3.2 Color
- **Accent — "Tidy Mint":** seafoam mint-teal. Light: `#3EBFA5` · Dark: `#4AD6BA`. Defined in the asset catalog as the app accent color; used **only** for: the primary action (`.glassProminent` picks it up automatically), selection states, the `isTargeted` drop highlight, and the receipt checkmark.
- Everything else: semantic system colors (`.primary`, `.secondary`, `Color(nsColor: .windowBackgroundColor)` etc.). Category icons are monochrome `.secondary` — **not** a rainbow of per-category colors; color must keep meaning "action/selection," and a colorful list would fight the accent.
- Destructive (`Replace` conflict choice, `Clear History…`): system red, `role: .destructive`.
- Full dark mode support falls out of semantic colors; the accent has an explicit dark variant (above).

### 3.3 Spacing, shape, and layout
- 8 pt grid; 4 pt fine adjustments. Window content margins: 20 pt.
- Corner radii: `.continuous` always; nested elements (drop zone card, preview list container) use `ConcentricRectangle(corners: .concentric(minimum: .fixed(8)))` against a `.containerShape(.rect(cornerRadius:))` ancestor. (The beta-era `.containerConcentric` spelling was renamed before release — verified against the macOS 26 SDK.) Freestanding fallbacks: 16 pt (large cards) / 10 pt (rows) / `Capsule` (chips, buttons).
- Control sizes: Tahoe defaults (`.regular`, primary action `.large`). Never compressed.

### 3.4 Iconography
SF Symbols only, monochrome, `.medium` weight — apart from the drop card, which shows the app icon:

| Concept | Symbol |
|---|---|
| App concept / drop | the app icon, with a mint `plus.circle.fill` while targeted (Classic: `folder`, `folder.badge.plus` while targeted) |
| Tidy action | `wand.and.sparkles` |
| Undo / History | `arrow.uturn.backward` / `clock.arrow.circlepath` |
| Categories | `photo`, `camera.viewfinder` (screenshots), `film`, `waveform`, `doc.richtext` (PDF), `doc.text`, `tablecells`, `rectangle.on.rectangle.angled` (presentations), `archivebox`, `shippingbox` (installers), `app`, `chevron.left.forwardslash.chevron.right` (code), `paintpalette`, `textformat` (fonts), `book.closed`, `cube` |
| Unsorted | `questionmark.folder` |
| Conflict / cloud badge | `exclamationmark.triangle` / `icloud.and.arrow.down` |

---

## 4. Screens

### 4.1 State 1 — Drop (the hero empty state)

```
┌──────────────────────────────────────────────────────────────┐
│ ● ● ●   Sortbot                          (⟲) (⚙)        │
│                                                              │
│    ╭┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄╮       │
│    ┆                                                 ┆       │
│    ┆                      ⬡ folder                   ┆       │
│    ┆                     + sparkles                  ┆       │
│    ┆                                                 ┆       │
│    ┆            Drop a folder to tidy                ┆       │
│    ┆     Files are sorted into neat subfolders.      ┆       │
│    ┆     Nothing moves until you approve it.         ┆       │
│    ┆                                                 ┆       │
│    ┆              ( Choose Folder… )                 ┆       │  ← .glass button
│    ┆                                                 ┆       │
│    ╰┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄╯       │
│                                                              │
│        Recent:  ( ⬇ Downloads )  ( 🖥 Desktop )              │  ← capsule chips
│                                                              │
└──────────────────────────────────────────────────────────────┘
```

- Drop zone: `ConcentricRectangle` card, hairline dashed `.separator` stroke via `.stroke(style: StrokeStyle(lineWidth: 1, dash: [4]))` (`ConcentricRectangle` is not insettable — no `strokeBorder`), transparent fill. **The entire window is the drop target**; the card is just the affordance.
- Drag hover (`isTargeted`): stroke animates to solid accent, fill to accent at 8% opacity, symbol swaps to `folder.badge.plus`, scale 1.02 spring. Reduce Motion → crossfade only.
- Subtitle carries the trust promise ("Nothing moves until you approve it") — the positioning line lives in the UI itself.
- Recent-folder chips: capsule, `.glass` style, icon + name; appear only after first use (never an empty "No recents" row). Click → straight to Preview.
- No onboarding screens anywhere. This screen teaches everything.

### 4.2 State 2 — Preview (the product)

```
┌──────────────────────────────────────────────────────────────┐
│ ● ● ●  Downloads · 1,429 items              (⟲) (⚙)        │
│                                                              │
│   214 of 229 files will move into 9 folders                  │  ← .title2, live-updating
│   Destination: Inside "Downloads"  (change ▾)                │  ← .callout .secondary
│                                                              │
│  ┌────────────────────────────────────────────────────────┐  │
│  │ ☑ ▸ 🖼 Images                    121 files → Images/    │  │
│  │ ☑ ▾ 📷 Screenshots               31 files → Screenshots/│  │
│  │     ☑ Screenshot 2026-08-30….png    3.1 MB             │  │
│  │     ☑ CleanShot 2026-09-01….png     1.2 MB  ⚠ keep both│  │
│  │     ☐ Screenshot-mockup-KEEP.png    2.0 MB             │  │
│  │ ☑ ▸ 📄 PDFs                       37 files → PDFs/      │  │
│  │ ☑ ▸ 📦 Installers                  8 files → Installers/│  │
│  │   ▸ ❓ Unsorted — won't move      14 files              │  │
│  └────────────────────────────────────────────────────────┘  │
│                                                              │
│              ╭───────────────────────────────╮               │
│              │ ( Cancel )   (✨ Tidy 214 Files) │            │  ← glass action bar
│              ╰───────────────────────────────╯               │
└──────────────────────────────────────────────────────────────┘
```

- Plain `List` (content layer, no glass), section-less, disclosure rows; scrolls **under** the toolbar and under the floating action bar (`.scrollEdgeEffectStyle(.soft, for: .bottom)` keeps legibility).
- Category rows: checkbox · monochrome symbol · name (`.body` medium) · count + destination (`.secondary`). File rows indented: checkbox · name · size · badges.
- Badges: `⚠ keep both ▾` (conflict; menu: keep both / skip / replace) and `☁︎` (dataless). Text badges, `.caption`, never colored chips — red only if the user chose "replace."
- The summary line re-counts live as checkboxes change; the primary button label mirrors it exactly (`Tidy 214 Files`) — button text is the contract.
- The destination line also names the rule sources — "Using: every rule", or "Rules used for Downloads: 16 of 18", or "Using: the archive sweep for Desktop" — so per-folder differences are never mysterious; clicking it jumps to that folder's profile when the folder differs, and to the Rules tab when it does not. The counts are bare numbers on purpose: "3 of 18" needs no plural form in either language.
- **Floating action bar** — the app's one custom glass element: a capsule `GlassEffectContainer` holding `Cancel` (`.glass`) and `Tidy N Files` (`.glassProminent`, accent, `wand.and.sparkles` icon, `.controlSize(.large)`). Hosted via `.safeAreaBar(edge: .bottom)` — it insets the list *and* extends the bottom scroll-edge effect under the bar (a plain overlay would do neither), which is what keeps content legible as it scrolls beneath.
- Example numbers in this spec are consistent by design (the button label is the contract, so the sample math must add up): 229 items total = 215 matched across 9 categories (121 + 31 + 37 + 8 visible + 18 in the five unshown) + 14 unsorted; one unchecked screenshot → 214 will move.
- Right-click on any file → `Never move this` (adds to Exclusions), `Show in Finder`.
- Scanning is streaming: rows and counts populate progressively; the action bar stays disabled with a subtle progress ring in the button until enumeration completes.

### 4.3 State 3 — Done (the receipt)

```
┌──────────────────────────────────────────────────────────────┐
│ ● ● ●   Downloads                            (⟲) (⚙)       │
│                                                              │
│                                                              │
│                        ◉ ✓ (accent)                          │
│                                                              │
│                     Downloads is tidy                        │
│          214 files sorted into 9 folders in 0.8 s            │
│                                                              │
│              Skipped: 3 files (view details)                 │  ← only if non-zero
│                                                              │
│        ( ⤺ Undo )  ( Show in Finder )  (✨ New Tidy)         │
│                                                              │
└──────────────────────────────────────────────────────────────┘
```

- Checkmark: `checkmark.circle.fill`, accent, drawn with a spring `symbolEffect` (draws on; Reduce Motion → fade).
- `Undo` and `Show in Finder` are `.glass`; `New Tidy` is `.glassProminent` (the forward action stays prominent).
- "Skipped" line appears only when non-zero and expands inline to per-file reasons — failures are never buried.
- After `Undo`: the same screen morphs to "Restored 214 files" with a `Redo Tidy` option.

### 4.4 History (sheet)

Toolbar `⟲` opens a sheet (standard glass sheet):
- Rows: folder name + icon, relative date, "214 files", status (`✓ done` / `⤺ undone` / `partial`), trailing `Undo` button per row; `Show in Finder` in the row's context menu.
- Footer: `Clear History…` (destructive, confirmed).
- Empty state: `ContentUnavailableView("No tidies yet", systemImage: "clock.arrow.circlepath")`.

### 4.5 Settings (⌘,)

Standard `Settings` scene, `TabView` with five tabs, each a `Form` + `.formStyle(.grouped)` except Rules:
1. **General** — destination mode (in-place / custom folder), include subfolders, remove emptied folders, conflict default, iCloud file policy, launch-at-login toggle.
2. **Rules** — a `List`, not a `Form` (only a List turns `onMove` into drag-to-reorder): one ordered list of every rule — the sixteen shipped kinds, the example rules and the user's own — each row a checkbox, its name, the sentence it reads as, Edit and Delete. `+ Add Rule…` opens the sentence builder in a sheet (with a free-text field that compiles via on-device Foundation Models); its destination field suggests folders already in use, and moving a rule's folder offers to take along rules sharing the old one. Restore Default Rules… sits under the list, behind a confirmation.
3. **Folders** — one list of remembered folders, each saying how many rules it uses ("uses every rule", "Rules used: 16 of 18", "Swept into dated folders"); each row opens that folder's profile: every rule of the list with a checkbox for whether this folder uses it, an Edit that changes the one rule everywhere it applies, and Add Rule… for a rule given to this folder; the archive sweep; watch mode toggle, grace-period picker (1 h – 3 days), schedule rows ("Re-tidy Downloads every Friday 5 pm"), learned exceptions. The Rules tab says on every row which folders the rule applies to ("Every folder", "Downloads and Desktop", "No folder"), and Delete asks first, naming them. Every folder starts using every rule — narrowing is progressive disclosure, never a blank slate.
4. **Exclusions** — ignore list (drag-in well + list), pinned-tag picker, name patterns.
5. **Pro** — where the unlock stands (free tidies left, used up, or unlocked), with Buy and Restore Purchases: the one place to buy without first running out of free tidies. Last, so the tabs that set the app up come first.

No custom styling at all in Settings — pure system forms.

### 4.6 Menu bar extra (resident presence)

The app lives in the menu bar from 1.0 (`MenuBarExtra`, `.window` style — a chromeless anchored glass panel; note this is a SwiftUI panel, *not* a pull-down menu, so rows are plain buttons and there are no system menu key-equivalents):

```
        ┌────────────────────────────────┐
        │  🗂 Sortbot                 │
        │                                │
        │  ⬇ Downloads      34 new files │
        │     ( Preview… )               │
        │  🖥 Desktop            watching │
        │                                │
        │  ─────────────────────────────  │
        │  ( Open Sortbot )           │
        │  ( Pause Watching )            │
        │  ( Settings… )   ( Quit )      │
        └────────────────────────────────┘
```

- **Icon:** template (monochrome) `folder` glyph; a subtle dot badge when a watched folder has pending files past its grace period. No animation, ever.
- **Visibility rule (canonical, see 05 §3):** the icon is visible whenever the app is running; watching adds the badge; removing the icon (⌘-drag) is equivalent to Quit (`Quit` stops everything; quit-means-stop is the contract).
- Rows are status + one action (`Preview…` opens the main window in Preview state for that folder). The Settings row uses `SettingsLink` (the legacy selector path doesn't work from SwiftUI). No management UI in the panel — that's what Settings and the main window are for.
- The Dock icon appears only while the main window is open (`.accessory` ⇄ `.regular` activation policy); the app launches hidden at login as a self-registered login item.

### 4.7 Edge & error states
- **Refused folder** (system/root/library): shake-free inline card — `xmark.octagon` + "Sortbot can't tidy system folders" + one-line why. Never a modal alert.
- **Empty folder dropped:** "Nothing to tidy here — this folder has no loose files." + `Choose Another`.
- **All files unmatched:** preview shows only the Unsorted group and the primary button reads `Nothing to Tidy` (disabled) — the app never fakes usefulness.
- **Mid-tidy failure:** proceeds through remaining files, then the receipt reports Skipped with reasons. The journal records exactly what happened.

---

## 5. Motion

Motion is the signature — one idea used three times, all via glass morphing / spring physics, all respecting Reduce Motion:

1. **Drop → Preview:** the dashed drop card morphs into the list container (`matchedGeometryEffect` — these are two container views, not list rows, so this is safe); rows cascade in with a 20 ms stagger (cap at 12 rows, rest appear instantly).
2. **Tidy:** the list condenses toward the receipt (opacity + offset — **no per-row matched geometry**: macOS `List` is `NSTableView`-backed with cell reuse, so row morphs are unreliable) while the action bar morphs into the receipt checkmark via `glassEffectID`. Target ≤ 600 ms; files are moving on disk during it. **If execution outlasts the morph** (large or cross-volume tidies — 10k files ≈ 1.2 s measured), the receipt holds a determinate progress state until the journal closes, then completes.
3. **Undo:** the same animation reversed.

Week-1 spike: `glassEffectID` morphing is documented only alongside `glassEffect(_:in:)` — verify it actually fires on `.glass`-styled buttons; the documented fallback is the `.materialize` glass transition (also captured in 03 §8 risks).

Everything else uses default system transitions. No looping, ambient, or idle animation anywhere.

---

## 6. App icon

Supplied artwork: a smiling robot holding a yellow folder — the subject (files
being sorted) rather than an abstract logo.

- **No plate of its own.** macOS 26 draws the rounded-rect plate, so the artwork
  ships on transparency; a baked-in rim would sit inside the system's own. The
  source (`docs/icon-artwork-source.png`) is cut out of its white background by
  isolating the coloured artwork and filling its interior, which keeps the white
  sparkle and text lines inside the folder, then trimmed to the artwork bounds
  and centred on a square canvas with a 6% margin.
  The November 2026 icon replaced that artwork; its layer lives only in
  `Resources/AppIcon.icon` and that source now describes the earlier one.
- **Format:** an Icon Composer `AppIcon.icon` in `Resources/`, one layer of robot
  artwork on a solid green fill, which the system renders for light, dark and tinted
  appearances. An `.xcassets` is still needed for the AccentColor colorset. The
  earlier `AppIcon.appiconset` is gone; keep only one of the two, since the
  basename `AppIcon` must match `ASSETCATALOG_COMPILER_APPICON_NAME`.
- **A copy in TidyUI.** The drop card draws `Modules/TidyUI/Sources/TidyUI/Resources/AppIconArt.png`
  (the `.icon`'s layer, transparent, padded to a 512 px square), so previews and `RenderWindowTests` show the icon too.
  Replace it whenever the icon changes.
- **Verified** to compile into `AppIcon.icns` plus all 11 catalog entries up to
  1024 px, and to stay legible down to 16 px on light and dark backgrounds.

## 7. Accessibility checklist

- All information conveyed by color (conflict, selection, accent) has a text or symbol pairing.
- Contrast: text on glass relies on system vibrancy; custom accent text combinations checked at ≥ 4.5:1 in both modes.
- Reduce Transparency / Increase Contrast / Reduce Motion: only system components + documented motion fallbacks → automatic compliance; verify each release.
- Full keyboard path: Tab order Drop → chips → toolbar; Space toggles preview checkboxes; ⌘↩ triggers Tidy; ⌘Z = Undo (also post-tidy); Esc = Cancel/Back. (Shortcuts live with the main window — an `.accessory` app has no main menu while the window is closed; ⌘Z maps to the journal undo via `CommandGroup(replacing: .undoRedo)`, not `NSUndoManager`.)
- VoiceOver: category rows announce "Images, 142 files, will move to Images, checked"; the primary button announces its live label; receipt announces the summary once.
- Dynamic Type: semantic styles scale; the window grows with content, list rows never truncate destinations (middle-truncate paths).

---

## 8. Copy & tone

- Verbs on buttons, always with the object: `Tidy 214 Files`, never `OK`/`Proceed`.
- Honest, quiet, zero exclamation marks. The app states facts: "Downloads is tidy." "3 files skipped."
- Trust language recurs in-place, not in marketing screens: "Nothing moves until you approve it." / "Reversible any time from History."
- Localized launch languages: English, Polish; scan copy for concatenation-unsafe strings from day one.

---

## 9. Implementation map (design → API)

| Design element | API |
|---|---|
| Window | `NSWindowController` hosting `MainWindowView` in an `NSHostingView`; minimum 780 × 520 under the toolbar, from SwiftUI's via `sizingOptions = [.minSize]`; `show()` = `setActivationPolicy(.regular)` → `showWindow` → `makeKeyAndOrderFront` → `NSApp.activate()`; back to `.accessory` in `windowWillClose`. (Not a `WindowGroup` — an accessory app must control policy and fronting itself; see [05](05-technical-foundations.md) §3.) |
| Toolbar pods | `.toolbar { ToolbarItem… }`, monochrome symbols |
| Folder title/subtitle | `.navigationTitle` / `.navigationSubtitle` |
| Drop target | `.dropDestination(for: URL.self)` on the root view + `isTargeted` |
| Drop card / list container corners | `ConcentricRectangle(corners: .concentric(minimum: .fixed(8)))`, `.containerShape(.rect(cornerRadius:))` |
| Action bar | `.safeAreaBar(edge: .bottom)` hosting `GlassEffectContainer` + `.buttonStyle(.glass)` / `.glassProminent` + `.glassEffectID` |
| Scroll legibility under bars | `.scrollEdgeEffectStyle(.soft, for: .bottom)` (extended under the bar by `safeAreaBar`) |
| Tidy/undo morphs | `matchedGeometryEffect` (containers only), `glassEffectTransition(.matchedGeometry)`, fallback `.materialize` |
| Receipt checkmark | `symbolEffect(.drawOn)` (fallback `.bounce`) |
| Empty/error states | `ContentUnavailableView` |
| Menu bar presence | `MenuBarExtra` (`.window` style), template SF Symbol icon |
| Launch at login / residency | `SMAppService.mainApp.register()`, `.accessory` ⇄ `.regular` activation policy |
| Settings | `Settings` scene, `Form` + `.formStyle(.grouped)` |
| History sheet | `.sheet` (system glass), plain `List` |
| Icon | Icon Composer `.icon` asset named `AppIcon` — basename must match `ASSETCATALOG_COMPILER_APPICON_NAME` (a mismatch makes actool exit 0 with no icon); the `.icon` replaces the icon catalog entry, but an `.xcassets` is still needed for the AccentColor colorset |
