# Main window — three design directions

SwiftUI mocks of Tidy Folders' main window, in three directions, with every state of the window in each. They are views only. There is no dependency on the app's modules: every mock runs on the static sample plan in `SampleData.swift`, so the package builds on its own and cannot drift into the product.

The sample plan adds up, because the button label is the contract. Downloads holds 144 items: 131 match across six groups, 9 are unsorted and 4 are skipped. Three are unticked, so 128 move into 7 folders (two dated screenshot folders plus five category folders). The receipt reports 126 moved and 2 skipped mid-tidy. Images has 48 files, to test density.

## What is wrong with the current window

Read from `MainWindowView`, `DropView`, `PreviewView`, `ReceiptView` and the spec.

1. **Every state except Preview is the same template.** Drop, Scanning, Done, Undone and Failure are each a centred SF Symbol, a title, one line and a button. They read as placeholders. Nothing carries from one state to the next, so the morph the spec calls its signature (drop card → list → receipt) has nothing to morph between.
2. **The Drop state is a large empty rectangle.** The dashed card is `maxWidth/maxHeight: .infinity`, and its hairline `.separator` dash nearly disappears. The 34 pt light folder glyph is small for a hero. The recent-folder chips sit in a plain `HStack` that doesn't wrap, so a fifth chip or a Polish name runs off the edge.
3. **Scanning is a spinner.** The spec asks for streaming counts and rows that fill in, so the preview *arrives*. Today there is a `ProgressView` and "Reading Downloads…", then the plan appears all at once.
4. **The Preview header is a paragraph of grey.** Up to six stacked lines — summary, destination, notice, caution, rule sources, "Looking for anything worth suggesting…" — mostly in `.callout .secondary`. The one sentence that matters ("214 of 229 files will move into 9 folders") is only a `.title3` sentence; its numbers carry no weight. The project caution is orange text with no container, so it reads as a typo in colour.
5. **The plan has no overview, and exceptions are buried.** Every group opens expanded (collapsed is what gets stored), so with 142 images you scroll 142 rows to reach PDFs. The files that actually need a decision — a name clash, a download, a suggestion, an unticked file — are scattered among hundreds of ordinary rows. Nothing tells you the plan's shape at a glance.
6. **Rows are uneven and have no columns.** A file row can be one, two or three lines (destination line, suggestion row with two buttons). Its badges — the conflict menu in lowercase ("keep both"), an icon-only cloud, the size — sit in no fixed column, so the eye can't run down the list looking for exceptions. Group headers have no category icon although spec §3.4 defines one for each. "121 files → Images/" competes with the group name for attention.
7. **Group rows are Section headers.** A checkbox and a hand-drawn chevron live inside an `.inset` list's section header, whose small, grey, sticky styling fights the bold title.
8. **"Will move" and "stays" look the same.** Unsorted and Skipped are just more sections. Nothing sets what moves apart from what stays.
9. **The receipt isn't a receipt.** A check mark, a sentence and two buttons, with no record of where anything went. Spec §4.3 has three buttons (Undo, Show in Finder, New Tidy), but Show in Finder is missing. The one expressive typographic touch the spec allows — rounded large numerals — is unused. Undone is missing spec §4.3's "Redo Tidy".
10. **The accent fails contrast, and the window doesn't match the icon.** Tidy Mint `#3EBFA5` with a white label measures 2.3:1. As a mark on white it is also 2.3:1, under the 3:1 that graphics need. It is also almost absent from the window. Meanwhile the app icon is a blue folder with coloured sheets, and nothing in the window echoes it.
11. **Polish copy breaks on real folder names.** `"%@ is tidy" = "%@ jest uporządkowany"` produces "Pobrane jest uporządkowany". "Pobrane" is plural and "Biurko" is neuter, so the sentence has to name the folder as a folder: "Folder „Pobrane” jest uporządkowany". The same applies to "%@ wrócił…", "Odczytywanie %@…" and "Porządkowanie %@…". The mocks use the corrected forms.
12. **Density at the default size.** At 640 × 520 a header of five lines leaves room for about 12 list rows.

## What the mocks share

- **A mint split by job** (`Shared/Theme.swift`):
  - "Ink" mint `#12806A` (dark `#3CCBAE`) for links, checkboxes and selection. It is 4.9:1 on white.
  - "Fill" mint `#12806A` / `#148A72` for the one prominent button. White on it is 4.9:1 in light and 4.3:1 in dark.
  - Brand mint `#1E9C84` / `#4AD6BA` only for large marks: the receipt check and the drop-target rim.

  Worth adopting whichever direction wins.
