# Sortbot — App Store screenshots

The Mac App Store listing's panels are made by a pipeline, not by hand: a build
configuration that describes an invented Mac, a UI test target that walks it into
each scene, and a composer that turns the captures into panels. The first
release ships English, light panels only, and that is what one command makes by
default. Polish and dark still shoot and compose: pass
`--locales=en,pl --appearances=light,dark`, and add `"pl"` to `panels.json`.

```sh
scripts/screenshots.sh                     # shoot everything, then compose
scripts/screenshots.sh --build-only        # compile the configuration and its tests; launches nothing
scripts/screenshots.sh --compose-only      # compose again from the kept captures
scripts/screenshots.sh --only=testReceipt --locales=en --appearances=light
```

The run takes over the mouse and keyboard. Turn on Do Not Disturb first: a
notification banner lands in whatever is being captured. The script refuses to
start while an alert is on screen, because a window capture includes anything
above the window.

`build/screenshots/captures/` (ignored by git) keeps the raw captures between
runs, each with a `.json` beside it saying when it was taken.
`Design/Screenshots/<language>/NN-<panel>.png` is what goes to App Store Connect —
2880 × 1800, sRGB, no alpha, in upload order. A run replaces that whole folder.

## The panels

| # | Panel | Scene | Look | Caption (English) |
|---|---|---|---|---|
| 1 | `01-preview` | Workbench preview of Downloads, with two on-device suggestions | light | See every move before it happens, AI-aided |
| 2 | `02-before-after` | Before & After preview of Downloads | light | The mess, and the folder it becomes |
| 3 | `03-receipt` | The receipt after tidying Downloads | light | One click. Every file in its place. |
| 4 | `04-history` | History, after that tidy | light | Undo any sort, even weeks later |
| 5 | `05-menu-bar` | The menu bar's window over the Downloads preview | light | Keeps an eye on the folders you choose |
| 6 | `06-rules` | The rule editor on the Invoices example | light | Rules that read like sentences |
| 7 | `07-folder` | Downloads' own settings: how many of the rules it uses, watching and a Friday reminder | light | Every folder, its own way |
| 8 | `08-private` | The empty window | light | Drop a folder. That is the setup. |

Every panel is light. Every scene is captured in both looks all the same, so
putting one in dark is a line in
[`scripts/screenshots/panels.json`](../scripts/screenshots/panels.json) and a
`--compose-only`, with no new run. The Ledger preview is captured too but is
not a panel.

## How it is built

**A configuration, not `#if DEBUG`.** `Debug-Screenshots` is Debug plus the
`SCREENSHOTS` condition and its own bundle ID,
`com.codeitltd.sortbot.screenshots`. The bundle ID is its own sandbox
container: a run moves and resizes windows, and macOS saves window frames, so
sharing the development build's container would leave every ordinary launch at
screenshot geometry. The name begins with `Debug` because Xcode gives a package
`DEBUG` by the configuration's name (swift-storekit's docs/07 measured it), and
the simulated store the run is unlocked on exists only in a `DEBUG` package build.
A Debug or Release build carries none of the demo code: search every Mach-O in
the bundle, not only the main executable, which in a debug build is a stub.

**Adapters, not data.** `AppAdapters.forThisLaunch()` returns the screenshot
adapters under `SCREENSHOTS` and the live ones otherwise — decided by the build,
never by an argument. The screenshot adapters (`Sources/Sortbot/Screenshots/`)
describe an invented Mac held in memory: four folders of made-up files, a disk a
tidy really moves files on and an undo really puts back, a journal with four past
tidies, grants that always resolve, and a model that says what it would about two
phone photos. Everything above them — the coordinator, the planner, the watch
service, the views — is the app's own, so the numbers in the pictures are the ones
it produces. A port added to `AppAdapters` fails this configuration's build until
it has a demo adapter too, which is why `--build-only` belongs with the other
checks.

**The invented Mac.** `DemoMac` dates everything from the moment of launch, so a
shoot next year looks as fresh as this one. Nothing names a real person, project
or product; the user is `/Users/alex`. File names follow the run's language — a
Polish Mac's screenshots are "Zrzut ekranu", its invoices "Faktura" — and the
on-device model is unavailable in Polish, as the real one is, so Polish panels
show no suggestions and no rule described in words. Its rule list is the shipped
one with "Bank statements" at the top, given to Downloads alone, so the Rules list
shows a rule that is not every folder's. Downloads uses every rule, which the UI
tests start from, so the folder scene takes Old installers away from Downloads in
its own settings before it shoots: the sheet then says how many of the list's
rules Downloads uses.

**The UI tests.** `SortbotUITests` (`scripts/ui-tests.sh`) drives the same build on
the same invented Mac, fresh on every launch, through giving rules to folders and
taking them away, and checks what the Rules tab, each folder's settings and the
plan then say. Its own scheme, because, like the screenshots, it takes over the
mouse and keyboard.

**The stage.** `ScreenshotStage` takes the look (`-ScreenshotAppearance`) and the
main window's size (`-ScreenshotWindowSize 1100x720`) from launch arguments,
floats every window on the display with the menu bar, hides the StoreKit tab and
the "Simulated store" subtitle, and marks the main window with an accessibility
identifier the tests check — a run that is not on the simulated store fails
rather than shooting a paywall. The menu bar's window is glass, so the stage slides
the main window under it: the glass then shows the app, not whatever else is open
on the Mac taking the pictures.

