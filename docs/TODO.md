# Sortbot — what is delivered, and what is not

The release policy (spec 03 §1) gates 1.0 on the whole of spec 03 §4 **and** §5.
This file is the ledger against that spec, re-audited feature by feature against
the code on 2026-09-03. It is not a history: work that is done and closed is
recorded once as done, and the reasoning behind it lives in the code comments
where it belongs.

Legend: `[x]` delivered · `[ ]` not delivered · `[~]` partly delivered · `[?]` needs a decision from Mateusz

**Status at a glance:** every feature in spec 03 §4 and §5 is built, and the
fourth code review is closed — 1 Critical, 6 Major, 12 Minor and 9 Nit, one of
them argued rather than obeyed. 2,323 tests, both gate scripts clean, no race
reported in any package under the Thread Sanitizer, and the app cold-launches
and quits cleanly in English and Polish. Nothing is left that is code. The
things in §4 need Mateusz.

---

## 1. Delivered since the audit — the six that were never built

An audit of spec 03 §4/§5 against the code on 2026-09-03 found six features
specified and never built. All six are now done, with tests.

- [x] **The preview says where each file is going** (§4.2). Rows carried name
  and size; the heading answered for the destination, and stopped answering in
  two cases that were both silent — a rule that renames, and a dated rule whose
  files spread across a folder per period. `PlanGroup.destinationDirectory` was
  the first entry's, which is a wrong answer rather than a missing one, and is
  optional now so a caller showing one folder has to ask whether there is one.
  This also closed one of the review's two Criticals, and one of its Majors.

