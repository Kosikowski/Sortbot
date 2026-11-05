import AppKit
import PurchaseCore
import PurchaseTestKit
import SwiftUI
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

// MARK: - The store behind the window

/// Everything Settings can ask of the rest of the app, kept in memory, with a
/// switch to refuse every write.
private final class SmokeSettingsStore: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case refused }

    private let lock = NSLock()
    private var stored: SettingsSnapshot
    private var destinations: [FolderID: FolderDestination] = [:]
    private var hint: String?
    private var access: TidyAccess = .unlocked
    private var loginResult: LoginItemState?
    private var loginThrows = false
    private var refusesWrites = false
    private var holdsAccess = false
    private var accessWaiters: [CheckedContinuation<Void, Never>] = []

    private var deleted: [RuleID] = []
    private var forgotten: [FolderID] = []
    private var switched: [RuleID: Bool] = [:]
    private var resetCount = 0
    private var policies: [FolderID: WatchPolicy] = [:]
    private var loginWrites: [Bool] = []

    // What the window asked of the store, read under the lock: a test reads
    // these while writes the window fired off may still be landing.
    var deletedRules: [RuleID] { lock.withLock { deleted } }
    var forgottenFolders: [FolderID] { lock.withLock { forgotten } }
    var switchedRules: [RuleID: Bool] { lock.withLock { switched } }
    var resets: Int { lock.withLock { resetCount } }
    var watchPolicies: [FolderID: WatchPolicy] { lock.withLock { policies } }
    var launchAtLoginWrites: [Bool] { lock.withLock { loginWrites } }

    init(_ snapshot: SettingsSnapshot) {
        stored = snapshot
    }

    /// A rule of the list as the store has it now.
    func rule(_ id: RuleID) -> TidyRule? {
        lock.withLock { stored.customRules.first { $0.id == id } }
    }

    /// Whether the store has `folder` swept rather than sorted.
    func sweeps(_ folder: FolderID) -> Bool {
        lock.withLock { stored.folders.first { $0.id == folder }?.archivesInsteadOfSorting ?? false }
    }

    func setDestination(_ destination: FolderDestination, for folder: FolderID) {
        lock.withLock { destinations[folder] = destination }
    }
    func setHint(_ text: String?) { lock.withLock { hint = text } }
    func setAccess(_ value: TidyAccess) { lock.withLock { access = value } }
    func setLoginResult(_ value: LoginItemState?, throws: Bool = false) {
        lock.withLock {
            loginResult = value
            loginThrows = `throws`
        }
    }
    func setRefusesWrites(_ value: Bool) { lock.withLock { refusesWrites = value } }

    /// Holds every `tidyAccess()` until `releaseAccess()`, so the store can be
    /// caught before it has answered.
    func holdAccess() { lock.withLock { holdsAccess = true } }

    func releaseAccess() {
        let waiting = lock.withLock {
            holdsAccess = false
            defer { accessWaiters = [] }
            return accessWaiters
        }
        for waiter in waiting { waiter.resume() }
    }

    private func write(_ change: () -> Void = {}) throws {
        try lock.withLock {
            if refusesWrites { throw Failure.refused }
            change()
        }
    }

    func snapshot() async -> SettingsSnapshot { lock.withLock { stored } }

    var destinationIsDated: Bool { lock.withLock { stored.destination.isDated } }
    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {
        try write { edit(&stored.options) }
    }
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {
        try write {
            guard let index = stored.customRules.firstIndex(where: { $0.id == ruleID }) else { return }
            let scope = stored.customRules[index].scope
            stored.customRules[index].scope = applies
                ? scope.adding(folder)
                : scope.removing(folder, known: Set(stored.folders.map(\.id)))
        }
    }

    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {
        try write {
            stored.folders = stored.folders.map { folder in
                guard folder.id == id else { return folder }
                return FolderSummary(
                    id: folder.id, displayName: folder.displayName, path: folder.path,
                    hasLostAccess: folder.hasLostAccess, watchPolicy: folder.watchPolicy,
                    schedule: folder.schedule, archivesInsteadOfSorting: isEnabled
                )
            }
        }
    }

    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {
        try write { edit(&stored.exclusions) }
    }

    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        try write {
            switch placement {
            case .first: stored.customRules.insert(rule, at: 0)
            case .last: stored.customRules.append(rule)
            }
        }
    }

    func setCustomRuleOrder(_ ids: [RuleID]) async throws { try write() }

    func updateCustomRule(_ rule: TidyRule) async throws {
        try write {
            guard let index = stored.customRules.firstIndex(where: { $0.id == rule.id }) else { return }
            stored.customRules[index] = rule
        }
    }

    func deleteCustomRule(id: RuleID) async throws {
        try write {
            deleted.append(id)
            stored.customRules.removeAll { $0.id == id }
        }
    }

    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {
        try write {
            switched[id] = isEnabled
            guard let index = stored.customRules.firstIndex(where: { $0.id == id }) else { return }
            stored.customRules[index].isEnabled = isEnabled
        }
    }

    func resetRulesToShipped() async throws {
        try write {
            resetCount += 1
            stored.customRules = ShippedRules.all
        }
    }

    func setDestinationInPlace() async throws {
        try write {
            stored.destination = .inPlace
            stored.destinationFolder = nil
        }
    }

    func setDestinationFolder(at url: URL) async throws { try write() }
    func setDestinationIsDated(_ isDated: Bool) async throws {
        try write { stored.destination = stored.destination.settingDated(isDated) }
    }

    func forgetFolder(id: FolderID) async throws {
        try write {
            forgotten.append(id)
            stored.folders.removeAll { $0.id == id }
            for index in stored.customRules.indices {
                stored.customRules[index].scope = stored.customRules[index].scope.forgetting(id)
            }
        }
    }

    func folderDestinationIsDated(_ folder: FolderID) -> Bool? {
        lock.withLock { destinations[folder]?.setting?.isDated }
    }

    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {
        try write {
            var policy = policies[id] ?? stored.folders.first { $0.id == id }?.watchPolicy ?? .disabled
            edit(&policy)
            policies[id] = policy
        }
    }
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws { try write() }

    func folderDestination(for id: FolderID) async -> FolderDestination {
        lock.withLock { destinations[id] ?? .followingGlobal }
    }

    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {
        try write { destinations[id] = FolderDestination(setting: setting) }
    }

    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws { try write() }
    func reminderHint() async -> String? { lock.withLock { hint } }

    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState {
        try lock.withLock {
            loginWrites.append(isEnabled)
            if loginThrows { throw Failure.refused }
            let achieved = loginResult ?? LoginItemState(isOn: isEnabled)
            stored.loginItem = achieved
            return achieved
        }
    }

    func tidyAccess() async -> TidyAccess {
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            let waits = lock.withLock {
                if holdsAccess { accessWaiters.append(waiter) }
                return holdsAccess
            }
            if !waits { waiter.resume() }
        }
        return lock.withLock { access }
    }
}

// MARK: - A window to draw in

/// One view, drawn in a borderless window far off screen, for as long as a
/// test looks at it.
///
/// What it shows is read back through the accessibility tree, which is where
/// SwiftUI puts the words it draws, and `press` acts through the same tree,
/// as VoiceOver would. History and the unlock sheet are drawn on it too.
@MainActor
final class SmokeStage {
    let window: NSWindow