- **Glass only in the navigation layer:** toolbar pods, the action bar's buttons (`.glass` / `.glassProminent` in a `GlassEffectContainer`), chips and sheets. Lists, tables, the tile field and the receipt are content, on the opaque window background. Bars use `.safeAreaBar` so content scrolls under them with the scroll-edge effect. No glass sits on glass: the action bars are glass buttons, not buttons inside a glass capsule.
- **Typography:** semantic styles throughout. Counts that matter use rounded, monospaced numerals (`Font.count`), so a live count never jitters.
- **Accessibility:**
  - Every icon-only control has a label and a help tag.
  - Nothing is conveyed by colour alone: Replace is red *and* says "Replace", and the caution has a glyph and words.
  - Motion respects Reduce Motion.
  - The tile field in Before & After is one VoiceOver element with a summary; its files are reachable in the tree beside it.
- **Polish:** every mock reads its copy from `MockStrings`, which has English and Polish with correct Polish plural forms (1 plik / 2 pliki / 5 plików). Preview and Done each have a Polish `#Preview`.
- **Window chrome is drawn:** a bare view in the canvas has no title bar, so `MockWindow` draws the traffic lights, title, subtitle and the History/Settings glass pod. In the app these come from `.navigationTitle`, `.navigationSubtitle` and `.toolbar`.

---

## Direction A — Ledger

*The current layout, executed properly.* One column: the summary, the facts, the plan, and the floating action bar. The plan reads like a ledger. There is one bold line per destination folder. Under it, only the files that need a decision are shown inline: the name clash with its Keep Both / Skip / Replace menu, the download, the suggestion, the unticked file. Everything ordinary folds into a single line that still names a few files ("IMG_4401.HEIC, IMG_4402.HEIC, IMG_4403.HEIC and 42 more — Show All 48").

**What it improves**
- 144 files read as six group lines plus the nine that matter. Density at 200+ files is solved by folding the ordinary, not by hiding the exceptional.
- The summary is numbers ("**128** files will move into **7** folders") with "16 files stay where they are" beside it. Destination and rule sources collapse into one quiet line of two menus.
- The caution is a proper banner, in words, with a glyph.
- Rows have a fixed anatomy. The first line always scans the same way (checkbox, kind glyph, name, badge column, size). Anything unusual about where a file lands goes on a second line.
- Scanning and Tidying reuse the Preview's layout: rows fill in while reading and tick off while moving.
- The receipt lists where everything went, with dotted leaders, keeps the skipped files visible with reasons, and has Undo, Show in Finder and New Tidy.

**What it costs**
- Very little: it fits today's 640 × 520 window, `MainViewModel` and `PreviewView`'s structure.
- It is still a list. It shows the plan well but doesn't show the *idea* of the app.
- Folding the ordinary files is a new behaviour, and it needs a clear rule: fold when a group has more than N files; always show exceptions.

**Handles best:** Preview at any size, Scanning, Done.

Files: `DirectionA_Ledger/`.

## Direction B — Workbench

*A split view for people with big folders.* A floating sidebar is the plan's table of contents: every destination folder with its count, what stays put, and "Needs a look", a review queue of the six files where the app made a choice for the user. The detail is that queue, or a `Table` of the selected folder's files with a "Lands as" column. The actions sit bottom right in every state (Choose Folder…, Tidy 128 Files, New Tidy), so the forward action is always in the same place.

**What it improves**
- It scales furthest: a 48-file folder or a 1,400-file one is a native, sortable `Table`.
- The review queue is the clearest answer to "what do I actually need to check?". A suggestion becomes a segmented choice between the rule's folder and the suggested one ("PDFs | Receipts"), so accepting one is a visible, reversible decision.
- Destination and rules are pinned at the foot of the sidebar, always in view.
- In the Drop state the sidebar holds the granted folders with what each is waiting for ("34 new", "Tidied 3 days ago"). Repeat use — the spec's retention loop — becomes first-class.
- The receipt is a full log (File → Now in).

**What it costs**
- It is the heaviest of the three, closest to the "dashboard-y density" the spec lists as an anti-goal, and it needs a wider window (820 × 560).
- The sidebar changes meaning between states: folders before a folder is open, categories after.
- Per-group toggles live in the detail header rather than beside each category.
- Opening on the review queue rather than the whole plan is a product decision, not just a visual one.

**Handles best:** Preview at scale, Tidying (the live log), Done (full log).

Files: `DirectionB_Workbench/`.

## Direction C — Before & After

*The mess beside the order it will become.*
- **Now** (left): the folder as it is, one small tile per loose file in its real, jumbled order. The 16 that stay are outlined, the six worth a look are dotted, and the Xcode project is ringed in the caution colour.
- **After** (right): the tidy tree, drawn as Finder will draw it, with the app icon's blue folders and files under the names they will have ("2026-09-22 Screenshot.png", "report 2.pdf").

Selecting a folder on the right lights up its files in the mess. Each state tells the same story in the same two panes:
- **Scanning:** the mess assembles tile by tile.
- **Tidying:** the left empties as the right fills.
- **Done:** only the 18 files that stayed remain on the left, each there for a reason.
- **Undone:** every tile returns.
- **Drop:** a ghost of the tidy tree teaches the app with no onboarding.

