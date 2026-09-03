# TidyFolder — Working TODO

Discoveries, pitfalls, and deferred work found during implementation. Items are removed when done, or promoted into the specs when they turn out to be design decisions.

Legend: `[ ]` open · `[x]` done · `[?]` needs a decision from Mateusz

## What 1.0 still needs

The release policy gates 1.0 on the whole of spec 03 §4 and §5. An audit of the
spec against the code found five features that were specified and never built —
this file had claimed the set was complete, which it was not. Four are now done
(see "Built after the completeness audit" below). All five are now done.

Everything below needs Mateusz rather than more code:

- [ ] **Set `DEVELOPMENT_TEAM`** in `project.yml`. Until then archives sign as "Sign to Run Locally", which cannot go to App Store Connect.
- [?] **Decide the accent colour** — mint as specified, or the icon's blue (see below).
- [ ] **Optional: Dark and Mono icon variants** via Icon Composer, which is a GUI tool.
- [ ] **Look at the Polish UI.** It is verified to *resolve* — every string, in the shipped bundle, checked by tests and by a bilingual cold launch — but nobody has yet read it on screen for tone and for text that overflows its control.

Then: archive, validate, and submit.

## Environment

- [x] XcodeGen 2.46.0 installed (≥ 2.45.1 required — 2.44.x silently shreds `AppIcon.icon`).
- [ ] `DEVELOPMENT_TEAM` still unset in `project.yml` — archives sign as "Sign to Run Locally" until set.
- [x] Toolchain mismatch: `swift` = 6.3.2 (swiftly), `xcrun swift` = 6.3.3 (Xcode 26.6). Always use `xcrun swift test` so tests match the Xcode/CI toolchain.

## Spikes

- [x] Day-1 menu-bar spike — done (`Spikes/MenuBarSpike/`, findings in docs/05 §3). Outcome: window presentation moves to `NSWindowController`; `SMAppService` works outside /Applications; activation is granted only to user-initiated actions.
- [x] Spike conclusions verified in the real app: window opens and fronts on user launch, app stays resident with 0 windows after close, no Dock tile, quits cleanly.
- [~] **Week-1 glass spike** — half answered. `glassEffectID(_:in:)` type-checks on a `.buttonStyle(.glass)` button inside a `GlassEffectContainer` exactly as it does on an explicit `.glassEffect()`, so no `.materialize` fallback is needed at the API level. Whether the morph *animates* between the two is a visual question and needs a person watching it; the current UI does not use the morph, so nothing depends on the answer.
- [ ] Delete `Spikes/MenuBarSpike/` once nothing else needs re-running (kept deliberately: it is the record of how the launch/activation findings in docs/05 §3 were obtained, and re-running it is the only way to re-check them against a new macOS).

## Phase 2 — complete

- [x] **Folder profiles** — per-folder rules and category changes, layered over the global set; the preview names its rule sources.
- [x] **Watch mode** — `WatchPolicy` (grace period, learned exceptions), FSEvents observing in `Modules/TidyWatch`, `FolderWatchService`, per-folder settings, and menu-bar status. It counts, it never moves.
- [x] **Scheduled re-tidy** — per-folder reminders via `Modules/TidyNotifications`; permission is asked for only when a reminder is first set, a refusal is explained in Settings, and tapping the reminder opens the preview. Nothing is ever moved unattended.
- [x] **Drag-back learning** — a file found back where a past tidy moved it from is taken as the user putting it there, and the lesson is persisted so the move is never proposed again.
- [x] **On-device smart categorisation** — `FoundationModelsFileCategoriser` + `VisionTextExtractor` in `Modules/TidyIntelligence`, composed by `CategorySuggestionService`. Remarks appear beside files in the preview ("Looks like a receipt — move to Finance/Receipts/ instead?") and are accepted one at a time. Verified end to end on real files: OCR reads a receipt out of a PNG with no text layer, PDF text layers give contract and invoice, and a shopping list correctly gets no remark.

  Design decisions worth keeping:

  - **A closed list of readings, not a folder name in the model's own words.** Asked to invent a destination it invents a different one per file, and a tidy that scatters files across fourteen new folders is worse than one that does nothing. `unknown` is offered as a real answer, which is what stops holiday photos being filed as reports.
  - **Who may be commented on** (`SuggestionScope`): a file no rule caught, or one only a built-in default caught. A rule the user wrote is a decision and is never second-guessed.
  - **Accepting re-plans** rather than editing the plan in place, so a suggested destination is refused if it escapes the folder, is inventoried, and reports a name clash as a conflict instead of failing at the move.
  - Classification is far steadier than the rule extraction above — 12–13 of 14 on a fixed set, stable across runs — because it is a choice from a closed set rather than open-ended field extraction.

  Known false positives, accepted: a `report.csv` reads as a report, and a screenshot of a checkout page occasionally reads as a receipt. Both are offered, never applied, and cost one click to refuse.