    init<Content: View>(_ content: Content, size: CGSize, scheme: ColorScheme = .light) {
        // SwiftUI builds its accessibility tree only once something assistive
        // has asked for it, and this is how such a client asks.
        _ = NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"),
            with: NSNumber(value: true),
            with: "AXEnhancedUserInterface"
        )
        let frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let host = NSHostingView(
            rootView: content
                .environment(\.colorScheme, scheme)
                .environment(\.isSnapshotRendering, true)
        )
        host.frame = frame
        window.contentView = host
        // Ordered in, though far off screen: a window that is not is given
        // no sheets.
        window.orderFrontRegardless()
    }

    /// Lets layout, the run loop and the view's own tasks go round a few times.
    func settle(turns: Int = 2) async {
        for _ in 0 ..< turns { await turn() }
    }

    /// Goes round until `condition` holds, or a generous number of times has
    /// passed without it — which the caller's own expectation then reports.
    func settle(until condition: () -> Bool) async {
        var left = 150
        while !condition(), left > 0 {
            await turn()
            left -= 1
        }
        await settle()
    }

    private func turn() async {
        pump()
        // The view's tasks, and the store's answers to them, run on the main
        // actor this test holds; yielding is what lets them in.
        for _ in 0 ..< 4 { await Task.yield() }
    }

    private func pump() {
        for window in windows { window.contentView?.layoutSubtreeIfNeeded() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
    }

    /// This window and every sheet stacked on it, outermost first.
    var windows: [NSWindow] {
        var all = [window]
        while let sheet = all.last?.attachedSheet { all.append(sheet) }
        return all
    }

    var sheetCount: Int { windows.count - 1 }

    /// What the frontmost window says, read once: every walk of the tree
    /// costs a pass over everything on screen.
    func read() -> Reading {
        Reading(texts: nodes.flatMap { [$0.label, $0.value].compactMap(\.self) })
    }

    func shows(_ text: String) -> Bool {
        read().shows(text)
    }

    /// Presses the first control in the frontmost window labelled `label`.
    @discardableResult
    func press(_ label: String) async -> Bool {
        await press { $0.label == label }
    }

    /// Presses the first checkbox after the text that labels it, which is how
    /// a switch in a grouped form is laid out for VoiceOver.
    @discardableResult
    func pressCheckbox(after text: String) async -> Bool {
        let all = nodes
        guard let start = all.firstIndex(where: { $0.label == text || $0.value == text }),
              let box = all[start...].first(where: { $0.role == NSAccessibility.Role.checkBox.rawValue })
        else { return false }
        return await press(box)
    }

    /// Presses the control `matches` picks out — the `occurrence`th of them,
    /// counting from zero, when there are several.
    /// Presses the checkbox of a row in a list, which is labelled with the
    /// row's name and then whatever else the row says.
    @discardableResult
    func pressCheckbox(named name: String) async -> Bool {
        await press { $0.role == NSAccessibility.Role.checkBox.rawValue && ($0.label ?? "").hasPrefix(name) }
    }

    @discardableResult
    func press(occurrence: Int = 0, where matches: (Node) -> Bool) async -> Bool {
        let found = nodes.filter(matches)
        guard found.indices.contains(occurrence) else { return false }
        return await press(found[occurrence])
    }

    /// How many elements in the frontmost window `matches` picks out.
    func count(where matches: (Node) -> Bool) -> Int {
        nodes.count(where: matches)
    }

    /// Where in the frontmost window the first element labelled `label` sits,
    /// at its centre: where a click on it would land.
    func centre(of label: String) -> NSPoint? {
        guard let node = nodes.first(where: { $0.label == label }),
              let frame = (node.element as AnyObject).accessibilityFrame?()
        else { return nil }
        return windows.last?.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
    }

    /// Every view of type `T` in the frontmost window.
    func views<T: NSView>(of type: T.Type) -> [T] {
        func all(_ view: NSView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap(all)
        }
        return windows.last?.contentView.map(all) ?? []
    }

    private func press(_ node: Node) async -> Bool {
        let pressed: Bool
        // A switch in a form, and an alert's button, are AppKit controls,
        // which a click reaches more surely than an accessibility press.
        if let control = node.element as? NSControl ?? (node.element as? NSCell)?.controlView as? NSControl {
            control.performClick(nil)
            pressed = true
        } else {
            pressed = (node.element as AnyObject).accessibilityPerformPress?() ?? false
        }
        await settle()
        return pressed
    }

    /// Types into the text field whose label starts with `label`, as a person
    /// would, and presses Return when `submits`.
    @discardableResult
    func type(_ text: String, into label: String, submits: Bool = true) async -> Bool {
        guard let node = nodes.first(where: {
                  $0.role == NSAccessibility.Role.textField.rawValue && ($0.label ?? "").hasPrefix(label)
              }),
              let field = (node.element as? NSCell)?.controlView as? NSTextField ?? node.element as? NSTextField,
              field.window?.makeFirstResponder(field) == true,
              let editor = field.currentEditor() as? NSTextView
        else { return false }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        await settle()
        if submits {
            editor.insertNewline(nil)
            await settle()
        }
        return true
    }

    /// Scrolls everything scrollable in the frontmost window to its end, so
    /// what a lazily drawn form keeps below the fold is drawn too.
    func scrollToEnd() async {
        func scroll(_ view: NSView) {
            if let scrollView = view as? NSScrollView, let document = scrollView.documentView {
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.maxY : 0))
            }
            view.subviews.forEach(scroll)
        }
        if let content = windows.last?.contentView { scroll(content) }
        await settle()
    }

    /// Whether the frontmost window drew anything but one flat colour.
    var isPainted: Bool {
        guard let view = windows.last?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        var colours = Set<[Int]>()
        let step = max(1, min(rep.pixelsWide, rep.pixelsHigh) / 24)
        for x in stride(from: 0, to: rep.pixelsWide, by: step) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                colours.insert([colour.redComponent, colour.greenComponent, colour.blueComponent].map { Int($0 * 255) })
            }
        }
        return colours.count > 1
    }

    /// Takes the window away, sheets and all. Not by ending each sheet: that
    /// animates, at a quarter of a second a sheet, and ordering the window out
    /// takes its sheets with it.
    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }

    /// Switches to the `index`th tab, as a click on the tab bar would.
    func selectTab(at index: Int) async {
        func tabView(in view: NSView) -> NSTabView? {
            (view as? NSTabView) ?? view.subviews.lazy.compactMap(tabView(in:)).first
        }
        if let content = window.contentView { tabView(in: content)?.selectTabViewItem(at: index) }
        await settle()
    }

    struct Reading {
        let texts: [String]

        /// Whether any text contains `text`.
        func shows(_ text: String) -> Bool {
            texts.contains { $0.contains(text) }
        }

        /// How many texts are exactly `text`.
        func count(of text: String) -> Int {
            texts.count(where: { $0 == text })
        }
    }

    struct Node {
        let element: Any
        let role: String?
        let label: String?
        let value: String?
    }

    private var nodes: [Node] {
        guard let content = windows.last?.contentView else { return [] }
        var found: [Node] = []
        var tables: Set<ObjectIdentifier> = []
        collect(content, tables: &tables, into: &found)
        // A List inside a form row is not among the form's accessibility
        // children at all, so it is found by looking at the views.
        for table in Self.tables(in: content) where !tables.contains(ObjectIdentifier(table)) {
            collect(table, tables: &tables, into: &found)
        }
        return found
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables(in:))
    }

    private func collect(
        _ element: Any,
        depth: Int = 0,
        tables: inout Set<ObjectIdentifier>,
        into found: inout [Node]
    ) {
        guard depth < 64 else { return }
        let node = element as AnyObject
        let valueSelector = NSSelectorFromString("accessibilityValue")
        var value: String?
        if let object = node as? NSObject, object.responds(to: valueSelector) {
            value = object.perform(valueSelector)?.takeUnretainedValue() as? String
        }
        found.append(
            Node(
                element: element,
                role: (node.accessibilityRole?() ?? nil)?.rawValue,
                label: [node.accessibilityLabel?() ?? nil, node.accessibilityTitle?() ?? nil]
                    .compactMap(\.self)
                    .first { !$0.isEmpty },
                value: value
            )
        )
        // A List's rows are cells of a table, which lists its rows to
        // VoiceOver but leaves what is in them to be asked of each cell.
        if let table = element as? NSTableView {
            tables.insert(ObjectIdentifier(table))
            for row in 0 ..< table.numberOfRows {
                for cell in table.rowView(atRow: row, makeIfNecessary: false)?.subviews ?? [] {
                    collect(cell, depth: depth + 1, tables: &tables, into: &found)
                }
            }
            return
        }
        for child in (node.accessibilityChildren?() ?? nil) ?? [] {
            collect(child, depth: depth + 1, tables: &tables, into: &found)
        }
    }
}

// MARK: - Samples

private enum SmokeSample {
    static let downloads = FolderSummary(
        id: FolderID(),
        displayName: "Downloads",
        path: "/Users/tester/Downloads",
        hasLostAccess: false
    )

    static func snapshot(
        rules: [TidyRule] = ShippedRules.all,
        folders: [FolderSummary] = [downloads],
        exclusions: ExclusionPolicy = .standard,
        loginItem: LoginItemState = .off,
        destination: DestinationSetting = .inPlace,
        destinationFolder: FolderSummary? = nil
    ) -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: exclusions,
            customRules: rules,
            folders: folders,
            loginItem: loginItem,
            destination: destination,
            destinationFolder: destinationFolder
        )
    }

    /// A folder tidied files can be filed into.
    static let archive = FolderSummary(
        id: FolderID(),
        displayName: "Sorted",
        path: "/Volumes/Archive/Sorted",
        hasLostAccess: false
    )

    /// A rule the sentence builder cannot hold: a glob inside a negation.
    static let unopenable = TidyRule(
        id: RuleID("custom.unopenable"),
        name: "Not drafts",
        destinationSubpath: "Kept",
        condition: .not(.nameMatchesGlob("*draft*"))
    )

    static func ownRule(_ name: String, scope: RuleScope = .allFolders) -> TidyRule {
        TidyRule(
            id: RuleID("custom.own.\(name)"),
            name: name,
            destinationSubpath: name,
            condition: .pathExtensionIn(["pdf"]),
            scope: scope
        )
    }

    static let desktop = FolderSummary(
        id: FolderID(),
        displayName: "Desktop",
        path: "/Users/tester/Desktop",
        hasLostAccess: false
    )
}