**The tests.** `SortbotScreenshots` has one test per scene, each looping over
`SCREENSHOT_LOCALES` and `SCREENSHOT_APPEARANCES`. They drive the real UI — the
Downloads chip, ⌘↩ for Tidy, the toolbar's History button — through labels that do
not change with the language: folder names, keyboard shortcuts and accessibility
identifiers. Captures are attachments, because the runner is sandboxed and cannot
write into the repository; the script exports them with `xcresulttool`.

**The composer.** [`compose.swift`](../scripts/screenshots/compose.swift) is
deterministic Core Graphics: a gradient ground, the caption, and the window with
its corners cut and a shadow cast from a fill of the same path. A window capture
is the screen inside the window's frame, so the corners hold whatever was behind
it; they are cut at radii measured from the captures — **27 pt** for the main
window, **17 pt** for Settings — by counting, for each candidate, the dark pixels
a clip leaves inside and the window pixels it cuts off. Measure again when macOS
changes. After any change to composition, look at every corner of one light and
one dark panel at 8×.

**The menu bar clock.** Panel 5's capture holds the popover but not the bar it
hangs from, so the composer draws the end of a menu bar, clock included. The
clock is the moment the capture was taken: the script writes it beside the
capture, in `<capture>.json`, in the shooting Mac's time with its offset from
UTC. A fixed clock fell behind the invented Mac, which dates its files from
launch, and a clock in the composing Mac's zone would make one capture into two
panels on two Macs. A capture shot before the `.json` existed has to be shot
again before it can be panel 5.

## Captions are metadata

Captions live in
[`scripts/screenshots/captions/`](../scripts/screenshots/captions/), one file per
language, so a translation is a file and not a re-shoot. Guideline 2.3 applies to
them. Each one was checked against the code:

- "Nothing moves until you approve" — every tidy goes through the preview.
- "Undo… even weeks later… survives a restart" — the journal is written before
  anything moves and is never pruned behind the user's back.
- "Never moves anything on its own" — the watch service only counts.
- "No account, no analytics, and Sortbot sends nothing to us" — the app has no
  network entitlement. It no longer says "nothing uploaded": a cloud or network
  folder moves files off the Mac by design.
- Suggestions and describing a rule need Apple Intelligence, and English: the
  English panels say so in a footnote, and the Polish captions do not mention
  either.
- "A list, by destination, or before and after" describes the Layout menu. If
  layouts are removed before 1.0, this caption changes with them.

The Polish captions are a first draft and need a native read.

## What the first run found

Pictures of a real app show its real faults. The first run found these, and
all of them are now fixed, in code and in the panels.

- **The menu bar never showed a watched folder.** It was drawn from a
  placeholder view model that the composition root's never replaced.
- **The rule sentence read as a union.** Clauses joined with ", and ", so a
  rule for PDFs whose name contains "invoice" read "Move PDFs, and files whose
  name contains "invoice"…". Now the first kind is the noun and every other
  clause narrows it: "Move PDFs whose name contains "invoice"…".
- **"1 days", "1 hours", "1 dni", "1 godzin".** Days and hours, and the two
  date clauses, are plurals in the stringsdict now. (A folder's rule counts
  have since become bare numbers — "Rules Downloads uses: 18 of 19." — and
  need no plural.)
- **The rule editor's text fields showed their titles as labels.** A grouped
  form puts a `TextField`'s title beside it. The title is the prompt as well
  now, and the label is hidden wherever a field sits in a form.
- **Workbench's sidebar footer was drawn over its last rows** in a short
  window. It sits under the list now rather than in its safe-area inset, which
  a macOS `List` does not scroll clear of. Workbench is panel 1 now.
- **The menu bar's window cut Polish summaries short.** It is 280 points wide
  and a summary wraps.
- **The example rules matched English words in Polish.** The words a seeded
  example looks for — "invoice", "receipt", "contract", "-draft" and the
  "Review" tag — come from the catalog, so a Polish first run looks for
  "faktur", "paragon", "umow", "-szkic" and "Do przeglądu".

## What the October run found

The run on 5 October 2026 shot every panel again and found three more faults,
all fixed:

- **Panels 5 and 7 still said "Tidy Folders"**, in the popover's title and
  the watching note. Neither had been shot since the rename.
- **The menu bar clock fell behind the files.** Every panel 5 read "Fri 25 Sep
  10:41", while the window under it listed screenshots from days later. The
  clock now comes from the capture.
- **Panel 7 lost the rules it was about.** Once rules were given to folders
  rather than copied into them, Downloads' settings said "Downloads uses every
  rule in the list", under a caption about rules of its own. The scene now
  leaves a rule out first.

## Adding a scene

1. Add a test to `AppStoreScreenshots` that walks the app there and calls
   `shoot`, or `shootSettings` for Settings.
2. If it needs something the invented Mac does not have, add it to `DemoMac`.
3. Add a panel to `panels.json` and its caption to every captions file.
4. `scripts/screenshots.sh --only=testYourScene`, then look at the panel.
