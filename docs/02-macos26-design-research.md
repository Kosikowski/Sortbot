# macOS 26 "Tahoe" Design Research

Research date: September 2026. Sources cited inline.
Companion docs: [01-competitive-research.md](01-competitive-research.md) · [04-design-spec.md](04-design-spec.md)

Context: the app targets **macOS 26 as its minimum OS**, so it can (and should) adopt the Liquid Glass design system fully, with no legacy fallbacks.

---

## 1. The Liquid Glass design system

### What it is
Introduced at WWDC 2025 (June 9, 2025), shipped in macOS Tahoe 26 (Sept 15, 2025). Liquid Glass is "a translucent material that reflects and refracts its surroundings, while dynamically transforming to help bring greater focus to content" — applied across controls, navigation, app icons, widgets, the Dock, and a fully transparent menu bar on macOS ([Apple Newsroom](https://www.apple.com/newsroom/2025/06/apple-introduces-a-delightful-and-elegant-new-software-design/) ; [Six Colors review](https://sixcolors.com/post/2025/09/macos-26-tahoe-review-power-under-glass/)).

### The core architectural principle: a layered model
Liquid Glass forms a **distinct functional layer for controls and navigation that floats above the content layer**. The cardinal rule from Apple's guidance:

> Liquid Glass is best reserved for the navigation layer that floats above the content of your app. **Never apply it to content itself** (lists, cards, tables, media).

Sidebars, toolbars, and tab bars float above content as glass "pods" no longer pinned to window edges ([Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) ; [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)).

### Key principles
- **Content first** — glass controls stay secondary to content; content scrolls *under* the glass chrome.
- **Depth through light** — hierarchy via lensing/refraction, not opacity.
- **Adaptive tinting** — glass picks up color from what's behind it; sidebars "reflect ambient light" from colorful content.
- **Semantic emphasis** — color/tint reserved for primary actions only.
- **Accessibility built in** — Reduce Transparency → frostier glass; Increase Contrast → visible borders; Reduce Motion → no elastic effects. All automatic with system components ([Liquid Glass guide](https://github.com/giorgio-a11y/liquid-glass-guide/blob/main/LIQUID-GLASS-GUIDE.md) ; [best-practices write-up](https://dev.to/diskcleankit/liquid-glass-in-swift-official-best-practices-for-ios-26-macos-tahoe-1coo)).

### Glass variants
- `.regular` — default; nearly all UI. Adaptive, medium transparency.
- `.clear` — high transparency. **Only** over media-rich content, when all three hold: content is photos/video, dimming won't hurt it, background is bold/bright.
- `.identity` — disables the effect (for conditional logic).
- Never mix `.regular` and `.clear` inconsistently on one surface.

### glassEffect vs. standard materials
- Use **standard system components** first — toolbars, sidebars, sheets, popovers, menus, alerts get Liquid Glass **automatically** when built with the macOS 26 SDK (Xcode 26). Most apps need zero glass code.
- Use `glassEffect()` only for **custom floating controls** (e.g., a custom overlay button cluster) that belong in the navigation layer.
- Standard materials (`.regularMaterial`, `.thinMaterial`, …) remain correct for **content-layer surfaces** — inspector panes, cards, grouped backgrounds. Glass is not a replacement for materials.

### Canonical Apple references
- [HIG Materials (Liquid Glass)](https://developer.apple.com/design/human-interface-guidelines/materials)
- [Liquid Glass overview](https://developer.apple.com/documentation/technologyoverviews/liquid-glass)
- [Adopting Liquid Glass (adoption checklist)](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views)
- [Landmarks sample app (official reference implementation)](https://developer.apple.com/documentation/SwiftUI/Landmarks-Building-an-app-with-Liquid-Glass)
- [WWDC25 — Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/)
- [WWDC25 — What's new in SwiftUI](https://developer.apple.com/videos/play/wwdc2025/256/)

---

## 2. SwiftUI API surface on macOS 26

### Glass effect APIs
```swift
.glassEffect()                                   // default: .regular in .capsule
.glassEffect(.regular, in: .rect(cornerRadius: 16))
.glassEffect(.regular.tint(.blue))               // tint — primary actions only
.glassEffect(.clear)                             // media backgrounds only

GlassEffectContainer(spacing: 30) { ... }        // REQUIRED for 2+ glass views:
                                                 // glass cannot sample glass; container
                                                 // shares sampling, merges nearby shapes,
                                                 // enables morphing
.glassEffectID("id", in: namespace)              // morph transitions between glass views
.glassEffectUnion(id:namespace:)                 // fuse several views into one glass shape
.glassEffectTransition(.matchedGeometry)         // or .materialize / .identity
```
Sources: [LiquidGlassReference](https://github.com/conorluddy/LiquidGlassReference) ; [Glass docs](https://developer.apple.com/documentation/swiftui/glass) ; [GlassEffectContainer & tint](https://mehmetbaykar.com/posts/swiftui-glass-effect-container-and-tint/)

### Buttons & controls
```swift
.buttonStyle(.glass)             // secondary actions, translucent, untinted
.buttonStyle(.glassProminent)    // primary action; tints with accentColor or .tint(...)
.buttonBorderShape(.capsule | .circle | .roundedRectangle)
.controlSize(.mini ... .extraLarge)   // controls are taller by default on Tahoe
```
- Bordered buttons now default to **capsule** shapes; toggles/switches restyled in glass; steppers larger with inline `format:` value display; menu item icons now **leading-aligned** on macOS — Apple says add icons only to the first item of a related group ([TrozWare SwiftUI for Mac 2025](https://troz.net/post/2025/swiftui-mac-2025/) ; [Appcircle WWDC25 write-up](https://appcircle.io/blog/wwdc-25-build-a-swiftui-app-with-the-new-design)).

### Toolbars
```swift
.toolbar {
    ToolbarItem { ... }              // auto-glass; items group onto shared glass pods
    ToolbarSpacer(.fixed)            // split items into separate glass groups
    ToolbarSpacer(.flexible)
}
.badge(3)                                // badge on toolbar buttons
.sharedBackgroundVisibility(.hidden)     // remove an item's glass pod
.scrollEdgeEffectStyle(.automatic|.soft|.hard, for: .top)  // legibility blur where
                                                           // content scrolls under chrome
```
Toolbar icons are **monochrome by default** — tint deliberately and sparingly.

### Layout / structure
```swift
.backgroundExtensionEffect()   // mirrors+blurs content to extend under sidebar/toolbar
NavigationSplitView { ... }    // sidebar now floats as glass, inset from window edges
.tabViewStyle(.sidebarAdaptable)  // Tab-based apps: tabs render as a real Mac sidebar
Tab("Search", systemImage:…, role: .search)
.navigationSubtitle("…")
.containerBackground(.clear, for: .navigation)
```

### Corner concentricity (new in 26)
```swift
ConcentricRectangle(corners: .concentric(minimum: .fixed(8)))  // radius derived from container
.containerShape(.rect(cornerRadius: 20))       // define the reference container shape
.rect(corners: .concentric, isUniform: true)   // shape-style shorthand
// CORRECTION (verified against the shipping macOS 26 SDK): the beta spellings
// `.containerConcentric` / RoundedRectangle(cornerRadius: .containerConcentric)
// were renamed before release and do not compile. ConcentricRectangle is Shape-only
// (not InsettableShape): stroke with .stroke(style:), not strokeBorder.
```
Nested corners stay geometrically concentric with the window/container (radius varies per-corner by inset distance). The container must conform to `RoundedRectangularShape` (`RoundedRectangle`, `Capsule`, `Circle` all do). ([Nil Coalescing](https://nilcoalescing.com/blog/ConcentricRectangleInSwiftUI/) ; [Create with Swift](https://www.createwithswift.com/exploring-concentricity-in-swiftui/))

### Windows (utility-app relevant)
```swift
WindowGroup { ... }
  .windowStyle(.hiddenTitleBar)                 // chromeless utility look
  .windowResizability(.contentSize)             // fixed-size utility window
  .containerBackground(.thinMaterial, for: .window)  // translucent window background
  .windowBackgroundDragBehavior(.enabled)       // drag window by its background
  .restorationBehavior(.disabled)
  .windowToolbarStyle(.unified)
Settings { SettingsView() }                     // standard ⌘, settings window
```
Wrapping content in a `ScrollView` makes the title bar transparent so content scrolls behind it. ([Window backgrounds](https://nilcoalescing.com/blog/CustomizingMacOSWindowBackgroundInSwiftUI/) ; [Toolbar styles](https://nilcoalescing.com/blog/AGuideToMacOSToolbarStylesInSwiftUI/))

### App icons: Icon Composer & the `.icon` format
- **Icon Composer** ships with Xcode 26. Produces a single **`.icon`** file: a layered dynamic asset (background + up to 4 foreground layers, each with specularity, translucency/frost, shadow).
- All macOS icons are now **rounded-rectangle**, concentric with the system grid — no freeform icons (non-conforming icons get squashed onto a plate).
- Design **Default, Dark, Mono**; the system generates Clear and Tinted variants automatically.
- Workflow: design opaque SVG/PNG layers → import to Icon Composer → set materials → drop into Xcode; name it "AppIcon" for automatic fallback. Backwards-compatible to macOS 11.
- Sources: [Use Your Loaf](https://useyourloaf.com/blog/adding-icon-composer-icons-to-xcode/) ; [praeclarum](https://praeclarum.org/2025/09/12/app-icons.html) ; [HIG App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)

---

## 3. Design patterns for a small macOS utility app

### App shape: single window vs. menu bar extra
- **`MenuBarExtra`** scene: for utilities needed *even when the app isn't active* (toggles, monitors, quick capture). Two styles: `.menu` (pull-down — text/buttons/dividers only) and `.window` (chromeless anchored panel — full SwiftUI). Combine freely with `WindowGroup` + `Settings` in one app. Caveat: a menu-bar-only app is terminated if the user removes its status item. ([MenuBarExtra docs](https://developer.apple.com/documentation/SwiftUI/MenuBarExtra) ; [menu bar utility guide](https://nilcoalescing.com/blog/BuildAMacOSMenuBarUtilityInSwiftUI/) ; [scene types](https://nilcoalescing.com/blog/ScenesTypesInASwiftUIMacApp/))
- **Single window**: for a drop-and-process utility, one `WindowGroup` (or `Window` for one-instance), `.windowResizability(.contentSize)` if content-sized, standard traffic lights, unified toolbar. Don't invent chrome.
- **Settings**: always the standard `Settings` scene (⌘,). Use `Form` + `.formStyle(.grouped)` for automatic modern layout.

### Permission priming (file access)
- **Ask in context, not up front** ([permission priming patterns](https://www.useronboard.com/onboarding-ux-patterns/permission-priming/)).
- Cleanest sandboxed pattern: **`NSOpenPanel`/`.fileImporter` is itself the consent UI** — user selection grants a sandbox extension with no system alert. Persist across launches with **security-scoped bookmarks** ([mastering file access](https://codebit-inc.com/blog/mastering-file-access-macos-sandboxed-apps/) ; [Apple security guide](https://support.apple.com/guide/security/controlling-app-access-to-files-secddd1d86a6/web)).
- If a TCC prompt is unavoidable (Desktop/Documents/Downloads, Full Disk Access), show a one-sentence **pre-prompt explainer**; if denied, show an inline recovery state deep-linking to System Settings — never a dead end.
- Keep onboarding to **one screen or zero**; prefer an instructive empty state over an onboarding sequence.

### Empty states
- `ContentUnavailableView` (macOS 14+) gives the standard system look: SF Symbol + title + description + optional action ([docs](https://developer.apple.com/documentation/swiftui/contentunavailableview)). For a drop-based utility, the empty state *is* the primary UI: "Drop a folder here" + drop zone + an "Open…" button as an equal path.

### Drag and drop
- Modern APIs: `Transferable` + `.draggable(_:)` + `.dropDestination(for:action:isTargeted:)`; use `isTargeted` to render a hover affordance (highlight ring/tint) ([Adopting drag and drop](https://developer.apple.com/documentation/SwiftUI/Adopting-drag-and-drop-using-SwiftUI)).
- Make the whole window a drop target, not just the visual zone; always offer a click alternative (Open panel); show a visible state change while a drag hovers.

---

## 4. Inspiration & craft: typography, spacing, well-designed utilities

### Apps worth studying (macOS 26 era)
- **Tot** (Iconfactory) — canonical minimal Mac utility: one small window, zero chrome.
- **Craft, Reeder, Screens** — early high-quality Liquid Glass adopters ([roundup](https://alexgtech.com/reviews/the-best-macos-tahoe-apps-in-2026-9-utilities-that-fix-what-liquid-glass-forgot)).
- **OpenMark** — markdown editor built natively for Tahoe ([blog](https://openmarkapp.com/blog/macos-tahoe-apps-liquid-glass)).
- **Sindre Sorhus's utilities** — exemplary minimal menu-bar + settings-window structure.
- Apple's **Landmarks** sample is the official reference implementation.

### Typography (SF Pro)
- The system font on macOS is **SF Pro**; never bundle it — use `.font(.body)` etc. so tracking/optical sizing adjust automatically.
- macOS text-style scale: **body = 13 pt Regular** (default control size), large title = 26 pt, captions down to 10 pt. Minimum text 11 pt; avoid ultralight/thin weights. ([HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography))
- Use semantic styles (`.title2`, `.body`, `.callout`, `.caption`) + semantic colors (`.primary`, `.secondary`) — they adapt to vibrancy on glass automatically.

### Spacing & layout heuristics
- **8 pt grid** (4 pt fine adjustments); ~20 pt window content margins feel native.
- Controls are slightly **taller on Tahoe** — accept the new default heights, don't compress.
- Corner radii: always **`.continuous`**; prefer `ConcentricRectangle`/`.containerConcentric` over hardcoding nested radii; fallbacks: 16 pt large containers → 10–12 pt medium → 6–8 pt small → `Capsule` for pills.
- One accent color, applied only to the primary action. Everything else monochrome/secondary.

---

## 5. Do / Don't for a simple modern macOS 26 utility app

**DO**
- ✅ Build with the macOS 26 SDK and standard SwiftUI components — Liquid Glass toolbars, sidebars, sheets, alerts, and controls come free.
- ✅ Reserve `glassEffect()` for custom floating controls only; wrap any group of 2+ glass views in `GlassEffectContainer`.
- ✅ `.buttonStyle(.glassProminent)` + `.tint` for the single primary action; `.glass` (untinted) for secondary.
- ✅ Use `ToolbarSpacer` to group toolbar items semantically; accept monochrome toolbar icons.
- ✅ Use `ConcentricRectangle` / `.containerConcentric` so nested corners align with the rounder Tahoe window corners.
- ✅ Ship a layered `.icon` made in Icon Composer (Default/Dark/Mono), named AppIcon, on the rounded-rect grid.
- ✅ Structure as `WindowGroup` (+ optional `MenuBarExtra`) + `Settings` scene; `Form` + `.formStyle(.grouped)` for settings.
- ✅ Let the open panel be your permission UX; persist with security-scoped bookmarks; explain before any TCC prompt in one sentence.
- ✅ Make the empty state the hero: drop zone with `isTargeted` highlight + an equivalent "Open…" button.
- ✅ Semantic fonts/colors, 8 pt grid, one accent color; test with Reduce Transparency and Increase Contrast on.

**DON'T**
- ❌ Apply glass to content (lists, tables, cards, media) or as a full-window background.
- ❌ Stack glass on glass outside a `GlassEffectContainer` (glass cannot sample glass).
- ❌ Use `.clear` glass anywhere except over bold media, or mix `.regular`/`.clear` on one surface.
- ❌ Tint everything — tint is meaning (primary/destructive), not decoration.
- ❌ Hardcode nested corner radii, use non-`.continuous` corners, or ship a square/freeform icon.
- ❌ Recreate toolbars/sidebars with custom `.background(.ultraThinMaterial)` chrome — use real components so scroll-edge effects and accessibility behaviors work.
- ❌ Front-load onboarding or permission requests; never leave a denied-permission dead end.
- ❌ Fight the new defaults (taller controls, capsule buttons, floating sidebar) with compact custom overrides — it instantly reads as pre-Tahoe.