/// Settings over `store`, on `tab`, as the app shows it: with a navigator the
/// main window shares.
@MainActor
private func settingsStage(
    _ store: SmokeSettingsStore,
    tab: SettingsNavigator.Tab = .general,
    scheme: ColorScheme = .light
) async -> (SmokeStage, SettingsViewModel, SettingsNavigator) {
    let viewModel = SettingsViewModel(store: store, snapshot: await store.snapshot())
    let navigator = SettingsNavigator()
    navigator.tab = tab
    let stage = SmokeStage(
        SettingsView(viewModel: viewModel).environment(navigator),
        size: CGSize(width: 640, height: 540),
        scheme: scheme
    )
    await stage.settle()
    return (stage, viewModel, navigator)
}

// MARK: - The window and its tabs

extension DrawnWindows {
    @Suite("Settings, drawn — every tab", .serialized)
    @MainActor
    struct SettingsRenderSmokeTests {
        /// What each tab says that no other does.
        private static let marks: [SettingsNavigator.Tab: String] = [
            .general: "Include files inside subfolders",
            .rules: "Restore Default Rules…",
            .folders: "Remembered folders",
            .exclusions: "Never move these",
            .pro: "Unlocked. Thank you for buying Sortbot."
        ]

        @Test(
            "Every tab draws its own controls, in light and in dark",
            arguments: [SettingsNavigator.Tab.general, .rules, .folders, .exclusions, .pro],
            [ColorScheme.light, .dark]
        )
        func everyTab(tab: SettingsNavigator.Tab, scheme: ColorScheme) async throws {
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot()), tab: tab, scheme: scheme)
            defer { stage.close() }

