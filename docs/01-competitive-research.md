# Competitive Research — macOS File/Folder Organization Utilities

Research date: September 2026. Sources cited inline.
Companion docs: [02-macos26-design-research.md](02-macos26-design-research.md) · [03-product-spec.md](03-product-spec.md) · [04-design-spec.md](04-design-spec.md)

---

## 1. Folder Tidy (Tunabelly Software) — the direct comparable

Sources: [Product page](https://www.tunabellysoftware.com/folder_tidy/) · [User Guide](https://www.tunabellysoftware.com/support/folder_tidy_tutorial/) · [Mac App Store](https://apps.apple.com/us/app/folder-tidy/id486626129?mt=12)

**Interaction model:** One-shot, manual cleanup. Pick messy source folder → pick destination → click "Tidy." No background watching, no scheduling.

**Features:**
- 22 built-in rules (Pictures, Music, Spreadsheets, Source Code, PDFs, 3D models, etc.). Built-ins are locked (not editable) but can be enabled/disabled and reordered (order = priority).
- Custom rules via predicate editor: AND/OR conditions on kind, name-contains, extension, creation-date ranges, size, Finder tags. Docs example: "PNGs containing 'screenshot' from last 14 days → Recent Screenshots."
- Undo: immediate undo button after a tidy, plus a historical undo list — revert a tidy days later; restores hidden files and version-control metadata. Their marquee safety feature.
- Options: recursive subfolder search, drag-in ignore list, ignore aliases/tagged items, skip bundle contents, auto-remove empty folders, date-stamped destination folders.
- Performance marketing: multi-core (GCD), "8,500+ files in 4 seconds on M1 Pro."
- Uses standard macOS move ops — if a move fails, the file stays put.

**Pricing:** $2.99–$3 one-time on the Mac App Store (list $9.99, seemingly perpetually discounted). No subscription. macOS 10.13+.

**Praise** (4.7★, ~1.3K US ratings):
- Reliability at scale ("moved half a million files with confidence"; "45,000 items in minutes")
- One-click simplicity; "best option for the organizationally impaired"
- Undo is explicitly cited as the reason users trusted it
- A 2025 reviewer prefers it to AI alternatives because type-sorting is predictable

**Complaints:**
- "Files disappeared" — 1★ reviewer lost files; undo was unavailable after quitting (later versions improved undo safety/hidden-file restoration).
- Crashes/compatibility lag after macOS updates ("Doesn't work anymore?", Feb 2025).
- **Silent no-op due to Spotlight dependency** — the user guide admits Folder Tidy relies on Spotlight indexing; unindexed folders tidy zero files. A Jan 2025 review on macOS 15.2 ("Not doing what it says") matches this failure mode.
- Custom-rule confusion — unintended results requiring multiple attempts.
- **No real preview** — the documented workflow is act-then-undo (marketing loosely says "preview," docs show none).

**Takeaway:** wins on simplicity + trust (undo) + one-time price. Weak spots: Spotlight fragility, no genuine preview, dated UI, one-shot only.

---

## 2. Hazel (Noodlesoft) — the power benchmark

Sources: [noodlesoft.com](https://www.noodlesoft.com/) · [Store](https://store.noodlesoft.com/store/) · [Manual](https://www.noodlesoft.com/manual/hazel/hazel-basics/about-folders-rules/) · [Macworld review](https://www.macworld.com/article/632990/hazel-review-watches-folders-and-takes-automatic-action.html) · [What's New in Hazel 6](https://www.noodlesoft.com/whats-new-in-hazel-6/)

**Interaction model:** Continuous rule-based folder watching; a background daemon processes new/changed items automatically. Zero-touch after setup.

**Rule model:** per-folder rules; each = conditions (name, extension, kind, dates, size, download-source URL, Spotlight metadata, tags, file *contents* incl. on-the-fly OCR) → actions (move, copy, token/pattern rename, sort into subfolder, tag, archive, upload, import to Photos/Music, run AppleScript/JS/shell/Automator/Shortcuts, notify). Ordered, nestable, all/any/none logic, custom capture attributes.

**Distinctive:** OCR of PDFs/images + encrypted PDFs (Hazel 6, 2024); per-file Revert from Finder; App Sweep (app deleted → offers to remove its support files); Trash management by age/size; alerts when an expected file *doesn't* appear; Hazel 6.1 (2025) adds a macOS 26 Tahoe UI + cloud-only (iCloud dataless) file handling ([release notes](https://www.noodlesoft.com/kb/hazel-6-1-release-notes/)).

**Pricing:** $42 single, $65 family (5 Macs), $20 upgrade — one-time, direct-sale only, **not** on the Mac App Store (background watching + arbitrary-location manipulation + scripts don't fit the App Sandbox). 14-day trial.

**Strengths:** category king; Macworld Editors' Choice; unmatched depth; integrates the whole macOS automation stack.

**Weaknesses:** learning curve is the universal criticism (Macworld: requires "close study of the manual"; competitor comparison pages — [File Arbor vs Hazel](https://filearbor.com/blog/file-arbor-vs-hazel-comparison), [FilesDesk vs Hazel](https://filesdesk.app/blog/filesdesk-vs-hazel) — all attack this flank). Blank-slate problem: no useful default rules, you must design your own taxonomy. $42 is heavy for casual users. No one-click "clean this mess now" mode — it's a watcher, not a janitor.

---

## 3. Sparkle (Every) — the AI flagbearer

Sources: [makeitsparkle.co](https://makeitsparkle.co/) · [Introducing Sparkle](https://every.to/on-every/introducing-sparkle) · [iLounge](https://www.ilounge.com/articles/this-app-claims-it-can-organize-your-entire-mac-using-ai) · [21-day review](https://aooarchived.substack.com/p/21-days-with-sparkle-a-review)

**Interaction model:** Continuous, AI-driven, opinionated. Watches Desktop/Downloads/Documents (+ cloud-synced folders); imposes three buckets: Recents (<3 days old), AI Library (GPT classification of *filenames only*), Manual Library (hands-off). Drag a file back → it learns the exception. Has since expanded into a general "Mac cleaner" (junk/duplicates/screenshots, app uninstaller, natural-language commands, scheduled cleaning).

**Pricing:** Subscription — launched ~$5/mo, now from ~$9.25/mo (reviews cite ~$20/mo or $200/yr standalone; $30/mo Every bundle). 15-day trial.

**Strengths:** genuinely zero-effort; thousands of legacy files organized in minutes; learns exceptions; Manual Library respects existing systems (e.g. PARA); visual change log.

**Weaknesses:** subscription resistance is objection #1 (the 21-day reviewer liked it but refused $200/yr); loss of control (runs continuously, restructures into *its* three folders); miscategorization from filename-only classification (PDFs/EPUBs jumbled); privacy — filenames go to servers and are stored up to 30 days.

**Takeaway:** proved demand for "just make it tidy for me" *and* the three counter-positions a new app can own: no subscription, local privacy, user keeps control.

---

## 4. Smaller utilities & macOS built-ins

- **Clean** (free, [MAS](https://apps.apple.com/us/app/clean/id418412301?mt=12)): sweeps the Desktop into dated archive folders (by day/month) on a schedule; Finder-label exclusions. Sweeps, doesn't categorize; abandoned-tier.
- **Unclutter** ($19.99 one-time / Setapp — [unclutterapp.com](https://unclutterapp.com/)): slide-down panel with file staging + notes + clipboard history. Avoids clutter rather than cleaning it; adjacent category.
- **Easy File Organizer (Qiplex)** (~$25 one-time; free tier caps 30 files/sort — [qiplex.com](https://qiplex.com/software/easy-file-organizer/)): one-click organize by type/date/name/size, recursive, auto-organize, cross-platform. Reviewer verdict: "zero learning curve… but you'll outgrow it."
- **Ornix** (2025, freemium MAS — [kolee.kr](https://kolee.kr/apps/kolee-ornix)): menu-bar watcher marketed as "simpler, cheaper Hazel." Ships an organize **preview**, an action window with 1-click undo, scheduled cleanup, per-file conflict resolution (keep both/replace/skip), speed control. A new entrant already shipping the modern trust trifecta (preview + undo + conflicts).
- **2024–25 micro-app wave:** Tidy Downloads $4.99, Neatify $31, Downloads Director (free), File Sortify $9.99. The low end is crowded; differentiation is now UX + trust, not "can move files."
- **macOS built-ins:** [Desktop Stacks](https://support.apple.com/en-is/guide/mac-help/mh35846/mac) group desktop files visually by kind/date/tag but never move files, ignore folders, Desktop-only. Finder Smart Folders = saved live searches that never move anything. Finder "Clean Up/Sort By" is cosmetic. Apple solves visual clutter and *finding* — physically reorganizing folders remains third-party territory.

---

## 5. Newer AI organizers (2024–2026)

- **Sortio** ([getsortio.com](https://www.getsortio.com/)) — plain-English rule creation ("put invoices in Finance"), then autopilot. Mac + Windows.
- **Floxtop** ([floxtop.com](https://floxtop.com/)) — on-device ML, fully offline, content-aware classification + smart renaming. Direct counter to Sparkle's privacy objection.
- **VaultSort** ([vaultsort.com](https://www.vaultsort.com/blog/smart-categorize-mac-ai-file-organization)) — local content-reading categorization (Receipts, Tax Returns, Leases); "No cloud. No subscription. No rules to write."
- **NameQuick** ([namequick.app](https://www.namequick.app/blog/ai-file-organizer)) — AI renaming (vendor/invoice#/date extracted from content) + watch folders.
- **AI File Sorter** ([SourceForge](https://sourceforge.net/projects/ai-file-sorter/)) — open source, local or remote LLM, cross-platform.
- **FilesDesk / File Arbor** — position as "approachable Hazel" with one-click Quick Rules.

Pattern: the cohort converges on (a) natural-language rules, (b) content-aware classification, (c) local/on-device as a selling point, (d) subscription-for-cloud vs one-time-for-local.

---

## 6. Gap analysis — what users want that current apps don't deliver

1. **Trustworthy preview (dry run) before anything moves.** Folder Tidy acts-then-undoes; Hazel/Sparkle act continuously. The worst fear (per Folder Tidy's own 1★ "files disappeared") is not knowing what happened. Only newcomers (Ornix) ship a real preview. A diff-style "exactly what moves where" screen is the biggest trust feature and still rare.
2. **Middle ground between one-shot and full automation.** Users want "clean it now, and *offer* to keep it clean" — scheduled/notification-driven re-tidy without a daemon rearranging behind their back.
3. **Simplicity without a ceiling.** Hazel's learning curve is documented everywhere; simple apps get outgrown. Nobody nails progressive disclosure: great defaults → light customization → power rules.
4. **Robust file discovery.** Folder Tidy's Spotlight dependency causes silent failures; enumerate the filesystem directly. Post-OS-update reliability is a recurring churn driver for small utilities.
5. **Privacy-preserving intelligence.** Sparkle's server-side filename processing is its most-cited concern; the market answer (Floxtop/VaultSort) is on-device. Users want smart *and* "nothing leaves my Mac."
6. **No subscriptions for a utility.** Reviews repeatedly balk at $5–20/mo for file sorting; the accepted band is one-time $3–$42.
7. **Undo that survives quit/restart.** Folder Tidy's historical undo is loved; users who lost it were furious. Journaled persistent undo is table stakes users notice.
8. **Respect existing structure.** Sparkle users resent the forced taxonomy. Winner behavior: organize *within the user's folders*; drag-back = "never touch this again" (Sparkle's one universally praised interaction — steal it).
9. **Conflict + cloud handling.** Name collisions (keep both/replace/skip — Ornix) and iCloud dataless placeholders (Hazel only handled these properly in 6.1, 2025) trip up naive movers.

---

## 7. Positioning for the new app

> "Folder Tidy's simplicity and one-time price, Ornix's preview-and-undo trust model, a taste of Sparkle's intelligence — 100% on-device, no subscription, and it shows you everything before it moves anything."

The concrete feature consequences of this research live in [03-product-spec.md](03-product-spec.md).