- [x] **Natural-language rule creation** — `Modules/TidyIntelligence`, offered in the rule editor as "Describe it", filling in the clauses the user then checks. English only; Polish is unsupported and says so.

  Three things the on-device model actually does, found by probing it rather than assumed:

  1. **It skips `Optional` fields.** "Put invoices older than a month in Finance" came back with neither the word nor the age. Non-optional fields with a named empty value ("or 0 if the description does not mention age") get filled in.
  2. **Given a form, it fills the whole form.** "Anything bigger than 100 MB goes to Large Files" also acquired `nameContains: "notes"` and `fileExtensions: ["txt"]` — nothing to do with the request. Hence `RuleSuggestion.grounded(in:kinds:)`: a name or extension is kept only when the request contains it, and a kind only when a word meaning that kind was said. Numbers are left alone.
  3. **Field order matters, and not as expected.** Moving `fileKind` after the specifics, on the theory it would be better informed, made every field worse. Kind-first is deliberate and the comment in `DraftRule` says so.

  Residual limits, accepted rather than hidden: it is not deterministic (the same sentence occasionally returns nothing usable, which surfaces as an honest "that didn't come through"), and it under-captures — "psd and ai files" reliably yields only `psd`. Both leave the user with an incomplete draft to finish, never a wrong rule saved silently. The kind vocabulary in `KindVocabulary` is English; other languages skip that check rather than drop every kind, so grounding degrades instead of breaking.
- [x] **Smart renaming per rule** — opt-in date prefixes and a sortable rewrite ("Screenshot 2026-08-30 at 10.15.png" → "2026-08-30 Screenshot.png"); conflict numbering applies to the new name.
- [x] **Desktop archive sweep** — an opt-in per-folder rule that sweeps everything into dated folders ("Desktop Archive/2026-09") instead of sorting by kind.

## Phase 1 — remaining work

The engine and the main Drop → Preview → Done flow are complete and tested. Still to build:

- [x] **Settings scene** (spec 03 §4.9 / 04 §4.5): General, Rules, Folders, Exclusions tabs, verified opening in the running app.
- [x] **History sheet** (spec 03 §4.5) — past tidies with per-row Undo, partial-undo honesty, and a confirmed Clear History; verified opening in the running app.
- [x] **Custom rule sentence builder** (spec 03 §4.7) — a live-updating sentence ("Move PDFs whose name contains “invoice” to Finance"), 7 clause types, validation that a rule can never match everything, and tests that the built rule classifies the files its sentence describes.
- [x] **Launch-at-login toggle** — `Modules/TidyLoginItem` wraps `SMAppService` behind a `LoginItemBackend` seam; handles `.requiresApproval`/`.notFound` with remediation copy, never throws from the toggle, and the settings window re-reads on app activation (ServiceManagement posts no notification when the user changes it in System Settings).
- [x] **Shortcuts action** `Tidy Folder (with confirmation)` with a `RememberedFolderEntity` (spec 03 §4.8) — built with the app target and verified in the shipped bundle: `Metadata.appintents` carries the intent, the entity and both spoken phrases. The action previews rather than tidying, and a folder the app has no grant for is refused with a message saying how to restore it.
- [x] **Localization** — English and Polish throughout, verified in the shipped bundle: the app plus all seven package resource bundles carry `en.lproj` and `pl.lproj`. `scripts/check-localisation.sh` fails the build when a module asks for a string its catalogs do not have.

  What had to be decided, and why:

  - **Each package owns its own words**, so a module can be read, tested and translated without the app it is built into. The one exception is the app target, which keeps the `.xcstrings` it already had.
  - **Two formats, for a reason**: Xcode compiles String Catalogs, SwiftPM does not — it copies `.xcstrings` verbatim, so a package localised that way silently falls back to its keys under `swift test`. Packages therefore ship `.lproj/.strings` (+ `.stringsdict`), which both build systems read.
  - **Folder names on disk stay English.** Only a category's on/off state and destination are persisted, so a translated *name* needs no migration — but a translated *destination* would scatter a user's files across two sets of folders the first time they changed language.
  - **Screenshot patterns use every language at once**, not the reader's. A screenshot named in Polish is still a screenshot on an English Mac.
  - **The model's prompts stay English.** They address a model trained in it; translating them would change the answers rather than the wording.

  Three bugs this turned up, all of which fail silently rather than loudly:

  1. `String.LocalizationValue` is expressible by string interpolation, so a key composed at runtime becomes the format `"category.%@.name"` — a key that exists nowhere and resolves to itself. Composed keys go through `Bundle.localizedString` instead.
  2. A plural placed after a positional argument must carry its own position, or it restarts at argument 1. The preview summary was reporting the file count as the folder count: a sentence that reads perfectly and is wrong.
  3. English grammar had been written into Swift twice — file kinds pluralised by appending an "s", and a `DateField` shown by its enum raw value. Neither survives translation.

  Counted strings live in a `.stringsdict` because Polish has three plural forms where English has two (1 plik, 2 pliki, 5 plików); no `count == 1 ? … : …` can express that, and every such ternary is gone.