            let mark = try #require(Self.marks[tab])
            await stage.settle(until: { stage.shows(mark) })
            let screen = stage.read()
            #expect(screen.shows(mark))
            for name in ["General", "Rules", "Folders", "Exclusions", "Pro"] {
                #expect(screen.texts.contains(name), "the tab bar names \(name)")
            }
            #expect(!screen.texts.contains("StoreKit"))
            #expect(stage.isPainted)
        }

        @Test("A debug build's StoreKit tab comes last and shows what it is given")
        func testingTab() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let navigator = SettingsNavigator()
            navigator.tab = .testing
            let viewModel = SettingsViewModel(store: store, snapshot: await store.snapshot())
            let stage = SmokeStage(
                SettingsView(viewModel: viewModel) { Text(verbatim: "Purchase panel") }.environment(navigator),
                size: CGSize(width: 640, height: 540)
            )
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Purchase panel") })

            let screen = stage.read()
            #expect(screen.texts.contains("StoreKit"))
            #expect(screen.shows("Purchase panel"))
        }

        @Test("Without a navigator from the main window, Settings opens on General and switches tabs by itself")
        func withoutNavigator() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let viewModel = SettingsViewModel(store: store, snapshot: await store.snapshot())
            let stage = SmokeStage(SettingsView(viewModel: viewModel), size: CGSize(width: 640, height: 540))
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Include files inside subfolders") })
            #expect(stage.shows("Include files inside subfolders"))

            await stage.selectTab(at: 1)
            await stage.settle(until: { stage.shows("Restore Default Rules…") })
            #expect(stage.shows("Restore Default Rules…"))
        }

        @Test("Coming back to the front reads the store again")
        func reloadsOnActivation() async throws {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: []))
            let (stage, viewModel, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }
            try await store.addCustomRule(SmokeSample.ownRule("Arrived later"), at: .last)

            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
            await stage.settle(until: { stage.shows("Arrived later") })

            #expect(viewModel.snapshot.customRules.map(\.name) == ["Arrived later"])
            #expect(stage.shows("Arrived later"))
        }
    }

    // MARK: - General

    @Suite("Settings, drawn — General", .serialized)
    @MainActor
    struct GeneralSettingsRenderTests {
        /// Both choices are titled "Then" on screen, under headings that say
        /// what they answer; VoiceOver read the two of them as "Then" alone.
        @Test("The two “Then” choices are told apart by the question each answers")
        func thenChoicesAreToldApart() async {
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot()))
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Download, then move") })

            let radioGroup = NSAccessibility.Role.radioGroup.rawValue
            for question in ["When a file of the same name exists", "Files not downloaded from iCloud"] {
                #expect(stage.count { $0.role == radioGroup && $0.label == question } == 1, "\(question)")
            }
            #expect(stage.count { $0.role == radioGroup && $0.label == "Then" } == 0)
        }

        @Test("Filing into another folder names it, and offers each tidy a dated folder")
        func anotherFolder() async {
            let archive = SmokeSample.archive
            let store = SmokeSettingsStore(
                SmokeSample.snapshot(destination: .folder(id: archive.id, isDated: true), destinationFolder: archive)
            )
            let (stage, _, _) = await settingsStage(store)
            defer { stage.close() }

            let screen = stage.read()
            #expect(screen.shows("/Volumes/Archive/Sorted"))
            #expect(screen.shows("Give each sort its own dated folder"))
            #expect(screen.shows(SettingsViewModel.datedFolderExample()))
            #expect(screen.texts.contains("Choose…"))

            #expect(await stage.pressCheckbox(after: "Give each sort its own dated folder"))
            await stage.settle(until: { store.destinationIsDated == false })
            #expect(store.destinationIsDated == false)
        }

        @Test("A destination the app can no longer open says so")
        func lostDestination() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(destination: .folder(id: FolderID(), isDated: false)))
            let (stage, _, _) = await settingsStage(store)
            defer { stage.close() }

            #expect(stage.shows("This folder can no longer be opened"))
        }

        @Test("Filing in place again is one press, and forgets the folder")
        func backInPlace() async {
            let archive = SmokeSample.archive
            let store = SmokeSettingsStore(
                SmokeSample.snapshot(destination: .folder(id: archive.id, isDated: false), destinationFolder: archive)
            )
            let (stage, viewModel, _) = await settingsStage(store)
            defer { stage.close() }

            #expect(await stage.press("In the folder being sorted"))
            await stage.settle(until: { !stage.shows("/Volumes/Archive/Sorted") })

            #expect(viewModel.snapshot.destination == .inPlace)
            #expect(!stage.shows("Give each sort its own dated folder"))
        }

        @Test("Each choice in the form reaches the store")
        func choicesReachTheStore() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let (stage, viewModel, _) = await settingsStage(store)
            defer { stage.close() }

            #expect(await stage.press("Replace it"))
            #expect(await stage.press("Download, then move"))
            #expect(await stage.pressCheckbox(after: "Include files inside subfolders"))
            #expect(await stage.pressCheckbox(after: "Remove folders left empty"))
            #expect(await stage.pressCheckbox(after: "Sort loose folders too, not only files"))
            await stage.settle(until: { viewModel.snapshot.options.movesFolders })

            let options = await store.snapshot().options
            #expect(options.defaultConflictResolution == .replace)
            #expect(options.datalessPolicy == .download)
            #expect(options.includesSubfolders != TidyOptions.standard.includesSubfolders)
            #expect(options.removesEmptiedFolders != TidyOptions.standard.removesEmptiedFolders)
            #expect(options.movesFolders)
        }

        @Test("A login item waiting for approval says what to do, under the switch and in the bar")
        func loginItemNeedsApproval() async {
            let remediation = "Approve Sortbot in System Settings › General › Login Items."
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            store.setLoginResult(LoginItemState(isOn: false, remediation: remediation))
            let (stage, viewModel, _) = await settingsStage(store)
            defer { stage.close() }

            #expect(await stage.pressCheckbox(after: "Keep Sortbot in the menu bar after logging in"))
            await stage.settle(until: { viewModel.warning != nil })

            #expect(store.launchAtLoginWrites == [true])
            #expect(viewModel.warning == remediation)
            let screen = stage.read()
            #expect(screen.texts.count(where: { $0.contains(remediation) }) >= 2)
            #expect(!screen.shows("You can also turn this off in System Settings"))
        }

        @Test("The warning bar is a button, and pressing it dismisses the warning")
        func warningDismisses() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            store.setLoginResult(nil, throws: true)
            let (stage, viewModel, _) = await settingsStage(store)
            defer { stage.close() }
            await viewModel.setLaunchAtLogin(true)
            let warning = viewModel.warning ?? ""
            await stage.settle(until: { stage.shows(warning) })

            #expect(warning.hasPrefix("Could not change the login item"))
            #expect(await stage.press(warning))
            #expect(viewModel.warning == nil)
            #expect(!stage.shows("Could not change the login item"))
        }

        @Test("A change the store refuses is said in the bar")
        func refusedWrite() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let (stage, viewModel, _) = await settingsStage(store)
            defer { stage.close() }
            store.setRefusesWrites(true)

            #expect(await stage.press("Skip the file"))
            await stage.settle(until: { viewModel.warning != nil })

            #expect(stage.shows("That change could not be saved"))
        }
    }

    // MARK: - Rules

    @Suite("Settings, drawn — Rules", .serialized)
    @MainActor
    struct RulesSettingsRenderTests {
        @Test("An empty list still offers a way to add a rule, and to restore the defaults")
        func emptyList() async {
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(rules: [])), tab: .rules)
            defer { stage.close() }

            let screen = stage.read()
            #expect(screen.texts.contains("Add Rule…"))
            #expect(screen.texts.contains("Restore Default Rules…"))
            #expect(screen.shows("Drag a rule to change its place."))
        }

        @Test("Each rule reads back as its sentence, with Edit only where the builder can hold it")
        func rulesReadBack() async throws {
            var invoices = ExampleRules.invoices
            invoices.isEnabled = false
            let rules = [invoices, SmokeSample.unopenable, KindRules.images]
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(rules: rules)), tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows(KindRules.images.name) })

            let screen = stage.read()
            for rule in rules {
                #expect(screen.shows(rule.name))
            }
            #expect(screen.shows(try #require(RuleEditorViewModel.sentence(for: invoices))))
            #expect(screen.shows("Moves the files it matches to Kept"))
            #expect(screen.count(of: "Edit the rule “\(invoices.name)”") == 1)
            // The shipped kind in its fixed form is the app's own, and locked.
            #expect(screen.count(of: "The rule “\(SmokeSample.unopenable.name)” can't be edited here") == 1)
            #expect(screen.count(of: "The rule “\(KindRules.images.name)” can't be edited here") == 1)
            #expect(stage.isPainted)
        }

        @Test("A long list draws without trouble")
        func longList() async {
            let rules = (1 ... 60).map { SmokeSample.ownRule("Rule \($0)") }
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(rules: rules)), tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Rule 1") })

            #expect(stage.shows("Rule 1"))
            #expect(stage.isPainted)
        }

        @Test("A long, accented rule reads back whole, however its name was composed")
        func longAccentedRule() async {
            let name = "Zdjęcia z wakacji — " + String(repeating: "łąka ", count: 30)
            let rule = TidyRule(
                id: RuleID("custom.long"),
                name: name.decomposedStringWithCanonicalMapping,
                destinationSubpath: "Zdjęcia/Łąki",
                condition: .nameContains("łąka")
            )
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(rules: [rule])), tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Zdjęcia z wakacji") })

            let screen = stage.read()
            #expect(screen.shows(name.trimmingCharacters(in: .whitespaces)))
            #expect(screen.shows("Move files whose name contains “łąka” to Zdjęcia/Łąki"))
            #expect(screen.count(of: "Edit the rule “\(rule.name)”") == 1)
        }

        @Test("A rule's checkbox switches it, and Delete removes it")
        func switchAndDelete() async {
            let first = SmokeSample.ownRule("First")
            let second = SmokeSample.ownRule("Second")
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: [first, second]))
            let (stage, viewModel, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Second") })

            #expect(await stage.pressCheckbox(named: "Second"))
            await stage.settle(until: { store.switchedRules[second.id] != nil })
            #expect(store.switchedRules[second.id] == false)

            #expect(await stage.press("Delete the rule “First”"))
            await stage.settle(until: { stage.sheetCount == 1 })
            #expect(store.deletedRules.isEmpty, "nothing is deleted before the answer")
            #expect(stage.shows("It is used by every folder you sort, and goes from all of them."))

            #expect(await stage.press("Delete Rule"))
            await stage.settle(until: { viewModel.snapshot.customRules.count == 1 })
            #expect(store.deletedRules == [first.id])
            #expect(!stage.shows("First"))
        }

        /// VoiceOver reads an icon's title, and a list of rules read "Edit,
        /// Delete, Edit, Delete" with nothing to say which rule each was for.
        @Test("Each rule's Edit and Delete name the rule they act on")
        func rowActionsNameTheirRule() async {
            let rules = [SmokeSample.ownRule("Payslips"), SmokeSample.ownRule("Receipts")]
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(rules: rules)), tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Receipts") })

            let screen = stage.read()
            for name in ["Payslips", "Receipts"] {
                #expect(screen.count(of: "Edit the rule “\(name)”") == 1, "\(name)")
                #expect(screen.count(of: "Delete the rule “\(name)”") == 1, "\(name)")
            }
            #expect(screen.count(of: "Edit") == 0)
            #expect(screen.count(of: "Delete") == 0)
        }

        @Test("Each rule says which folders it applies to")
        func rowsSayTheirFolders() async {
            let rules = [
                SmokeSample.ownRule("Alpha"),
                SmokeSample.ownRule("Beta", scope: .folders([SmokeSample.downloads.id])),
                SmokeSample.ownRule("Gamma", scope: .folders([SmokeSample.downloads.id, SmokeSample.desktop.id])),
                SmokeSample.ownRule("Delta", scope: .folders([]))
            ]
            let store = SmokeSettingsStore(SmokeSample.snapshot(
                rules: rules, folders: [SmokeSample.downloads, SmokeSample.desktop]
            ))
            let (stage, _, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Delta") })

            let screen = stage.read()
            #expect(screen.shows("Every folder"))
            #expect(screen.shows("Downloads and Desktop"))
            #expect(screen.shows("No folder"))
            // Downloads alone, as well as with Desktop.
            #expect(screen.texts.contains { $0.contains("Downloads") && !$0.contains("Desktop") })
        }

        @Test("Deleting a rule given to some folders names them, and Cancel keeps it")
        func deleteNamesTheFoldersAndCanBeCancelled() async {
            let shared = SmokeSample.ownRule(
                "Shared", scope: .folders([SmokeSample.downloads.id, SmokeSample.desktop.id])
            )
            let store = SmokeSettingsStore(SmokeSample.snapshot(
                rules: [shared], folders: [SmokeSample.downloads, SmokeSample.desktop]
            ))
            let (stage, viewModel, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Shared") })

            #expect(await stage.press("Delete the rule “Shared”"))
            await stage.settle(until: { stage.sheetCount == 1 })
            #expect(stage.shows("It goes from Downloads and Desktop."))

            #expect(await stage.press("Cancel"))
            await stage.settle(until: { stage.sheetCount == 0 })
            #expect(store.deletedRules.isEmpty)
            #expect(viewModel.snapshot.customRules.map(\.id) == [shared.id])
        }

        @Test("A rule narrowed in the editor joins the list first, given to the folders ticked")
        func ruleNarrowedInTheEditor() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(
                rules: [SmokeSample.ownRule("Existing")], folders: [SmokeSample.downloads, SmokeSample.desktop]
            ))
            let (stage, viewModel, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }

            #expect(await stage.press("Add Rule…"))
            await stage.settle(until: { stage.sheetCount == 1 })
            await stage.scrollToEnd()
            #expect(await stage.press { ($0.label ?? "").hasSuffix("Only the folders ticked below") })
            await stage.settle(until: { stage.shows("Applies to Downloads and Desktop.") })

            #expect(await stage.pressCheckbox(named: "Desktop"))
            await stage.settle(until: { stage.shows("Applies to Downloads only.") })
            #expect(await stage.type("statement", into: "value", submits: false))
            #expect(await stage.type("Bank", into: "Folder, e.g. Finance/Invoices", submits: false))
            #expect(await stage.press("Add Rule"))
            await stage.settle(until: { stage.sheetCount == 0 && stage.shows("Bank") })

            #expect(viewModel.snapshot.customRules.map(\.name) == ["Bank", "Existing"])
            #expect(viewModel.snapshot.customRules.first?.scope == .folders([SmokeSample.downloads.id]))
        }

        @Test("Add Rule… opens the editor over the list, and Cancel closes it")
        func addRule() async {
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(rules: [])), tab: .rules)
            defer { stage.close() }

            #expect(await stage.press("Add Rule…"))
            await stage.settle(until: { stage.sheetCount == 1 })
            let screen = stage.read()
            #expect(screen.shows("Choose which files to move, and where to"))
            #expect(screen.shows("Applies to every folder you sort."))

            #expect(await stage.press("Cancel"))
            await stage.settle(until: { stage.sheetCount == 0 })
            #expect(stage.sheetCount == 0)
        }

        @Test("A rule written in the editor joins the list as soon as it is added")
        func ruleAdded() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: []))
            let (stage, viewModel, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }

            #expect(await stage.press("Add Rule…"))
            await stage.settle(until: { stage.sheetCount == 1 })
            #expect(await stage.type("statement", into: "value", submits: false))
            #expect(await stage.type("Bank", into: "Folder, e.g. Finance/Invoices", submits: false))
            #expect(await stage.press("Add Rule"))
            await stage.settle(until: { stage.sheetCount == 0 && stage.shows("Bank") })

            #expect(viewModel.snapshot.customRules.map(\.name) == ["Bank"])
            #expect(stage.shows("Move files whose name contains “statement” to Bank"))
        }

        @Test("Edit opens that rule in the editor, and what is saved there shows in the list")
        func editRule() async throws {
            let rule = ExampleRules.receipts
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: [rule]))
            let (stage, _, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }
            await stage.settle(until: { stage.shows(rule.name) })

            #expect(await stage.press("Edit the rule “\(rule.name)”"))
            await stage.settle(until: { stage.sheetCount == 1 })
            let screen = stage.read()
            #expect(screen.shows(try #require(RuleEditorViewModel.sentence(for: rule))))
            #expect(screen.texts.contains("Save Changes"))

            #expect(await stage.type("Finance/Kept", into: "Folder, e.g. Finance/Invoices", submits: false))
            #expect(await stage.press("Save Changes"))
            await stage.settle(until: { stage.sheetCount == 0 && stage.shows("Finance/Kept") })
            #expect(await store.snapshot().customRules.map(\.destinationSubpath) == ["Finance/Kept"])
        }

        @Test("Restore Default Rules asks first, then puts the shipped list back")
        func restoreDefaults() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: [SmokeSample.ownRule("Mine")]))
            let (stage, viewModel, _) = await settingsStage(store, tab: .rules)
            defer { stage.close() }

            #expect(await stage.press("Restore Default Rules…"))
            await stage.settle(until: { stage.sheetCount == 1 })
            #expect(store.resets == 0, "nothing is restored before the answer")

            #expect(await stage.press("Restore Default Rules"))
            await stage.settle(until: { store.resets == 1 && viewModel.snapshot.customRules.count > 1 })
            #expect(store.resets == 1)
            #expect(viewModel.snapshot.customRules.map(\.id) == ShippedRules.all.map(\.id))
        }

        @Test("A rule asked for from a plan opens in the editor")
        func pendingRuleOpens() async {
            let rule = ExampleRules.contracts
            let (stage, _, navigator) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(rules: [rule])), tab: .rules)
            defer { stage.close() }

            navigator.go(to: .rule(rule.id, folder: nil))
            await stage.settle(until: { stage.sheetCount == 1 })

            #expect(stage.read().texts.contains("Save Changes"))
            #expect(navigator.pendingRule == nil)
        }

        @Test(
            "A rule that cannot be opened says why above the list, until dismissed",
            arguments: [
                (RuleID("custom.gone"), "That rule is no longer in the list."),
                (SmokeSample.unopenable.id, "“Not drafts” does more than the sentence builder can show")
            ]
        )
        func unavailableRule(id: RuleID, notice: String) async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: [SmokeSample.unopenable]))
            let (stage, viewModel, navigator) = await settingsStage(store, tab: .rules)
            defer { stage.close() }

            navigator.go(to: .rule(id, folder: nil))
            await stage.settle(until: { stage.shows(notice) })
            #expect(stage.shows(notice))
            #expect(stage.sheetCount == 0)

            #expect(await stage.press("Dismiss"))
            #expect(viewModel.ruleNotice == nil)
            #expect(!stage.shows(notice))
        }
    }

    // MARK: - Folders

    @Suite("Settings, drawn — Folders", .serialized)
    @MainActor
    struct FoldersSettingsRenderTests {
        @Test("With no folders yet, the tab says how they arrive")
        func noFolders() async {
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot(folders: [])), tab: .folders)
            defer { stage.close() }

            #expect(stage.shows("Folders you sort appear here"))
        }

        @Test("Each folder says how many of the rules it uses, or that it is swept")
        func folderScopes() async {
            let desktop = FolderSummary(
                id: FolderID(), displayName: "Desktop", path: "/Users/tester/Desktop", hasLostAccess: false,
                watchPolicy: WatchPolicy(isEnabled: true)
            )
            let inbox = FolderSummary(
                id: FolderID(), displayName: "Inbox", path: "/Users/tester/Inbox", hasLostAccess: false,
                watchPolicy: WatchPolicy(isEnabled: true)
            )
            let swept = FolderSummary(
                id: FolderID(), displayName: "Scratch", path: "/Users/tester/Scratch", hasLostAccess: false,
                archivesInsteadOfSorting: true
            )
            let lost = FolderSummary(id: FolderID(), displayName: "Old Mac", path: "/Volumes/Old Mac", hasLostAccess: true)
            let rules = [SmokeSample.ownRule("Everywhere"), SmokeSample.ownRule("Inbox only", scope: .folders([inbox.id]))]
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: rules, folders: [desktop, inbox, swept, lost]))
            let (stage, _, _) = await settingsStage(store, tab: .folders)
            defer { stage.close() }

            let screen = stage.read()
            #expect(screen.shows("Watched · Rules used: 1 of 2"))
            #expect(screen.shows("Watched · uses every rule"))
            #expect(screen.texts.contains("Swept into dated folders"))
            #expect(screen.texts.contains("Rules used: 1 of 2"))
            #expect(screen.texts.contains("Access lost"))
            // Every row's buttons say whose they are, read out of the list.
            for name in ["Desktop", "Inbox", "Scratch", "Old Mac"] {
                #expect(screen.count(of: "Rules for “\(name)”…") == 1, "\(name)")
                #expect(screen.count(of: "Forget “\(name)”") == 1, "\(name)")
            }
            #expect(screen.count(of: "Rules…") == 0)
            #expect(screen.count(of: "Forget") == 0)
        }

        @Test("Forgetting a folder shows a rule given only to it as on no folder")
        func forgetShowsRulesLeftOnNoFolder() async {
            let only = SmokeSample.ownRule("Only Downloads", scope: .folders([SmokeSample.downloads.id]))
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: [only]))
            let (stage, viewModel, _) = await settingsStage(store, tab: .folders)
            defer { stage.close() }

            #expect(await stage.press("Forget “Downloads”"))
            await stage.settle(until: { stage.sheetCount == 1 })
            #expect(await stage.press("Forget Folder"))
            await stage.settle(until: { viewModel.snapshot.folders.isEmpty })
            await stage.selectTab(at: 1)
            await stage.settle(until: { stage.shows("Only Downloads") })

            #expect(stage.shows("No folder"))
            #expect(store.rule(only.id)?.scope == .folders([]))
        }

        @Test("Forget asks first, then drops the folder from the list and the store")
        func forget() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let (stage, viewModel, _) = await settingsStage(store, tab: .folders)
            defer { stage.close() }

            #expect(await stage.press("Forget “Downloads”"))
            await stage.settle(until: { stage.sheetCount == 1 })
            #expect(store.forgottenFolders.isEmpty, "nothing is forgotten before the answer")

            #expect(await stage.press("Forget Folder"))
            await stage.settle(until: { viewModel.snapshot.folders.isEmpty })

            #expect(store.forgottenFolders == [SmokeSample.downloads.id])
            #expect(stage.shows("Folders you sort appear here"))
        }

        /// One click used to let go of the folder's rules, watch, the files
        /// moved back, its reminder, where it files and its grant, where
        /// deleting a rule, restoring the defaults and clearing History all
        /// ask first.
        @Test("Forget names the folder and what goes with it, and Cancel keeps it all")
        func forgetCanBeCancelled() async {
            let watched = FolderSummary(
                id: SmokeSample.downloads.id,
                displayName: "Downloads",
                path: SmokeSample.downloads.path,
                hasLostAccess: false,
                watchPolicy: WatchPolicy(isEnabled: true, learnedExceptions: ["a.pdf"])
            )
            let store = SmokeSettingsStore(SmokeSample.snapshot(folders: [watched]))
            let (stage, viewModel, _) = await settingsStage(store, tab: .folders)
            defer { stage.close() }

            #expect(await stage.press("Forget “Downloads”"))
            await stage.settle(until: { stage.sheetCount == 1 })

            let dialog = stage.read()
            #expect(dialog.shows("Forget “Downloads”?"))
            #expect(dialog.shows("stops watching it, reminding you about it and filing into it"))
            #expect(dialog.shows("the files you moved back"))
            #expect(dialog.shows("its past sorts can still be undone"))

            #expect(await stage.press("Cancel"))
            await stage.settle(until: { stage.sheetCount == 0 })
            #expect(store.forgottenFolders.isEmpty)
            #expect(viewModel.snapshot.folders.map(\.id) == [watched.id])
            #expect(stage.shows("Downloads"))
        }

        @Test("Rules… opens a folder's own settings, and Done closes them")
        func openAndClose() async {
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot()), tab: .folders)
            defer { stage.close() }

            #expect(await stage.press("Rules for “Downloads”…"))
            await stage.settle(until: { stage.shows("Downloads uses every rule in the list.") })
            #expect(stage.sheetCount == 1)

            #expect(await stage.press("Done"))
            await stage.settle(until: { stage.sheetCount == 0 })
            #expect(stage.sheetCount == 0)
        }
    }

    // MARK: - One folder's settings

    /// A folder's own settings are a sheet, and a sheet takes a good half second
    /// to come up; so each test here opens it once and looks at several things.
    @Suite("Settings, drawn — one folder's own settings", .serialized)
    @MainActor
    struct FolderProfileRenderTests {
        /// Opens a folder's settings the way the main window does.
        private func profile(
            _ store: SmokeSettingsStore,
            folder: FolderSummary = SmokeSample.downloads,
            opening destination: SettingsNavigator.Destination? = nil,
            sheets: Int = 1
        ) async -> (SmokeStage, SettingsNavigator) {
            let (stage, _, navigator) = await settingsStage(store, tab: .general)
            navigator.go(to: destination ?? .folder(folder.id))
            await stage.settle(until: { stage.sheetCount == sheets })
            await stage.settle(until: { stage.isPainted })
            return (stage, navigator)
        }

        private var downloads: FolderID { SmokeSample.downloads.id }

        /// A short main list: each of its rules is a row with a field of its own
        /// in every sheet here, and the shipped twenty-eight make every read slow.
        private static let mainList = [ExampleRules.invoices, KindRules.images, KindRules.pdfs]

        @Test("A folder that follows everything global says so, and its filing choices reach the store")
        func followsGlobal() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: Self.mainList))
            let (stage, _) = await profile(store)
            defer { stage.close() }

            let screen = stage.read()
            #expect(screen.shows("Downloads uses every rule in the list."))
            #expect(screen.shows("Changing it in Settings › General changes it here too."))
            #expect(screen.shows("No reminder set"))
            #expect(screen.shows("A reminder only offers"))
            #expect(screen.shows(FolderProfileViewModel.archiveSweepDescription()))
            #expect(!screen.shows("Leave new files alone for"))
            #expect(!screen.shows("How often"))

            #expect(await stage.press("In this folder"))
            await stage.settle(until: { !stage.shows("Changing it in Settings › General") })
            #expect(await store.folderDestination(for: downloads).setting == .inPlace)

            #expect(await stage.press("The same as every other folder"))
            await stage.settle(until: { stage.shows("Changing it in Settings › General") })
            #expect(await store.folderDestination(for: downloads).followsGlobal)

            #expect(await stage.pressCheckbox(after: "Sweep everything into dated folders"))
            await stage.settle(until: { stage.shows("Downloads is swept into dated folders") })
            #expect(store.sweeps(downloads))
            #expect(stage.shows("While the sweep is on, it takes every file before any of these rules."))
            // A switch on the folder, not a rule in the list.
            #expect(await store.snapshot().customRules.map(\.id) == Self.mainList.map(\.id))
        }

        @Test("A watched folder with a reminder and a folder of its own to file into shows all three")
        func watchedScheduledAndFiled() async {
            let folder = FolderSummary(
                id: SmokeSample.downloads.id,
                displayName: "Downloads",
                path: SmokeSample.downloads.path,
                hasLostAccess: false,
                watchPolicy: WatchPolicy(
                    isEnabled: true,
                    gracePeriodSeconds: 6 * 3_600,
                    learnedExceptions: ["b.pdf", "a.pdf"]
                ),
                schedule: TidySchedule(isEnabled: true, cadence: .weekly(weekday: 2), hour: 9)
            )
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: Self.mainList, folders: [folder]))
            store.setHint("Notifications are switched off for Sortbot.")
            store.setDestination(
                FolderDestination(setting: .folder(id: FolderID(), isDated: true), folderPath: "/Volumes/Archive/Downloads"),
                for: downloads
            )
            let (stage, _) = await profile(store, folder: folder)
            defer { stage.close() }

            let screen = stage.read()
            #expect(screen.shows("/Volumes/Archive/Downloads"))
            #expect(screen.shows("Give each sort its own dated folder"))
            #expect(screen.texts.contains("Choose…"))
            #expect(!screen.shows("Changing it in Settings › General changes it here too."))
            #expect(screen.shows("Leave new files alone for"))
            // Named as the "moved back" hint names it, with the count beside it.
            #expect(screen.texts.contains { $0.hasPrefix("Files you moved back") && $0.contains("2") })
            #expect(!screen.shows("Files you moved back ("))
            #expect(screen.shows("How often"))
            #expect(screen.shows(FolderProfileViewModel.describe(folder.schedule)))
            #expect(screen.shows("Notifications are switched off for Sortbot."))
            #expect(!screen.shows("A reminder only offers"))

            #expect(await stage.pressCheckbox(after: "Give each sort its own dated folder"))
            await stage.settle(until: { store.folderDestinationIsDated(downloads) == false })
            #expect(store.folderDestinationIsDated(downloads) == false)
        }

        @Test("Watching switched on offers to open at login, Not Now takes no, and a refused switch is said")
        func launchAtLoginDeclined() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: Self.mainList))
            let (stage, _) = await profile(store)
            defer { stage.close() }

            #expect(await stage.pressCheckbox(after: "Keep an eye on this folder"))
            await stage.settle(until: { stage.shows("Open it at login?") })
            #expect(store.watchPolicies[downloads]?.isEnabled == true)
            #expect(stage.read().texts.contains("Open at Login"))

            #expect(await stage.press("Not Now"))
            await stage.settle(until: { !stage.shows("Open it at login?") })
            #expect(store.launchAtLoginWrites.isEmpty)

            store.setRefusesWrites(true)
            #expect(await stage.pressCheckbox(after: "Keep an eye on this folder"))
            await stage.settle(until: { stage.shows("Watching could not be changed") })
            #expect(stage.shows("Watching could not be changed"))
        }

        @Test("Open at Login asks the system, and says when macOS wants approval first")
        func launchAtLoginAccepted() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: Self.mainList))
            store.setLoginResult(LoginItemState(isOn: false, remediation: "Approve it in System Settings."))
            let (stage, _) = await profile(store)
            defer { stage.close() }

            #expect(await stage.pressCheckbox(after: "Remind me to sort this folder"))
            await stage.settle(until: { stage.read().texts.contains("Open at Login") })
            #expect(await stage.press("Open at Login"))
            await stage.settle(until: { stage.shows("Approve it in System Settings.") })

            #expect(store.launchAtLoginWrites == [true])
            #expect(stage.shows("Approve it in System Settings."))
        }

        @Test("Every rule is listed, ticked where this folder uses it, and a tick gives it to the folder")
        func tickingGivesRulesToTheFolder() async {
            let statements = SmokeSample.ownRule("Statements", scope: .folders([SmokeSample.desktop.id]))
            let store = SmokeSettingsStore(SmokeSample.snapshot(
                rules: [statements, KindRules.images], folders: [SmokeSample.downloads, SmokeSample.desktop]
            ))
            let (stage, _) = await profile(store)
            defer { stage.close() }
            await stage.scrollToEnd()
            await stage.settle(until: { stage.shows("Statements") })

            let screen = stage.read()
            #expect(screen.shows("Rules Downloads uses: 1 of 2."))
            #expect(screen.shows("Tick the rules this folder uses."))
            #expect(screen.shows("Move files with extension pdf to Statements"))

            #expect(await stage.pressCheckbox(named: "Statements"))
            await stage.settle(until: { stage.shows("Downloads uses every rule in the list.") })
            #expect(store.rule(statements.id)?.scope == .folders([SmokeSample.desktop.id, downloads]))

            #expect(await stage.pressCheckbox(named: KindRules.images.name))
            await stage.settle(until: { stage.shows("Rules Downloads uses: 1 of 2.") })
            // Images was for every folder; it still is for every other one.
            #expect(store.rule(KindRules.images.id)?.scope == .folders([SmokeSample.desktop.id]))
        }

        @Test("A watched folder on a network drive says changes may be noticed late")
        func networkDriveNote() async {
            let note = "Changes on a network drive may not be noticed until Sortbot next checks."
            for (isNetwork, expected) in [(true, true), (false, false)] {
                let folder = FolderSummary(
                    id: FolderID(),
                    displayName: "Scans",
                    path: "/Volumes/NAS/Scans",
                    hasLostAccess: false,
                    watchPolicy: WatchPolicy(isEnabled: true),
                    isOnNetworkDrive: isNetwork
                )
                var snapshot = SmokeSample.snapshot()
                snapshot.folders = [folder]
                let (stage, _) = await profile(SmokeSettingsStore(snapshot), folder: folder)
                defer { stage.close() }
                await stage.settle(until: { stage.shows("Leave new files alone for") })
                #expect(stage.shows(note) == expected)
            }
        }

        @Test("A rule switched off in the list says it does nothing, wherever it is ticked")
        func switchedOffRuleSaysSo() async {
            var paused = SmokeSample.ownRule("Paused")
            paused.isEnabled = false
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: [paused]))
            let (stage, _) = await profile(store)
            defer { stage.close() }
            await stage.scrollToEnd()
            await stage.settle(until: { stage.shows("Paused") })

            #expect(stage.shows("Switched off in Rules settings, so it doesn't apply here"))
        }

        @Test("A rule added here is given to this folder, first in the list, and shows ticked")
        func ruleAddedHere() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(
                rules: Self.mainList, folders: [SmokeSample.downloads, SmokeSample.desktop]
            ))
            let (stage, _) = await profile(store)
            defer { stage.close() }
            await stage.scrollToEnd()

            #expect(await stage.press("Add Rule…"))
            await stage.settle(until: { stage.sheetCount == 2 })
            #expect(stage.shows("Applies to Downloads only."))
            await stage.scrollToEnd()
            #expect(stage.shows("Only the folders ticked below"))

            #expect(await stage.type("payslip", into: "value", submits: false))
            #expect(await stage.type("Payslips", into: "Folder, e.g. Finance/Invoices", submits: false))
            #expect(await stage.press("Add Rule"))
            await stage.settle(until: { stage.sheetCount == 1 && stage.shows("Payslips") })

            let rules = await store.snapshot().customRules
            #expect(rules.map(\.name) == ["Payslips"] + Self.mainList.map(\.name))
            #expect(rules.first?.scope == .folders([downloads]))
        }

        @Test("Edit on a shared rule changes the one rule, and says so before saving")
        func editingASharedRuleHere() async {
            let shared = SmokeSample.ownRule("Shared")
            let store = SmokeSettingsStore(SmokeSample.snapshot(
                rules: [shared], folders: [SmokeSample.downloads, SmokeSample.desktop]
            ))
            let (stage, _) = await profile(store)
            defer { stage.close() }
            await stage.scrollToEnd()
            await stage.settle(until: { stage.shows("Shared") })

            #expect(await stage.press("Edit the rule “Shared”"))
            await stage.settle(until: { stage.sheetCount == 2 })
            await stage.scrollToEnd()
            #expect(stage.shows("Changes reach every folder this rule applies to."))
            #expect(stage.shows("Applies to every folder you sort."))

            #expect(await stage.type("Shared/Moved", into: "Folder, e.g. Finance/Invoices", submits: false))
            #expect(await stage.press("Save Changes"))
            await stage.settle(until: { stage.sheetCount == 1 })

            let rules = await store.snapshot().customRules
            #expect(rules.count == 1)
            #expect(rules.first?.destinationSubpath == "Shared/Moved")
            #expect(rules.first?.scope == .allFolders)
        }

        @Test("The archive sweep asked for from the plan opens this folder's settings, not an editor")
        func sweepFromPlan() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: Self.mainList))
            let (stage, navigator) = await profile(
                store, opening: .rule(KindRules.desktopArchive().id, folder: downloads)
            )
            defer { stage.close() }

            #expect(stage.sheetCount == 1)
            #expect(navigator.tab == .folders)
            #expect(stage.shows("Sweep everything into dated folders"))
            #expect(!stage.read().texts.contains("Save Changes"))
        }

        @Test("A rule asked for from a folder's plan opens in the one editor, as the rule it is everywhere")
        func sharedRuleFromPlan() async {
            let rule = SmokeSample.ownRule("Statements")
            let store = SmokeSettingsStore(SmokeSample.snapshot(rules: [rule]))
            let (stage, navigator) = await profile(store, opening: .rule(rule.id, folder: downloads))
            defer { stage.close() }

            #expect(stage.sheetCount == 1)
            #expect(navigator.tab == .rules)
            await stage.scrollToEnd()
            let screen = stage.read()
            #expect(screen.texts.contains("Save Changes"))
            #expect(screen.shows("Changes reach every folder this rule applies to."))
        }
    }

    // MARK: - Exclusions

    @Suite("Settings, drawn — Exclusions", .serialized)
    @MainActor
    struct ExclusionsSettingsRenderTests {
        @Test("Empty lists say how things get on them")
        func emptyLists() async {
            let (stage, _, _) = await settingsStage(SmokeSettingsStore(SmokeSample.snapshot()), tab: .exclusions)
            defer { stage.close() }

            #expect(stage.shows("Nothing yet. Right-click a file in the preview"))
            #expect(stage.read().texts.contains("Pattern, e.g. *.tmp"))
            #expect(stage.read().texts.contains("Finder tag, e.g. Pinned"))
        }

        @Test("Ignored files are listed in Finder order, with patterns and the tag, each with a way off")
        func listsAndRemoval() async throws {
            var exclusions = ExclusionPolicy.standard
            exclusions.ignoredRelativePaths = ["Item 10.txt", "Item 2.txt", "Zebra.txt"]
            exclusions.ignoredNameGlobs = ["*.tmp", "~$*"]
            exclusions.pinnedTag = "Keep"
            let store = SmokeSettingsStore(SmokeSample.snapshot(exclusions: exclusions))
            let (stage, viewModel, _) = await settingsStage(store, tab: .exclusions)
            defer { stage.close() }
            await stage.settle(until: { stage.read().texts.contains("Keep") })

            let texts = stage.read().texts
            let two = try #require(texts.firstIndex(of: "Item 2.txt"))
            let ten = try #require(texts.firstIndex(of: "Item 10.txt"))
            #expect(two < ten)
            #expect(texts.contains("*.tmp"))
            #expect(texts.contains("~$*"))
            #expect(texts.contains("Keep"))
            #expect(!stage.shows("Nothing yet."))

            #expect(await stage.press("Remove “Item 2.txt” from this list"))
            await stage.settle(until: { viewModel.snapshot.exclusions.ignoredRelativePaths.count == 2 })
            #expect(await store.snapshot().exclusions.ignoredRelativePaths == ["Item 10.txt", "Zebra.txt"])

            // Each Remove names what it takes off, files and patterns alike.
            #expect(await stage.press("Remove “*.tmp” from this list"))
            await stage.settle(until: { viewModel.snapshot.exclusions.ignoredNameGlobs.count == 1 })
            #expect(await store.snapshot().exclusions.ignoredNameGlobs == ["~$*"])
        }

        @Test("A tag and a pattern typed in are kept, trimmed")
        func typedIn() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let (stage, viewModel, _) = await settingsStage(store, tab: .exclusions)
            defer { stage.close() }

            #expect(await stage.type("  Keep  ", into: "Finder tag, e.g. Pinned"))
            #expect(await stage.type("*.log", into: "Pattern, e.g. *.tmp"))
            await stage.settle(until: { viewModel.snapshot.exclusions.ignoredNameGlobs == ["*.log"] })

            let stored = await store.snapshot().exclusions
            #expect(stored.pinnedTag == "Keep")
            #expect(stored.ignoredNameGlobs == ["*.log"])
            #expect(stage.read().texts.contains("*.log"))

            // The tag field is no longer being typed in, so it follows the store.
            await viewModel.setPinnedTag("Archive")
            await stage.settle(until: { stage.read().texts.contains("Archive") })
            #expect(stage.read().texts.contains("Archive"))
        }

        @Test("The hidden-file and alias switches reach the store")
        func switches() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let (stage, viewModel, _) = await settingsStage(store, tab: .exclusions)
            defer { stage.close() }

            #expect(await stage.pressCheckbox(after: "Hidden files"))
            #expect(await stage.pressCheckbox(after: "Aliases and symbolic links"))
            await stage.settle(until: { !viewModel.snapshot.exclusions.skipsSymbolicLinks })

            let stored = await store.snapshot().exclusions
            #expect(stored.skipsHiddenFiles != ExclusionPolicy.standard.skipsHiddenFiles)
            #expect(stored.skipsSymbolicLinks != ExclusionPolicy.standard.skipsSymbolicLinks)
        }

        /// The list's rows take drops through AppKit, laid over them, so a
        /// drag is answered with an operation it allows; one let go there
        /// reaches the list, measured against the folder it is in.
        @Test("A file dropped on the list joins it, as a path inside the folder it is in")
        func dropJoinsTheList() async throws {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            let (stage, viewModel, _) = await settingsStage(store, tab: .exclusions)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Nothing yet.") })

            let target = try #require(stage.views(of: IgnoreListDropView.self).first)
            let drag = StagedDrag(
                [URL(filePath: "/Users/tester/Downloads/Invoices/march.pdf")],
                allowing: [.link, .delete]
            )
            #expect(target.draggingEntered(drag) == .link)
            #expect(target.performDragOperation(drag))
            await stage.settle(until: { !viewModel.ignoredPaths.isEmpty })

            #expect(viewModel.ignoredPaths == ["Invoices/march.pdf"])
            #expect(await store.snapshot().exclusions.ignoredRelativePaths == ["Invoices/march.pdf"])
        }

        @Test("The drop target over the rows lets a click through to the row beneath")
        func clicksReachTheRows() async throws {
            var exclusions = ExclusionPolicy.standard
            exclusions.ignoredRelativePaths = ["Zebra.txt"]
            let store = SmokeSettingsStore(SmokeSample.snapshot(exclusions: exclusions))
            let (stage, _, _) = await settingsStage(store, tab: .exclusions)
            defer { stage.close() }
            await stage.settle(until: { stage.read().texts.contains("Zebra.txt") })

            // Laid over the Remove button…
            let point = try #require(stage.centre(of: "Remove “Zebra.txt” from this list"))
            let targets = stage.views(of: IgnoreListDropView.self)
            #expect(targets.contains { $0.convert($0.bounds, to: nil).contains(point) })

            // …and a click there still reaches the row, which is the one way
            // the list's rows are found by the mouse: AppKit's hit-testing.
            let content = try #require(stage.window.contentView)
            let reached = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
            #expect(reached != nil)
            #expect(!(reached is IgnoreListDropView))
        }
    }

    // MARK: - Pro

    @Suite("Settings, drawn — Pro", .serialized)
    @MainActor
    struct UnlockSettingsRenderTests {
        @Test("Before the store answers, Pro says neither unlocked nor free")
        func waitingForTheStore() async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            store.holdAccess()
            let (stage, viewModel, _) = await settingsStage(store, tab: .pro)
            defer { stage.close() }

            #expect(viewModel.tidyAccess == nil)
            #expect(!stage.shows("Unlocked"))
            #expect(!stage.shows("free sorts"))
            #expect(stage.shows("Sortbot"))

            store.releaseAccess()
            await stage.settle(until: { stage.shows("Unlocked") })
            #expect(viewModel.tidyAccess == .unlocked)
        }

        @Test(
            "Each standing says where the unlock is, and offers it until it is bought",
            arguments: [
                (TidyAccess.free(remaining: 3), "3 free sorts left"),
                (.exhausted, "You’ve used your free sorts."),
                (.unlocked, "Unlocked. Thank you for buying Sortbot.")
            ]
        )
        func standings(access: TidyAccess, sentence: String) async {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            store.setAccess(access)
            let (stage, _, _) = await settingsStage(store, tab: .pro)
            defer { stage.close() }
            await stage.settle(until: { stage.shows(sentence) })

            #expect(stage.shows(sentence))
            #expect(stage.read().texts.contains("Restore Purchases") == (access != .unlocked))
            #expect(stage.isPainted)
        }

        /// The simulated store, holding the StoreKit file's products, prices
        /// loaded, and scripted to answer purchases as `behaviour` says.
        private func purchases(_ behaviour: SimulatedStoreFront.Behaviour) async -> PurchaseStore {
            let front = SimulatedStoreFront(catalogue: TidyProducts.catalogue, behaviour: behaviour)
            let store = PurchaseStore(catalogue: TidyProducts.catalogue, front: front)
            await store.loadProducts()
            return store
        }

        private func proStage(
            _ purchases: PurchaseStore,
            access: TidyAccess = .exhausted
        ) async -> (SmokeStage, SmokeSettingsStore) {
            let store = SmokeSettingsStore(SmokeSample.snapshot())
            store.setAccess(access)
            let navigator = SettingsNavigator()
            navigator.tab = .pro
            let viewModel = SettingsViewModel(store: store, snapshot: await store.snapshot())
            let stage = SmokeStage(
                SettingsView(viewModel: viewModel)
                    .environment(navigator)
                    .environment(\.purchaseState, purchases)
                    .environment(\.purchaseCommands, purchases),
                size: CGSize(width: 640, height: 540)
            )
            await stage.settle(until: { stage.read().texts.contains("Restore Purchases") })
            return (stage, store)
        }

        @Test("With the store's prices in, the buy button names the price")
        func buyButtonPrice() async throws {
            let purchases = await purchases(.init())
            let price = try #require(purchases.products.first { $0.id == TidyProducts.unlock }?.displayPrice)
            let (stage, _) = await proStage(purchases)
            defer { stage.close() }

            #expect(stage.shows(UnlockView.buyTitle(price: price)))
        }

        /// How the simulated store answers a press, and what the section then says.
        enum Outcome: CaseIterable, CustomTestStringConvertible {
            case purchaseAwaitsApproval, purchaseCannotReachTheStore, restoreNotAllowed

            var behaviour: SimulatedStoreFront.Behaviour {
                switch self {
                case .purchaseAwaitsApproval: .init(purchase: .pending)
                case .purchaseCannotReachTheStore: .init(purchase: .fails(.network))
                case .restoreNotAllowed: .init(restore: .fails(.purchaseNotAllowed))
                }
            }

            var notice: String {
                switch self {
                case .purchaseAwaitsApproval: "Waiting for approval."
                case .purchaseCannotReachTheStore: "The App Store couldn’t be reached."
                case .restoreNotAllowed: "Purchases are switched off on this Mac."
                }
            }

            var testDescription: String { "\(self)" }
        }

        @Test("What a purchase or a restore comes to is said under the buttons", arguments: Outcome.allCases)
        func outcomes(_ outcome: Outcome) async throws {
            let purchases = await purchases(outcome.behaviour)
            let (stage, _) = await proStage(purchases)
            defer { stage.close() }

            let pressed = outcome == .restoreNotAllowed
                ? await stage.press("Restore Purchases")
                : await stage.press { ($0.label ?? "").hasPrefix("Unlock") && $0.role == NSAccessibility.Role.button.rawValue }
            #expect(pressed)
            await stage.settle(until: { stage.shows(outcome.notice) })

            #expect(stage.shows(outcome.notice))
            #expect(stage.read().texts.count(where: { $0.contains(outcome.notice) }) == 1, "said once")
        }

        /// The sheet said "Waiting for approval." from the store and again
        /// from the purchase's answer, one under the other.
        @Test("The unlock sheet says a purchase is waiting for approval once")
        func sheetSaysWaitingOnce() async throws {
            let purchases = await purchases(.init(purchase: .pending))
            let viewModel = MainViewModel(workflow: PreviewWorkflow(access: .exhausted))
            let stage = SmokeStage(
                UnlockView(viewModel: viewModel)
                    .environment(\.purchaseState, purchases)
                    .environment(\.purchaseCommands, purchases),
                size: CGSize(width: 460, height: 420)
            )
            defer { stage.close() }
            await stage.settle(until: { stage.read().texts.contains("Restore Purchases") })

            #expect(!stage.shows("Waiting for approval."))
            #expect(await stage.press { ($0.label ?? "").hasPrefix("Unlock for") && $0.role == NSAccessibility.Role.button.rawValue })
            await stage.settle(until: { stage.shows("Waiting for approval.") })

            #expect(purchases.pendingApprovals.contains(TidyProducts.unlock))
            #expect(stage.read().count(of: "Waiting for approval.") == 1)
        }

        @Test("A restore that finds the unlock reads the standing again")
        func restoreCompletes() async {
            let purchases = await purchases(.init())
            let (stage, store) = await proStage(purchases)
            defer { stage.close() }
            store.setAccess(.unlocked)

            #expect(await stage.press("Restore Purchases"))
            await stage.settle(until: { stage.shows("Unlocked.") })

            #expect(stage.shows("Unlocked. Thank you for buying Sortbot."))
        }
    }
}

