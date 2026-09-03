# TidyFolder — what is delivered, and what is not

The release policy (spec 03 §1) gates 1.0 on the whole of spec 03 §4 **and** §5.
This file is the ledger against that spec, re-audited feature by feature against
the code on 2026-09-03. It is not a history: work that is done and closed is
recorded once as done, and the reasoning behind it lives in the code comments
where it belongs.

Legend: `[x]` delivered · `[ ]` not delivered · `[~]` partly delivered · `[?]` needs a decision from Mateusz

**Status at a glance:** 897 tests pass, both gate scripts are clean, and the
Drop → Preview → Done flow with undo works end to end on real files. Eleven
things below are not delivered. Six of them are gaps against spec §4/§5 that
have never been built; the other five are open findings from
[docs/06](06-code-review-2026-09-03.md), two of which are Critical.

---

## 1. Not delivered — gaps against the spec

These were specified and never built. None is large; they are listed in the
order they would hurt a user.

- [ ] **The preview does not show where a file is going, per file** (§4.2:
  *"expandable to per-file rows with name, size, and destination"*). Rows show
  name and size. The only statement of destination is the group header, which
  is also wrong for dated rules — see docs/06 §1.2 and §2.1. This is the
  Critical, and it is a spec gap as well as a review finding.

- [ ] **The preview's groups do not collapse** (§4.2: *"Grouped, expandable
  plan"*). `PreviewView` renders every entry of every group in one flat `List`
  with non-collapsible `Section`s. A folder of 500 files is 500 rows with no way
  to fold a category away.

- [ ] **The iCloud badge does not say what will happen to the file** (§4.2:
  *"badged `☁︎ will download` or `☁︎ skipped`, per setting"*). One icon is shown
  for any dataless file, whatever `datalessPolicy` is set to — so the badge
  says the file is in the cloud and not whether this tidy will bring it down or
  leave it.