- [x] **A category folds away** (§4.2, and 04 §4.2's disclosure rows). The
  chevron is drawn here rather than left to `Section(isExpanded:)`, whose
  affordance depends on the list style. What is stored is which groups are
  collapsed, so a category appearing after a re-plan arrives open — and a fold
  survives the re-plan that accepting a suggestion causes, which is the only
  thing that makes folding worth doing on a folder big enough to need it.

- [x] **The cloud badge says what will happen** (§4.2). Reaching a group means
  the policy is "download, then move", since the planner skips these outright
  under the other one — so the badge states the outcome instead of the fact that
  a file is in iCloud. Skipped rows carry the same symbol and name the setting
  that decided it. A download still in flight is badged too; it was equally not
  there yet and equally unmarked.

- [x] **Turning on watching or a reminder offers launch-at-login** (§4.8). An
  offer, never an action: the sentence and two buttons appear above the switch
  that raised them, declining is an answer the sheet does not re-ask, and the
  login item is read from the system rather than remembered, since it can be
  revoked in System Settings without telling the app.

- [x] **A reminder carries `[Preview]`, and the permission prompt is
  forewarned** (§5.1). The category is registered at launch rather than beside
  each request: categories belong to the process, and a reminder scheduled by a
  previous run — the ordinary case — would otherwise arrive with no buttons. The
  pre-prompt sits under the switch, read while deciding to flip it; an app that
  puts up its own dialog first has not explained the prompt, it has added a
  second one.

- [x] **A folder files where it chooses, and a rule says how far it reaches**
  (§5.3). Three destination states, not two: following the global setting is not
  filing in place, and a folder that has never been told otherwise picks up later
  changes to the global setting — the rule its rules and categories already
  follow. `Filing` stays the single place that answers where a tidy files and now
  takes the folder, so watching resolves per folder, which also narrows what a
  missing destination costs. A rule's scope is offered where there is a folder to
  narrow to; changing it on a saved rule moves it, new home written first so a
  failed second write cannot lose it.

- [x] **Five free tidies, then a one-time unlock** (spec 03 §6). Only the Tidy
  button is gated; a tidy that moved nothing is free, and one undone in full
  gives its free tidy back. The paywall is a sheet over the approved preview.
  Built on swift-storekit 0.3, which answers whether the unlock is owned and
  provides the purchase and restore buttons; the count lives in `AppState`.

## 2. The fourth code review, closed

1 Critical · 6 Major · 12 Minor · 9 Nit, all closed. Its document is gone with
it, as the three before it went; what it found that is worth keeping is in the
code comments where the fix is. What it turned into:

- **The Critical, and two Majors, were one path: the conflict.** Replace could
  win against a file the same tidy had just moved into place, so two files
  wanting one name — two same-day screenshots under the dated example is
  enough — destroyed each other, and undo put the survivor back under the
  other's name and called the tidy fully undone. The preview's conflict menu
  changed the label and never the name. And Replace deleted what it displaced,
  with nothing in the journal to say so. Now Replace is only ever aimed at a
  file that was there before, an entry carries both its names reserved at
  planning time, the displaced file goes to the Trash with the journal saying
  where, undo brings it back or says where it is, and a replace refuses a file
  that is no longer the one the preview saw. Undo runs last move first.

- **The other four Majors were work that arrived late.** A re-plan reset every
  tick and conflict choice the user had made. A watch refresh that finished
  after watching was switched off put the folder back on the menu bar for good.
  A Finder Open With that launched the app was dropped — and because AppKit
  does not call such a launch a default one, the window never opened either. A
  forgotten folder's reminder went on firing.

- **The Minors worth naming.** A locked file filed across volumes left its copy
  behind. A category folder spelt in another case renamed the file in it on
  every tidy. Two gates could not fail at what they claimed: the smoke test's
  quit was a SIGTERM that skipped `applicationShouldTerminate`, and the
  localisation gate saw App Intents strings only through a hand-kept list.

- **What was argued rather than obeyed.** `/var`, `/etc` and `/tmp` stay off
  the protected list: folders reach it from a panel, a drop or a bookmark, all
  of which hand over the resolved `/private` path, and the end-to-end tests
  tidy real folders under `/var/folders`. `ProtectedLocationPolicy` says so.

## 2a. Watching, reminders and bookmarks, reviewed (2026-10-05)

A review of the three asked "will anything here surprise someone?" and found
nine things that would, all now fixed with tests, and UI tests to keep them so
(`WatchingAndRemindersUITests`).

- **The grace period only changed a count.** Nothing woke when a file
  settled, so a quiet folder said "still settling" for days; and the plan never
  heard of the grace period or the files moved back, so Preview… on "3 files
  ready" moved thirty, the one downloaded a minute ago among them. The planner
  now holds both back (`SkipReason.settling` / `.movedBack`), each folder keeps
  one wake-up for its next file to settle, and wake, mount and clock change
  re-read every watched folder.
- **An ejected disk was "access lost".** Finding the folder again folded "disk
  away" into "grant gone". Watch statuses now carry a condition, and a folder
  out of reach is watched again when the disk mounts. **Re-granting a folder
  did not restart its watch** either: grants, renames and folders reachable
  again now reach every view of the folders (`AppComposition.catchUpWithFolders`).
- **"Moved back" was decided by name.** Any second `invoice.pdf` became a
  permanent exception while the first was still filed; and a file the tidy had
  renamed was never recognised at all. Both are now judged against where the
  tidy filed it, under the folder's lock.
- **Every launch cleared delivered reminders**, and every schedule edit
  cleared other folders'. Requests are now replaced in place and only those of
  folders no longer reminded about are cleared. **Reminders outlived Quit**:
  now withdrawn on the way out and registered again at launch.
- **Reminder applies, and watch configurations, could land out of order** —
  a folder forgotten while the permission prompt was up went on being reminded
  about. Both now run one at a time and read the settings when their turn comes.
  The settings write no longer waits on the prompt either, which had held every
  later edit of the folder unsaved until it was answered.
- **Forgetting a folder made its tidies impossible to undo**, and the advice
  to open it again could never work. Its grant is now kept for History.
- **A refused folder was remembered first**, so a dropped Library sat in the
  chips; and **a folder in the Trash was still watched and tidied**. The Trash
  is a protected location, and the check runs before the grant is kept. A
  folder one folder files into is no longer the first chip.
- The notification delegate is installed in `applicationWillFinishLaunching`,
  as Apple requires, so a tap that launches the app opens its folder.
- Found on the way: the four previews each had their own copy of the skip
  wording (now `SkipWording`), and a vocabulary test failed on any Mac with
  Squeak installed, which declares `.image`. And a folder's *destination*
  that had gone was blamed on the folder filing into it — flagged lost in the
  watch and in the preview alike, and in the watch flipped back and forth for
  as long as the archive stayed gone. Errors now say which folder failed
  (`FolderAccessError.folderID`, `TidyError.destinationRefused`).
- A second review of the fixes found three more, also fixed: watch reads were
  ordered by the wall clock, so a clock set back froze every count; a failed
  read on a settle wake-up left the folder with no wake-up; and a folder
  forgotten mid-tidy could lose the grant the tidy's record was about to need.
  System changes are now let settle for two seconds, and a disk mounting reads
  again only when some watched folder could not be read.

## 3. The smaller things, and the two kept on purpose

- [x] **The example rules demonstrate every clause the builder offers again.**
  Four had none since the builder grew, so the examples had stopped being its
  documentation. `Scans`, `Drafts`, `Small Images` and `Arrived This Week` cover
  them, and a test fails when a clause is added without an example — it caught
  the first draft of Small Images, whose byte count was not a whole number of
  megabytes, so the editor could not have opened the rule meant to show people
  the shape. `newerThan` was the awkward one and earns its place by being about
  *finding* what just arrived rather than filing it away.

- [x] **The Shortcuts action is `Tidy Folder (with confirmation)`**, which spec
  §4.8 has called it all along and which is what it does.

- [~] **Week-1 glass spike, half answered.** `glassEffectID(_:in:)` type-checks
  on a `.buttonStyle(.glass)` button inside a `GlassEffectContainer` exactly as
  on an explicit `.glassEffect()`, so no `.materialize` fallback is needed at
  the API level. Whether the morph *animates* between the two is a visual
  question needing a person watching it. Nothing in the current UI uses the
  morph, so nothing depends on the answer.

- [ ] **Delete `Spikes/MenuBarSpike/`** once nothing else needs re-running. Kept
  deliberately for now: it is the record of how the launch and activation
  findings in docs/05 §3 were obtained, and re-running it is the only way to
  re-check them against a new macOS.

## 4. Needs Mateusz, not more code

- [ ] **Create the unlock in App Store Connect**: a non-consumable with the
  product ID `com.mateuszkosikowski.Sortbot.unlock`, £9.99, Family Sharing
  on, with the English and Polish names from `StoreKit/Sortbot.storekit`.
  Sign the Paid Apps Agreement first; until it is active, sandbox purchases
  fail. A test fails if the StoreKit file and the app's catalogue disagree, so
  change them together.
- [ ] **Set `DEVELOPMENT_TEAM`** in `project.yml`. Until then archives sign as
  "Sign to Run Locally", which cannot go to App Store Connect.
- [?] **Decide the accent colour.** The spec's "Tidy Mint" (#3EBFA5) tints the
  primary buttons; the icon is blue. Move the accent to the icon's blue
  (#2F80F0-ish), or keep mint as a deliberate contrast.
- [ ] **Optional: Dark and Mono icon variants** via Icon Composer, a GUI tool.
- [ ] **Choose and upload the App Store panels.** `scripts/screenshots.sh`
  makes eight, English and light (docs/06); decide whether the Layout menu
  ships — one caption describes it. Before Polish panels ship, read the Polish
  captions, which are a first draft. The faults the first two runs found
  (docs/06) are fixed, and the panels were shot again on 5 October 2026.
- [ ] **Read the Polish UI on screen.** It is verified to *resolve* — every
  string, in the shipped bundle, checked by tests and by a bilingual cold
  launch — but nobody has yet read it for tone, or for text that overflows its
  control.

Then: archive, validate, submit.

---

## 5. Delivered

Everything below is built, tested, and verified in the running app.

### Phase 1 (spec 03 §4)

- [x] **§4.1 Scanning & categorization.** Direct `FileManager` enumeration, never
  Spotlight. All 16 kind rules (`KindRules`) ship in the rule list, in an order
  that resolves the UTType conformance traps, pinned by ordering tests (Design
  outranks Images and PDFs; Code and Spreadsheets outrank Documents; Ebooks, 3D
  and Installers outrank Archives). They are ordinary rules — editable,
  reorderable, deletable, put back by Restore Default Rules. Packages counted as
  files and never descended into. Recursion and loose-folder sorting are both
  options.
- [x] **§4.2 Preview** — a plan grouped by destination folder (rules sharing a
  folder share a group), per-group and per-file checkboxes, the
  Unsorted group always visible, conflict resolution offered per file, a Skipped
  section with reasons, and the summary bar. 
- [x] **§4.3 Destination** — in place by default; an alternate folder chosen
  through an open panel that is itself the grant, with an optional dated wrapper
  computed per tidy rather than persisted.
- [x] **§4.4 Tidy engine & safety** — atomic rename within a volume,
  copy-verify-delete across volumes and recorded as such; a failure on one file
  leaves it put and reports it; bundles never descended into; hidden files left
  alone; empty-folder cleanup only when enabled and only for folders this tidy
  emptied.
- [x] **§4.5 Undo & History** — a journal manifest in paths relative to the
  bookmarked roots, so undo survives a renamed folder and a relaunch. Undo
  removes only the directories the tidy created, and only while empty. Undo on
  the Done screen and per row in History, both through one code path that
  resolves every folder the record names. Partial undo reported honestly.
  Manual `Clear History…` only. A tidy writes its intent *before* moving
  anything, so a crash mid-tidy is listed as one that may have half happened
  rather than vanishing.
- [x] **§4.6 Exclusions** — an ignore list that takes drops and a file picker and
  has a way back off, "Never Move This" in the preview's context menu, a pinned
  Finder tag, and glob name patterns.
- [x] **§4.7 Custom rules** — one ordered list, first match wins, drag to
  reorder. The sentence builder has fifteen clauses (kind, extension, name
  contains/begins/ends/matches a pattern list, older/newer than with a choice of
  date field, larger/smaller than, narrower/wider/shorter/taller than in pixels
  as displayed, tag), composed as all-of or any-of, and a folder per day, month
  or year. Every shipped rule opens in it — the fourteen examples, switched off,
  among them Miniatures and Wallpapers for the pixel clauses, and the sixteen
  kinds — gated on a round trip that must come back equal. Image sizes are read
  from headers only when an active rule asks. The destination field suggests folders in use, moving a
  rule's folder offers to take along rules sharing it, and Restore Default
  Rules puts the shipped list back.
- [x] **§4.8 App shape** — menu-bar resident, `.accessory` policy with the Dock
  icon appearing only while the window is open, login launches starting hidden,
  launch-at-login backed by `SMAppService` with remediation copy for
  `.requiresApproval` and `.notFound`, Finder drop and "Open With", the
  Shortcuts action over a `RememberedFolderEntity`, and English + Polish
  throughout.
- [x] **§4.9 Settings** — General, Rules, Folders, Exclusions and Pro tabs,
  every control wired to the engine; the StoreKit testing tab exists only in
  Debug. No accounts or update tab.
- [x] **§4.10 Guardrails** — system folders, the home root, volume roots,
  `Library` and the inside of a package are refused with a friendly
  explanation, judged after the drop is accepted; an `.xcodeproj` in the root
  earns a soft caution above the plan, never a block.

### Phase 2 (spec 03 §5)

- [x] **§5.1 Scheduled re-tidy** — per-folder reminders, permission asked for
  only when a reminder is first set, a refusal explained in Settings, and
  tapping the reminder opening the preview. Nothing is ever moved unattended.
  
- [x] **§5.2 Gentle watch mode** — FSEvents watching, a grace period, learned
  exceptions from dragging a file back, per-folder settings, and menu-bar
  status. It counts; it never moves.
- [x] **§5.3 Folder profiles** — one rule list, each rule given to every folder
  or to chosen ones, and assigned rather than copied: a folder ticks the rules it
  uses, an edit reaches every folder the rule applies to, and a delete names
  them first. No per-folder versions of a rule (decided 2026-10-05). Keyed by a
  stable folder UUID, with the preview naming its rule sources.
- [x] **§5.4 On-device smart categorization** — filename plus Vision OCR plus
  the on-device model, proposing a category beside a file in the preview,
  accepted one at a time. A closed list of readings rather than a folder name in
  the model's own words, because asked to invent one it invents a different one
  per file. `unknown` is a real answer. Accepting re-plans, so a suggested
  destination is inventoried and conflict-checked like any other.
- [x] **§5.5 Natural-language rule creation** — guided generation into the same
  clauses the user would have built by hand, which they then read and change.
  English only; Polish is unsupported and says so. Grounded against the request,
  because a model asked to fill in a form fills in the whole form.
- [x] **§5.6 Smart renaming per rule** — opt-in date prefixes and a sortable
  rewrite; conflict numbering applies to the new name. The preview names the file it will produce (§1).
- [x] **§5.7 Desktop archive sweep** — an opt-in per-folder switch sweeping
  everything into dated folders instead of sorting by kind, checked ahead of
  every rule. A switch on the folder rather than a rule in the list, because a
  rule that takes every file only works first, and the list can be reordered.

### Engineering

- [x] Clean layering, one SPM package per layer, `scripts/check-layering.sh`
  failing the build when an arrow turns round.
- [x] Every package and the app target build in Swift 6 language mode with
  `-warnings-as-errors`, `ExistentialAny` and `InternalImportsByDefault`.
- [x] `scripts/check-localisation.sh` failing the build when a module — the app
  target included, App Intents declarations and all — asks for a string its
  catalogs do not carry.
- [x] `scripts/test-modules.sh` running every package against a time limit of
  its own, stopping a hung test process tree and naming it, so one package
  cannot cost the whole CI job. TidyIntelligence is allowed to fail on CI: its
  tests reach Apple Intelligence and Vision's text recognition, which a hosted
  runner lacks, and the first CI run hung in them for 43 minutes.
- [x] `scripts/test-sanitised.sh` running every package under Thread and
  Undefined Behaviour sanitizers; `TestPlans/Sanitised.xctestplan` is the
  scheme's default so a race fails an ordinary run.
- [x] `scripts/smoke-test.sh` — a cold launch against a throwaway `HOME`, run
  twice, once in each language, because a localised app can die on launch in one
  language only, then quit through `applicationShouldTerminate` as ⌘Q would.
- [x] `scripts/ui-tests.sh` — XCUITest driving the Debug-Screenshots build
  through giving rules to folders and taking them away, checking what every
  screen then says. Takes over the desktop, so it is its own scheme.
- [x] 2,323 tests: 2,112 across the nine packages, 202 in the app target, 9 UI
  tests.

---

## 6. Traps worth remembering

Non-obvious things that cost time once and would cost it again.

- **XcodeGen ≥ 2.45.1 is required.** 2.44.x silently shreds an Icon Composer
  `.icon` package into loose resources, and the app ships with no icon. The icon
  is now `Resources/AppIcon.icon`, so this is live: after regenerating, check the
  built app has `Assets.car` and `AppIcon.icns`. XcodeGen also ignores unknown keys without a word, so
  diff the regenerated project after editing `project.yml`.
- **Two Swift toolchains are on this machine** — `swift` (swiftly) and
  `xcrun swift` (Xcode's, 6.4 with Xcode 27 as of 2026-09-22). Always
  `xcrun swift test`, so tests run on the toolchain Xcode and CI use.
- **SwiftPM does not compile String Catalogs.** It copies `.xcstrings` verbatim,
  so a package localised that way falls back to its keys under `swift test`
  without complaining. Packages ship `.lproj/.strings` (+ `.stringsdict`), which
  both build systems read; the app target keeps its `.xcstrings`.
- **A key composed at runtime is not a key.** `String.LocalizationValue` is
  expressible by string interpolation, so `String(localized: "category.\(id).name")`
  becomes the *format* `"category.%@.name"` — a key that exists in no catalog and
  resolves to itself. Composed keys go through `Bundle.localizedString`.
- **`Date.formatted(date:time:)` ignores the calendar you hand it** and uses
  `Locale.current` and `TimeZone.current`. The format style has to be given the
  locale, calendar and time zone explicitly, or a time built in one zone renders
  in another.
- **SPM caches a package's file list.** A new source file in a dependency is
  invisible to a dependent package until that package's `.build` is cleared —
  worth knowing before chasing a phantom "cannot find type" error.
- **`FileManager.enumerator(at:)` succeeds for a folder that does not exist.** It
  returns a working enumerator that yields nothing, which is exactly the silent
  no-op that makes the incumbent "sort zero files". Check the root first.
- **`#expect(xs.allSatisfy(\.keyPath))` does not compile** in Swift Testing — the
  macro decomposes it into a rethrowing call. Use the closure form.
- **An XcodeGen unit-test target needs its own `info:` plist** or code signing
  fails; `GENERATE_INFOPLIST_FILE` is `NO` for these projects.
- **The AppKit launch-type key is `NSApplication.launchIsDefaultUserInfoKey`** in
  Swift, not the header's `NSApplicationLaunchIsDefaultLaunchKey`.
- **A dropped URL arrives with its security scope already started**, so
  `startAccessingSecurityScopedResource()` returns `false` — "already open", not
  "denied". Without one extra stop, every drop leaks a scope toward the system
  cap. The main window's drop is AppKit's now (`FolderDropWindow`), recorded
  with swift-bookmarks' `.appKitDrop` origin, which balances the same way.
- **Swift's `Regex` has no lookbehind.** `(?<!\d)` fails to compile ("lookbehind
  is not currently supported"); anchor on `(?:^|[^\d])` and capture instead.
- **A size clause cannot simply answer "no" for a file with no size.** Negated,
  "no" becomes "yes" and claims every unmeasured file. `FileCondition` answers
  three ways inside (`answer(for:now:)`: yes, no, cannot tell) and only the
  outermost question turns "cannot tell" into "does not match".
- **SwiftUI's `dropDestination` answers every drag with "copy".** A folder
  dragged out of the Finder's sidebar does not offer one, so the drop was
  refused — and the Finder removed the sidebar item, as it does for one let go
  over nothing — while the window, never told the drag had gone, stayed lit.
  `FolderDropWindow` answers with generic, link or copy, whichever the drag
  allows, never move or delete, and dims whenever a drag ends. A drag of files
  it still has to refuse is logged (category "Drops") with the operations it
  allowed.
- **Inspecting a URL during drag validation voids the sandbox grant.** The
  protected-location check has to run *after* the drop is accepted.
- **FSEvents delivery can stall for the whole machine.** On 2026-09-22 a
  standalone stream with no flags at all missed events as often as it saw
  them, and the `TidyWatch` suite failed on its time limit accordingly. Check a
  bare stream before suspecting the watcher; a restart has been the cure.