- [x] **App icon** — Mateusz supplied the artwork; its white plate and drop shadow were removed so macOS 26 can draw its own plate, and it ships as an `AppIcon.appiconset` (verified in the built bundle, legible at 16 px).
- [ ] Optional: re-cut the icon in Icon Composer to gain Dark and Mono variants (GUI tool, so it needs a person).
- [?] **The accent colour no longer matches the icon.** The spec's "Tidy Mint" (#3EBFA5) tints the primary buttons, but the icon is blue — worth deciding whether to move the accent to the icon's blue (#2F80F0-ish) or keep mint as a deliberate contrast.
- [x] **Dataless download policy** — `FileMaterializing` port + `CloudFileMaterializer` (explicit `startDownloadingUbiquitousItem` with a bounded wait). A file that never arrives is dropped from the plan rather than moved as a placeholder.
- [x] **Empty-folder cleanup after a tidy** — the coordinator now removes the folders a tidy emptied (deepest first, only when genuinely empty), matching the undo path.

## Adopted from the developer's Pier app (HotMenu)

- [x] Menu-bar-only scene + `NSWindowController` windows with the `setActivationPolicy(.regular)` → show → `activate()` recipe.
- [x] `Modules/<Name>/Package.swift` house layout, Swift 6 mode, `-warnings-as-errors`, `packages:`/`dependencies:` wiring in project.yml.
- [x] Login item extracted to its own module for testability, with a local `Status` enum (`@unknown default` guarded), never-throw toggle, error captured for display, and foreground re-polling.
- [x] `scripts/smoke-test.sh` — cold-launch gate with `HOME` redirected to a temp dir. Verified in both directions: it fails an app that dies during bootstrap and passes a healthy one.
- [x] `NSHostingView.sizingOptions = []` so SwiftUI cannot override the persisted window frame.
- [x] **xctestplans** — `TestPlans/Sanitised.xctestplan` (Thread + Undefined Behaviour sanitizers, the scheme's default) and `TestPlans/Fast.xctestplan` for iteration. Sanitised is the default so a race fails an ordinary run rather than waiting to be noticed; Fast exists because TSan is slow enough that people otherwise stop running tests.

  A test plan alone would have sanitised almost nothing: the app's own bundle holds 4 tests and the other 519 live in the packages, which is where the concurrency is. `scripts/test-sanitised.sh` runs every package under `swift test --sanitize=thread` as well as the scheme's plan. All 523 pass clean — worth having, given the actor-reentrancy bug this project already shipped a fix for.

## Built after the completeness audit (2026-09-03)

Asked whether every feature was implemented, an audit of spec 03 §4/§5 against
the code turned up five that were not. The pattern in four of them was the same
one this project has now caught three times: a capability fully built and tested
in the engine, with nothing in the UI ever reaching it.

- [x] **Alternate destination folder + dated wrapper** (§4.3, §4.9). The
  coordinator had taken a `destination:` since it was written, and
  `TidyOptions.destinationPrefix` had its own planner test asserting
  "Tidied 2026-09-02" — but every production call site passed `nil` and an empty
  prefix, and the General tab had no control. Now: a picker, an open panel that
  is itself the grant, and a dated wrapper computed per tidy rather than
  persisted, so an app left open overnight cannot go on filing into yesterday.

  Two bugs the wiring exposed, both invisible while nothing used the feature:
  the planner's "already in place" skip compared a source-relative path against
  a destination-relative folder, so with two roots a file in `Images/` was left
  behind while the rest of its category moved; and the protected-location guard
  judged only the folder being read, so filing *into* a home folder or Library
  would have gone through unchecked.

- [x] **Show in Finder** (§4.5) on every history row, interrupted tidies
  included — for those it is the only recourse the app can still offer. Resolved
  through the folder's grant rather than its remembered path, so a renamed
  folder still opens.

- [x] **"Never Move This"** (§4.6) in the preview's context menu. Re-plans rather
  than striking the row, for the same reason accepting a remark re-plans. Needed
  a non-fatal message channel on `MainViewModel`: a failure excluding one file
  must not replace the plan with an error screen.

- [x] **Xcode-project soft warning** (§4.10). `ProjectFolderPolicy` notices an
  `.xcodeproj` or `.xcworkspace` in the folder's root and the plan carries the
  caution, which the preview shows above the plan. Soft throughout: the folder
  is still previewed, still tidied, and the project itself is left where it is.
  Drawn from the scan's candidates rather than the plan's entries — a project is
  a package, and whether a package is eligible to be *moved* says nothing about
  whether its presence is worth mentioning. The list of extensions is
  deliberately short: a warning nobody needs is one everybody learns to click
  past, which costs the warnings that matter.

- [x] **Eight example rules** (§4.7), shipped switched off and seeded on a first
  run only — not after damage, where handing back examples a user may have
  deleted would be the app claiming to have restored something. This needed an
  enable toggle on custom rules: they could only be deleted before, so a rule
  shipped off could never have been taken up.


## Acted on from the full code review (docs/06, 2026-09-02)

The review found 2 Critical, 25 Major, 31 Minor and 12 Nit across the repository.
All of them are now closed. The four themes it named, and what each turned into:

- [x] **Silent failure via `try?`.** The journal now recovers from a corrupt file
  the way the state store already did, and validates the schema version it was
  writing but never reading. `AppStateStore.update` commits memory only once the
  save has landed, and `setBookmark` throws instead of discarding a refreshed
  grant. The scanner's enumerator has an error handler, so a scan that hits an
  unreadable subdirectory says so instead of returning a short list. Notification
  scheduling, the cross-volume copy path and the background watch refresh all
  report rather than swallow. `Modules/TidyApplication/Logging.swift` carries a
  debug line at the remaining deliberate swallow points — domain and code only,
  never a path or a file name.

- [x] **Check-then-act races and stale captured state.** Empty-folder cleanup is
  one `rmdir` rather than a check followed by a recursive delete. Each watch task
  looks its configuration up at the moment it reads, so edited rules reach a
  folder already being watched. Every settings mutator whose result watching
  counts by now goes through one funnel that tells the service — the previous
  arrangement called `applyWatchedFolders()` exactly once, at launch, while its
  own doc comment claimed otherwise. Accepting a suggestion re-checks that the
  user has not moved on. A queued caller that is cancelled leaves the queue
  instead of running late.

- [x] **The composition root was the weak link.** `AppTidyWorkflow` — grant
  minting, scope balancing, access-lost bookkeeping, undo folder resolution —
  now takes four narrow protocols instead of concrete types, and has twelve
  tests. `AppComposition` takes its directory, so its test no longer reads and
  writes the state of whoever runs it. Quit is held until anything between a
  move and its record has finished; Settings opened before launch waits rather
  than calling `fatalError`; the delegate is observable, so the menu bar picks
  up the real view model when the root lands.

- [x] **The asymmetric test gap.** The rare, high-consequence paths the review
  named are now covered: a corrupt journal, a failed save, cross-volume copy
  failures, the planner's rename × already-in-place combination, calendar
  determinism, and the `MainViewModel.accept` race.

Two Criticals, and what they cost:

- [x] **Undo resolved one root and used it for both ends.** A tidy that filed
  into a second folder would have looked for every file in the one place it was
  not — every restore failing, and the folders it created left behind.
  `TidyRecord.destinationFolderID` was written at execute time and read nowhere
  in the repository. The undo now matches the live references it is given to the
  ids in the record, by identity rather than by argument order, and refuses
  outright when one is missing rather than approximating.

- [x] **A tidy was only written down after it had happened.** A crash, a force
  quit or a flat battery between the first move and the journal write left files
  somewhere new with nothing on record saying so. A tidy now writes an intent
  before it moves anything (journal schema 2), retires it in the same write that
  records the tidy, and the history lists any that were never retired as a tidy
  that may have half happened. A failure to write the intent refuses the tidy,
  because nothing has moved yet.

Three things the review did not find, turned up while closing it:

- [x] **A test that hung the whole `TidyApplication` bundle.** `stopAllFinishesSubscribers`
  started its draining task and then stopped the service without waiting for
  that task to be scheduled; when it was not, it subscribed afterwards to a
  service with nobody left to finish it and waited forever. Run alone it passed,
  which is the worst kind. The subscription is now taken on the test's own task,
  before the stop.

- [x] **A data race the sanitiser caught in the watch stub.** A watch that
  rebuilds itself calls `events(forPath:)` from the service's task while the test
  reads `watchedPaths`, and only the write took the lock the stub already had.

- [x] **The menu bar counted a folder it could no longer read.** The watch
  service learned to report a grant that has gone, and the mapping into
  `WatchedFolderStatus` dropped the flag — so an unreachable folder still badged
  the icon with the counts from the last time anybody could look, over a preview
  that could only fail.


## Acted on from the full code review (docs/07, 2026-09-03)

The review found 2 Critical, 9 Major, 14 Minor and 6 Nit. All of them are
closed. It named one dominant theme, and it is the one this project has now
caught four times:

> A capability fully built and tested in the engine, with nothing in the UI
> reaching it — or reaching it wrongly.

Ten findings were instances, both Criticals among them. The completeness audit
above did not catch these because it checked *features against the spec*; these
are **values the engine produces that nothing consumes**. `scripts/check-layering.sh`
is the new guard for the architectural half of that; the reading half still needs
a person, and the list below is what they would have found.

- [x] **The receipt's Undo passed no destination**, so every undo of a tidy
  filed into a second folder was refused — and refused with
  "(TidyApplication.TidyError error 2.)" in both languages, because that case
  had no wording. There is one `undo(recordID:)` now, which reads the record and
  resolves every folder it names. The receipt and the history reach it by the
  same road, so neither can drift again.

- [x] **A watch that lost its folder never came back.** It returned leaving a
  finished task in its slot, and `setWatchedFolders` reads an occupied slot as
  "already covered" — so a folder whose volume returned, and whose grant the
  user re-gave, was never watched again for the rest of the session. Watches
  carry a generation and retire only their own slot.

  Writing that test found a second hole underneath it: an occupied slot never
  meant a *live* watch. A stream the observer gave up on raced any re-apply, and
  losing the race left a wanted folder unwatched with nothing said. A watch that
  ends unasked now points itself at the folder again, up to a bounded number of
  attempts, and says so when it runs out.

- [x] **Three things the engine reported and nobody read**: `isRecorded` (the
  receipt now says a tidy could not be written down, and offers no undo it
  cannot perform), both `recoveredFromDamaged*` flags (the history says the
  journal was lost; the launch says the settings were, and names the file that
  was kept), and `ReminderSchedulingOutcome` (the settings window says what
  stands between a reminder and the system delivering it).

- [x] **Two spec features with no UI at all.** "Never Move This" wrote to an
  ignore list that had no screen and no way off — a one-way door in an app whose
  promise is that it has none. Per-folder category overrides (§5.3) were
  modelled, persisted, applied by the planner and *counted in the Folders tab*,
  with nothing able to set one.

- [x] **Shortcuts resolved folders through `chipFolders`**, a five-item
  presentation cap, so a saved shortcut stopped resolving once its folder fell
  past fifth place. The menu bar had the same bug.

- [x] **Two module dependencies pointed outward**, both because a port was
  declared in whatever implements it: `BookmarkStoring` in TidyFileSystem (so
  the data layer depended on infrastructure) and the intelligence ports in
  TidyIntelligence (so every TidyUI test linked FoundationModels and Vision).
  Both moved beside the other ports in TidyApplication — the rule this project
  already wrote down when `FolderAccessError` moved for the same reason.
  `scripts/check-layering.sh` now fails the build when an arrow turns round.

- [x] **The scan and the move were `async` functions that never suspend**, so
  each held one cooperative-pool thread — one per core — for the length of the
  folder. Both run on a dispatch queue now. The scan is stoppable; the move
  deliberately is not.

- [x] **Planning ran on the coordinator actor**, twice per preview, holding up
  every other folder's preview, undo and watch refresh.

- [x] **The menu bar counted by a different filing than the preview offered.**
  There is one `Filing.resolve(from:now:)` now: the wrapper folder is worked out
  per read, and a destination the app cannot find stops watching rather than
  quietly falling back to filing in place.

- [x] **Three error types reached users as `Module.SomeError error N`.** They
  are one `RecordStoreError`, declared beside the ports; the launch alert routes
  through `FailureMessage` like every other screen.

- [x] **Every clause spec §4.7 asks for is on offer**: name begins/ends with,
  smaller than, and the date field — which the draft had carried since it was
  written, with no control ever setting it, so every "older than" rule silently
  measured *modified*. Custom rules drag to reorder.

- [x] **A folder the scan could only partly read** is a caution above the plan
  rather than a refusal of the whole preview.

- [x] The app target builds with the same rigour as every package, which
  immediately caught a public extension member on a non-public import.

### Left undone, deliberately

- [ ] **Editing a saved rule.** The spec does not ask for it (§4.7 asks only
  that rules can be created, reordered and deleted), and reading a stored
  `FileCondition` back into clauses is lossy — measurably so, in rules the app
  ships:

  | Rule | What the editor cannot hold |
  |---|---|
  | `ExampleRules.cameraImports` | `.nameMatchesGlob("IMG_*")` — no glob clause |
  | `ExampleRules.datedScreenshots` | `.any` nested inside `.all`; the clause list is flat. Also `destinationStyle: .dated`, which has no control at all |
  | `ExampleRules.largeFiles` | `.largerThan(bytes: 1_000_000_000)`. The draft holds whole megabytes, so it comes back as 953 MB — 999,292,928 bytes, and 707,072 bytes' worth of files newly match |
  | `BuiltInCategories.desktopArchive()` | `.all([])`, which matches everything. Decompiled it is *zero* clauses, so the editor shows its default and saving turns a sweep-everything rule into an images-only one. It is added to a folder profile by the archive-sweep toggle and renders in the same list an Edit button would go on |

  Also `.not`, `.isPackage`, any `conformsToType` outside the six `RuleFileKind`
  cases, and any `RenameStyle` outside `offeredRenameStyles`. And `save()` mints
  a fresh `RuleID` every time, so editing would have to preserve identity or
  silently reorder the rule.

  A safe version is buildable and is worth doing. The design that makes it safe
  is a **round-trip equality check**, not a cleverer decompiler: offer Edit only
  where `compile(decompose(rule)) == rule`, and offer "Duplicate as a new rule"
  everywhere else — lossless by construction, because it does not claim to
  preserve anything. The equality check is the guarantee; the decompiler is just
  an optimisation of how often it succeeds.

- [ ] **The example rules no longer cover every clause the builder offers.**
  `nameBeginsWith`, `nameEndsWith`, `newerThan` and `smallerThan` were added to
  the sentence builder on 2026-09-03 and no example uses them, so the examples
  have stopped being the builder's documentation. A "Scans" example
  (`nameBeginsWith("Scan")` → `Documents/Scans`) would be a natural addition;
  `newerThan` is genuinely awkward to demonstrate, because this app's whole
  posture is to leave new files alone.

## Discovered during implementation

- [x] **Folder names were sorted by scalar value, which is alphabetical in no language.** `sorted { $0.displayName < $1.displayName }` files "Zdjęcia" before "Zebra" and strands every accented name after "Z" — wrong in English too, not only in Polish. The menu-bar list now uses `localizedStandardCompare`, which is what the Finder uses; it also orders "Folder 2" before "Folder 10", which the old comparison did not. The ordering was pulled out as a pure function so it could be tested without adding a test-only seam to the service.

- [x] **Times were written as if everyone used a 24-hour clock.** `TidySchedule.describe()` built "17:00" with `String(format: "%02d:%02d")`, and the hour picker did the same. On a Mac set to a 12-hour clock the same schedule should read "5 PM". The sentence was also English prose living in the *domain* layer, where the reader's language is not known and has no business being decided.

  `TidySchedule` now returns the facts — a `Date` for the time and an optional weekday — and the wording moved to `FolderProfileViewModel`, which is where the locale is known. One trap on the way: `Date.formatted(date:time:)` ignores the calendar you hand it and uses `Locale.current` and `TimeZone.current`, so a time built in UTC came back rendered in BST. The format style has to be given the locale, calendar and time zone explicitly; its test now checks a Polish and an American calendar against the same schedule.

- [x] **A predictable failure was showing users developer text.** A stale or missing folder grant reached `MainViewModel.describe` as an unhandled case and fell through to `NSError.localizedDescription`: *"The operation couldn't be completed. (TidyFileSystem.FolderAccessError error 1.)"* — in every language. Found by auditing what the localisation work had missed, which is to say: found because nothing said it in Polish either.

  The fix was architectural rather than a string. `FolderAccessError` lived in `TidyFileSystem`, and presentation must not depend on infrastructure, so the UI could not name the case even to handle it. The type now sits beside the `FolderAccessing` port in `TidyApplication` — where it belongs, since these are conditions the user is told about. Tests now assert that no predictable failure leaks a type name.

- [x] **A dated destination cannot be inventoried up front**, because the folder depends on the files. Scanning and inventorying are now separate port calls, with classification in between — otherwise a clash inside "Desktop Archive/2026-09" would go unnoticed until the move failed.
- [x] **SPM caches a package's file list**: a new source file in a dependency is invisible to a dependent package until its `.build` is cleared. Worth knowing before chasing a phantom "cannot find type" error.

- [x] **Category order bug (same class as the reviewer's source-code finding):** `.psd` conforms to `public.image` and `.ai` conforms to `com.adobe.pdf`, so **Design must outrank Images and PDFs**; `.epub`/`.usdz` are zip containers so Ebooks/3D/Installers must outrank Archives. Fixed in `BuiltInCategories`, pinned by ordering tests, and the spec table in 03 §4.1 was corrected.
- [x] **`FileManager.enumerator(at:)` returns a working enumerator for a folder that does not exist** — it just yields nothing, which would reproduce exactly the silent no-op that makes the incumbent "sort zero files". The scanner now verifies the root exists and is a directory first; both cases are tested.
- [x] **Swift 6:** `FileManager` is not `Sendable`, so it cannot be a stored property of a `Sendable` service. Services create a local instance per operation (also Apple's threading guidance).
- [x] **Swift 6:** closures crossing out of an actor into a port need `sending`, otherwise `FolderAccessing.withAccess` cannot be called from `TidyCoordinator`.
- [x] **Swift Testing:** `#expect(xs.allSatisfy(\.keyPath))` fails to compile (the macro decomposes it into a rethrowing call) — use the closure form.
- [x] **XcodeGen:** a unit-test target needs its own `info:` plist or code signing fails; `GENERATE_INFOPLIST_FILE` is NO for these projects.
- [x] **AppKit:** the launch-type key is `NSApplication.launchIsDefaultUserInfoKey` in Swift, not the header's `NSApplicationLaunchIsDefaultLaunchKey`.
- [x] **`CloudFileMaterializer` reported a *missing* file as "downloaded"** — "not a cloud item" was being read as "contents are local", which is wrong when the file is simply gone. Caught by its own test; now existence is checked first.
- [x] **Two modelled-but-unwired options found while reviewing my own work:** "Remove folders left empty" and "Download, then move" were both settable in the UI while the engine ignored them — the UI would have promised behaviour that never happened. Both now implemented and tested.
- [x] **`HistoryViewModel.load()` wiped the message it had just set** — the reload after an undo cleared the very result the user needed to read. Caught by its own tests; `load()` now leaves the message alone on success.
- [x] Replaced the private `showSettingsWindow:` selector with `SettingsLink`, and set `NSHostingView.sizingOptions = []` so SwiftUI cannot override the window's persisted frame (both from the Pier survey).
- [x] **Spec/implementation drift on scenes** — the stale line was in spec 03 §4.8 ("`MenuBarExtra` + one `WindowGroup`"), not in 04: design spec §2 and §9 already described the `NSWindowController` window correctly. Spec 03 now says there is deliberately no `WindowGroup`, and why.