- [ ] **Turning on watch mode or a schedule does not offer launch-at-login**
  (§4.8: *"Enabling watch mode or a schedule offers to turn it on with a
  one-line explanation"*). Both switches apply silently. A user who turns on
  watching and quits gets nothing watched and no hint why — the one place the
  offer would have earned its keep.

- [ ] **A reminder has no `[Preview]` action, and no pre-prompt before the
  permission request** (§5.1). Tapping the notification body does open the
  folder's preview, so the behaviour is reachable; there is no
  `UNNotificationAction`, and `requestAuthorizationIfNeeded` fires the system
  TCC prompt with no app-side sentence in front of it, which the spec asks for
  by name.

- [ ] **A folder profile cannot change destination mode, and a rule's scope
  cannot be changed after it is written** (§5.3). `FolderProfile` carries custom
  rules, category overrides, a watch policy and a schedule — no destination. And
  the rule editor states its scope (*"Applies to Downloads only."*) without
  offering the *applies to* selector the spec describes, so a global rule cannot
  be narrowed to a folder, or the reverse, without deleting and rewriting it.

## 2. Not delivered — open review findings

Full detail, with the two proof tests, in
[docs/06-code-review-2026-09-03.md](06-code-review-2026-09-03.md). Counts:
2 Critical · 4 Major · 10 Minor · 7 Nit.

- [ ] **Critical — the tidy files into whatever destination is set when Tidy is
  pressed**, not the one the preview promised. Change the destination in
  Settings while a preview is on screen and the files leave the folder the
  approved plan said they would stay in. `execute` also never re-applies the
  protected-location guard, so the same interleaving can file into `~/Library`.
  Proven by test.

- [ ] **Critical — the preview shows the name a file *has*, never the name it
  will *get*.** `PlanEntry.resolvedName` is computed, journalled and written to
  disk; no screen reads it. A renaming rule renames silently, and every
  keep-both conflict (the default resolution) never says the file becomes
  `report 2.pdf`.

- [ ] **Major ×4** — a dated rule's group header names one folder for a group
  spanning several (proven by test); every settings write waits on a full
  re-scan of every watched folder, and queued writes die at quit;
  `ScanResult.inventory` is built on every preview and discarded, listing the
  destination twice; a protected folder can be chosen as the destination with
  nothing checking it.

- [ ] **Minor ×10 · Nit ×7** — including the FSEvents dispatch-queue label
  carrying the user's folder path into crash reports (the one place a path
  escapes the project's own logging rule), and `check-localisation.sh` not
  covering the app target's thirteen strings.

## 3. Not delivered — smaller, and deliberate

- [ ] **The example rules no longer cover every clause the builder offers.**
  `nameBeginsWith`, `nameEndsWith`, `newerThan` and `smallerThan` were added to
  the sentence builder and no example uses them, so the examples have stopped
  being the builder's documentation. A "Scans" example
  (`nameBeginsWith("Scan")` → `Documents/Scans`) would be the natural addition;
  `newerThan` is genuinely awkward to demonstrate, because this app's whole
  posture is to leave new files alone.

- [ ] **The Shortcuts action is named `Tidy Folder`**; the spec calls it
  `Tidy Folder (with confirmation)` (§4.8). The behaviour is the spec's — it
  previews and never moves — so this is the title only.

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

- [ ] **Set `DEVELOPMENT_TEAM`** in `project.yml`. Until then archives sign as
  "Sign to Run Locally", which cannot go to App Store Connect.
- [?] **Decide the accent colour.** The spec's "Tidy Mint" (#3EBFA5) tints the
  primary buttons; the icon is blue. Move the accent to the icon's blue
  (#2F80F0-ish), or keep mint as a deliberate contrast.
- [ ] **Optional: Dark and Mono icon variants** via Icon Composer, a GUI tool.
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
  Spotlight. All 16 built-in categories, priority-ordered with the UTType
  conformance traps pinned by ordering tests (Design outranks Images and PDFs;
  Code and Spreadsheets outrank Documents; Ebooks, 3D and Installers outrank
  Archives). Packages counted as files and never descended into. Subfolder names
  editable, nested paths allowed, built-ins toggleable and reorderable but not
  deletable. Recursion and loose-folder sorting are both options.
- [x] **§4.2 Preview** — grouped plan, per-category and per-file checkboxes, the
  Unsorted group always visible, conflict resolution offered per file, a Skipped
  section with reasons, and the summary bar. *(Three gaps: §1 above.)*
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
- [x] **§4.7 Custom rules** — the sentence builder, all ten clauses (kind,
  extension, name contains/begins/ends, older/newer than with a choice of date
  field, larger/smaller than, tag), AND-composed, outranking built-ins, drag to
  reorder. Eight example rules ship switched off, seeded on a first run only.
  A saved rule can be edited, gated on a round trip that must come back equal —
  where it cannot, there is no Edit button and a note says why.
- [x] **§4.8 App shape** — menu-bar resident, `.accessory` policy with the Dock
  icon appearing only while the window is open, login launches starting hidden,
  launch-at-login backed by `SMAppService` with remediation copy for
  `.requiresApproval` and `.notFound`, Finder drop and "Open With", the
  Shortcuts action over a `RememberedFolderEntity`, and English + Polish
  throughout.
- [x] **§4.9 Settings** — General, Rules, Folders and Exclusions tabs, every
  control wired to the engine. No accounts, licence or update tab.
- [x] **§4.10 Guardrails** — system folders, the home root, volume roots,
  `Library` and the inside of a package are refused with a friendly
  explanation, judged after the drop is accepted; an `.xcodeproj` in the root
  earns a soft caution above the plan, never a block.

### Phase 2 (spec 03 §5)

- [x] **§5.1 Scheduled re-tidy** — per-folder reminders, permission asked for
  only when a reminder is first set, a refusal explained in Settings, and
  tapping the reminder opening the preview. Nothing is ever moved unattended.
  *(Two gaps: §1 above.)*
- [x] **§5.2 Gentle watch mode** — FSEvents watching, a grace period, learned
  exceptions from dragging a file back, per-folder settings, and menu-bar
  status. It counts; it never moves.
- [x] **§5.3 Folder profiles** — per-folder rules and category overrides layered
  over the global set, keyed by a stable folder UUID, with the preview naming
  its rule sources. *(One gap: §1 above.)*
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
  rewrite; conflict numbering applies to the new name. *(The preview does not
  show the new name — §1 above.)*
- [x] **§5.7 Desktop archive sweep** — an opt-in per-folder rule sweeping
  everything into dated folders instead of sorting by kind.

### Engineering

- [x] Clean layering, one SPM package per layer, `scripts/check-layering.sh`
  failing the build when an arrow turns round.
- [x] Every package and the app target build in Swift 6 language mode with
  `-warnings-as-errors`, `ExistentialAny` and `InternalImportsByDefault`.
- [x] `scripts/check-localisation.sh` failing the build when a module asks for a
  string its catalogs do not carry *(it does not yet cover the app target — §2)*.
- [x] `scripts/test-sanitised.sh` running every package under Thread and
  Undefined Behaviour sanitizers; `TestPlans/Sanitised.xctestplan` is the
  scheme's default so a race fails an ordinary run.
- [x] `scripts/smoke-test.sh` — a cold launch against a throwaway `HOME`, run
  twice, once in each language, because a localised app can die on launch in one
  language only.
- [x] 897 tests: 858 across the nine packages, 39 in the app target.

---

## 6. Traps worth remembering

Non-obvious things that cost time once and would cost it again.

- **XcodeGen ≥ 2.45.1 is required.** 2.44.x silently shreds the `AppIcon.icon`
  package into loose resources, and the app ships with no icon. XcodeGen also
  ignores unknown keys without a word, so diff the regenerated project after
  editing `project.yml`.
- **Two Swift toolchains are on this machine** — `swift` is 6.3.2 (swiftly),
  `xcrun swift` is 6.3.3 (Xcode 26.6). Always `xcrun swift test`, so tests run
  on the toolchain Xcode and CI use.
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
  cap.
- **Inspecting a URL during drag validation voids the sandbox grant.** The
  protected-location check has to run *after* the drop is accepted.