**What it improves**
- It makes the product's promise visible: *you see exactly what will happen before it does.* Nobody reads this window and wonders what "Tidy" will do.
- The plan's shape is visible at a glance (how much moves, how much stays, where the exceptions are), which no list gives you.
- It connects the window to the blue app icon. Mint stays the action colour.
- It sets up the signature motion better than any list could: tiles flying into folders is the tidy.
- The right pane uses the Ledger's fold-the-ordinary rule, so it is just as dense.

**What it costs**
- A wider window (840 × 560).
- A custom tile field. For thousands of files it should become a `Canvas`, with tiles shrinking to dots like a waffle chart. The mock uses a `LazyVGrid`.
- A second colour (folder blue) to defend against spec §3.2's "no rainbow" rule. The argument is that blue here *means* "a folder", as it does in Finder.
- The tile field is a summary, not an interface. Its accessibility is one label, and the tree carries the detail.
- More to design and maintain than either other direction.

**Handles best:** Drop (teaches without words), Preview (overview plus detail), Tidying and Done (the story completes), Undone.

Files: `DirectionC_BeforeAfter/`.

---

## Recommendation

**Pursue Before & After, built on Ledger's plan mechanics, and ship it in two steps.**

1. **Ledger's improvements go straight into today's `PreviewView`.** Four changes, all cheap and independent of the layout:
   - fold-the-ordinary groups;
   - the numeric summary header and the single facts line;
   - fixed row anatomy with a badge column;
   - the receipt with leaders, Show in Finder and Redo Tidy.

   Add the mint split and the Polish grammar fix. That alone fixes most of the critique.
2. **Then add the Now pane to the left** and widen the window to about 840 pt. C's right pane is Ledger's list in Finder's clothes, so step 1 is not thrown away.

Why C over the others:
- Tidy Folders' whole differentiation is preview-first trust, and C is the only direction where the preview *looks* like its promise. That matters for trust in use and for App Store screenshots, which the spec's risk table calls out.
- Workbench is the better tool for someone with 1,400 files, but its review-queue idea travels well: it can become a "Needs a look" filter in C's After header.

## Files

```
Package.swift
Sources/MainWindowMocks/
  SampleData.swift            the shared fake plan (numbers add up)
  MockCatalog.swift           every mock at its window size, for the render test
  Shared/
    Theme.swift               colour tokens (the mint split), rounded count font, window sizes
    MockStrings.swift         all copy, English and Polish, with Polish plurals
    GlassCompat.swift         glass / button / checkbox / bar wrappers and their render stand-ins
    WindowChrome.swift        drawn title bar: traffic lights, title, toolbar pod
    PlanPieces.swift          conflict menu, cloud badge, suggestion, caution banner, chips
    RefusedFolderCard.swift   the inline failure
    FlowLayout.swift          wrapping layout for chips
  DirectionA_Ledger/          one file per state + components
  DirectionB_Workbench/       one file per state + window, sidebars, plan pieces
  DirectionC_BeforeAfter/     one file per state + components, status tree
Tests/MainWindowMocksRenderTests/
  RenderMocksTests.swift      renders every mock to PNG, light and dark
```

Each state file has `#Preview` blocks at the real window size: light and dark for every state, and Polish for Preview and Done. The Preview files add density variants: Ledger with Images unfolded, Workbench with the Images and Screenshots tables, Before & After with all 48 images.

## Rendering the mocks to PNG

```
MOCK_RENDER_DIR=/some/dir xcrun swift test --package-path Design/MainWindowMocks
```

This writes `<Direction>-<n>-<State>[-variant]-{light,dark}.png` for every mock. `MOCK_ONLY=Ledger` narrows the run. Without `MOCK_RENDER_DIR` the test is skipped.

Offscreen capture can't draw Liquid Glass, `NavigationSplitView`'s floating sidebar or the scroll-edge effect; it draws some of them as black slabs. It also draws native controls as if their window were inactive. So the test sets `isSnapshotRendering`, and a few wrappers swap in flat stand-ins:
- glass surfaces and buttons;
- the active checkbox;
- `.safeAreaInset` plus a fade in place of `.safeAreaBar`;
- a clipped List in place of the split view's sidebar.

The Xcode canvas never sets the flag and shows the real APIs. Use the PNGs to judge layout, hierarchy, spacing, type and density, and judge glass in the canvas. Sidebar labels and progress bars look grey in the PNGs only because offscreen controls draw as inactive.

## How to view

1. Open `TidyFolder.xcodeproj` (run `xcodegen generate` first if it is not there) — the
   package is listed under **Packages** as `MainWindowMocks`. Or File › Open… and choose
   `Design/MainWindowMocks/Package.swift` to open it on its own.
2. Pick the **MainWindowMocks** scheme and **My Mac** as the run destination.
3. Open any file under `DirectionA_Ledger/`, `DirectionB_Workbench/` or `DirectionC_BeforeAfter/`. The `…Preview.swift` files are the place to start.
4. Show the Canvas (⌥⌘↩). Each `#Preview` is a separate tab at the top of the canvas.

The canvas is live: checkboxes, conflict menus, folds, suggestions and the Workbench sidebar all respond.
