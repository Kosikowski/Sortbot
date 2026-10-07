import AppKit
import SwiftUI
import Testing
import TidyApplication
@testable import TidyDomain
@testable import TidyUI

// MARK: - The store and the model behind the editor

/// Keeps what the editor saves, with a switch to refuse it.
private final class EditorSmokeStore: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case refused }

    private let lock = NSLock()
    private var rules: [TidyRule]
    private var refusesWrites = false
    private var addedRules: [TidyRule] = []
    private var updatedRules: [TidyRule] = []

    /// Read under the lock: a test reads these while a save may still be
    /// landing.
    var added: [TidyRule] { lock.withLock { addedRules } }
    var updated: [TidyRule] { lock.withLock { updatedRules } }

    init(rules: [TidyRule] = []) {
        self.rules = rules
    }

    func setRefusesWrites(_ value: Bool) { lock.withLock { refusesWrites = value } }

    private func write(_ change: () -> Void) throws {
        try lock.withLock {
            if refusesWrites { throw Failure.refused }
            change()
        }
    }

    func snapshot() async -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: lock.withLock { rules },
            folders: [],
            loginItem: .off
        )
    }

    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        try write {
            addedRules.append(rule)
            rules.append(rule)
        }
    }

    func updateCustomRule(_ rule: TidyRule) async throws {
        try write {
            updatedRules.append(rule)
            if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule }
        }
    }

    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {}
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {}
    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {}
    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {}
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}
    func deleteCustomRule(id: RuleID) async throws {}
    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}
    func resetRulesToShipped() async throws {}
    func setDestinationInPlace() async throws {}
    func setDestinationFolder(at url: URL) async throws {}
    func setDestinationIsDated(_ isDated: Bool) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {}
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {}
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
    func reminderHint() async -> String? { nil }
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { LoginItemState(isOn: isEnabled) }
    func tidyAccess() async -> TidyAccess { .unlocked }
}

/// The on-device model, answering as told — and, when told to, not until
/// it is let go, or its task is cancelled.
private final class EditorSmokeSuggester: RuleSuggesting, @unchecked Sendable {
    let availability: IntelligenceAvailability
    private let answer: Result<RuleSuggestion, RuleSuggestionError>
    private let lock = NSLock()
    private var holds: Bool
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var cancelled = false

    /// Whether the task asking was cancelled while it waited.
    var wasCancelled: Bool { lock.withLock { cancelled } }

    init(
        availability: IntelligenceAvailability = .available,
        answer: Result<RuleSuggestion, RuleSuggestionError> = .success(RuleSuggestion()),
        holds: Bool = false
    ) {
        self.availability = availability
        self.answer = answer
        self.holds = holds
    }

    func release() {
        let released = lock.withLock {
            holds = false
            defer { waiting = [] }
            return waiting
        }
        for continuation in released { continuation.resume() }
    }

    func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let waits = lock.withLock {
                    if holds { waiting.append(continuation) }
                    return holds
                }
                if !waits { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { cancelled = true }
            release()
        }
        try Task.checkCancellation()
        return try answer.get()
    }
}

// MARK: - A window to draw in

/// One view in a borderless window far off screen, read back and pressed
/// through the accessibility tree — the editor's own, trimmed, copy of the
/// stage the Settings tests use.
@MainActor
private final class EditorStage {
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
        window.orderFrontRegardless()
    }

    func settle(turns: Int = 2) async {
        for _ in 0 ..< turns { await turn() }
    }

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
        for _ in 0 ..< 4 { await Task.yield() }
    }

    private func pump() {
        for window in windows { window.contentView?.layoutSubtreeIfNeeded() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
    }

    var windows: [NSWindow] {
        var all = [window]
        while let sheet = all.last?.attachedSheet { all.append(sheet) }
        return all
    }

    var sheetCount: Int { windows.count - 1 }

    /// Every label and value in the frontmost window, read once.
    func read() -> [String] {
        nodes.flatMap { [$0.label, $0.value].compactMap(\.self) }
    }

    func shows(_ text: String) -> Bool {
        read().contains { $0.contains(text) }
    }

    func count(where matches: (Node) -> Bool) -> Int {
        nodes.count(where: matches)
    }

    @discardableResult
    func press(_ label: String) async -> Bool {
        await press { $0.label == label }
    }

    @discardableResult
    func press(where matches: (Node) -> Bool) async -> Bool {
        guard let node = nodes.first(where: matches) else { return false }
        let pressed: Bool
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
    func type(_ text: String, into label: String, submits: Bool = false) async -> Bool {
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

    /// Everything the frontmost window says, a screenful at a time: a
    /// grouped form draws lazily, and leaves out what is below the fold.
    func readThrough() async -> [String] {
        var texts = read()
        for scrollView in Self.scrollViews(in: windows.last?.contentView) {
            guard let document = scrollView.documentView else { continue }
            let page = max(1, scrollView.contentView.bounds.height * 0.8)
            var offset: CGFloat = 0
            while offset < document.bounds.height {
                offset += page
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? offset : document.bounds.height - offset))
                await settle()
                texts += read()
            }
        }
        return texts
    }

    private static func scrollViews(in view: NSView?) -> [NSScrollView] {
        guard let view else { return [] }
        return (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
    }

    /// Scrolls the form to its end, where the lazily drawn sections below the
    /// fold are.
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

    /// Orders the window out, sheets and all, without ending each sheet —
    /// which animates, at a quarter of a second a sheet.
    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }

    struct Node {
        let element: Any
        let role: String?
        let label: String?
        let value: String?
        let isSelected: Bool

        /// A button, or a link — which is a button styled as one.
        var isPressable: Bool {
            [NSAccessibility.Role.button.rawValue, NSAccessibility.Role.link.rawValue].contains(role)
        }
    }

    private var nodes: [Node] {
        var found: [Node] = []
        collect(windows.last?.contentView as Any, into: &found)
        return found
    }

    private func collect(_ element: Any, depth: Int = 0, into found: inout [Node]) {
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
                value: value,
                isSelected: node.isAccessibilitySelected?() ?? false
            )
        )
        for child in (node.accessibilityChildren?() ?? nil) ?? [] {
            collect(child, depth: depth + 1, into: &found)
        }
    }
}

private enum EditorSample {
    static let pdfs = TidyRule(
        id: RuleID("custom.editor.pdfs"),
        name: "Papers",
        destinationSubpath: "PDFs",
        condition: .pathExtensionIn(["pdf"])
    )

    static let invoices = TidyRule(
        id: RuleID("custom.editor.invoices"),
        name: "Invoices",
        destinationSubpath: "PDFs",
        condition: .nameContains("invoice")
    )
}

/// The editor as a sheet shows it, and a flag for whether it asked to go.
@MainActor
private final class EditorSheet {
    let viewModel: RuleEditorViewModel
    let stage: EditorStage
    private(set) var dismissed = false

    init(_ viewModel: RuleEditorViewModel, scheme: ColorScheme = .light) async {
        self.viewModel = viewModel
        var dismiss: () -> Void = {}
        stage = EditorStage(
            RuleEditorView(viewModel: viewModel) { dismiss() },
            size: CGSize(width: 540, height: 460),
            scheme: scheme
        )
        dismiss = { [weak self] in self?.dismissed = true }
        await stage.settle()
    }
}

// MARK: - The editor

extension DrawnWindows {
    @Suite("The rule editor, drawn", .serialized)
    @MainActor
    struct RuleEditorRenderSmokeTests {
        @Test(
            "A new rule starts blank: the heading says what is missing, and there is nothing to save",
            arguments: [ColorScheme.light, .dark]
        )
        func newRule(scheme: ColorScheme) async {
            let store = EditorSmokeStore()
            let sheet = await EditorSheet(RuleEditorViewModel(store: store), scheme: scheme)
            let stage = sheet.stage
            defer { stage.close() }

            let screen = stage.read()
            #expect(screen.contains("Choose which files to move, and where to"))
            #expect(screen.contains("Applies to every folder you sort."))
            #expect(screen.contains("Add Rule"))
            #expect(!screen.contains("Describe it"))
            #expect(!screen.contains("A file must fit"))
            #expect(stage.isPainted)

            await stage.press("Add Rule")
            #expect(store.added.isEmpty)
            #expect(!sheet.dismissed)
            let whole = await stage.readThrough()
            #expect(whole.contains("Rename them"))
            #expect(!whole.contains("Applies to"), "a rule written from the main list has no folder to narrow to")
        }

        @Test(
            "Every example rule opens and reads back as its own sentence",
            arguments: ExampleRules.all.map(\.id)
        )
        func exampleRule(id: RuleID) async throws {
            let rule = try #require(ExampleRules.all.first { $0.id == id })
            let viewModel = try #require(RuleEditorViewModel(editing: rule, store: EditorSmokeStore()))
            let sheet = await EditorSheet(viewModel)
            defer { sheet.stage.close() }

            let screen = sheet.stage.read()
            #expect(screen.contains(try #require(RuleEditorViewModel.sentence(for: rule))))
            #expect(screen.contains("Save Changes"))
            #expect(screen.contains(rule.destinationSubpath))
        }

        @Test("Each kind of clause draws the controls it needs", arguments: RuleConditionDraft.Kind.allCases)
        func clause(kind: RuleConditionDraft.Kind) async {
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore())
            viewModel.update(
                RuleConditionDraft(
                    id: viewModel.conditions[0].id,
                    kind: kind,
                    text: kind == .fileExtension ? "pdf, docx" : "report",
                    number: 12,
                    fileKind: .pdf,
                    dateField: .added
                )
            )
            viewModel.destination = "Reports"
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }

            #expect(stage.count { $0.label == "What to match" && $0.value == kind.label } == 1)
            #expect(stage.count { $0.label == "Kind of file" } == (kind.usesFileKind ? 1 : 0))
            let textFields = stage.count {
                $0.role == NSAccessibility.Role.textField.rawValue && $0.label == kind.textPlaceholder
            }
            #expect(textFields == (kind.usesText ? 1 : 0))
            #expect(stage.count { $0.label == "Amount" } == (kind.usesNumber ? 1 : 0))
            #expect(stage.count { $0.label == "Which date" } == (kind.usesDateField ? 1 : 0))
            let screen = stage.read()
            if let unit = kind.unitLabel {
                #expect(screen.contains(unit))
            }
            #expect(screen.contains(viewModel.sentence))
            #expect(!screen.contains("A file must fit"), "one clause leaves nothing to choose")
        }

        @Test("Several clauses can be fitted all together or any one of them", arguments: [false, true])
        func severalClauses(matchesAny: Bool) async {
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore())
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[0].id, kind: .fileKind, fileKind: .image))
            viewModel.addCondition()
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[1].id, kind: .largerThan, number: 5))
            viewModel.matchesAny = matchesAny
            viewModel.destination = "Big"
            let sheet = await EditorSheet(viewModel)
            defer { sheet.stage.close() }

            let screen = sheet.stage.read()
            #expect(screen.contains("A file must fit"))
            #expect(screen.contains(matchesAny ? "Any of these" : "All of these"))
            let sentence = matchesAny
                ? "Move files that are images or larger than 5 MB to Big"
                : "Move images larger than 5 MB to Big"
            #expect(screen.contains(sentence))
            #expect(sheet.stage.count { $0.label == "Remove" } == 2)
        }

        @Test(
            "Each way of filing under the folder, and each renaming, reads back in the sentence",
            arguments: [
                (DestinationStyle.fixed, RenameStyle.keepOriginal),
                (.dated(field: .created, granularity: .day), .datePrefix(field: .created)),
                (.dated(field: .modified, granularity: .month), .sortableDate(field: .created)),
                (.dated(field: .added, granularity: .year), .keepOriginal)
            ]
        )
        func filingAndRenaming(style: DestinationStyle, renaming: RenameStyle) async {
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore())
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[0].id, kind: .fileKind, fileKind: .image))
            viewModel.destination = "Pictures"
            viewModel.destinationStyle = style
            viewModel.renameStyle = renaming
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }

            let screen = await stage.readThrough()
            #expect(screen.contains(viewModel.sentence))
            #expect(screen.contains(RuleEditorViewModel.describe(renaming)))
            if case let .dated(field, granularity) = style {
                #expect(screen.contains(RuleEditorView.label(for: granularity)))
                #expect(screen.contains(RuleEditorViewModel.describeAsDate(field)))
            } else {
                #expect(screen.contains("Straight into that folder"))
            }
        }

        @Test(
            "A rule that cannot be saved says why at the foot of the sheet",
            arguments: [
                ("", "report", false, "Choose a folder to move matching files into."),
                ("Reports", "", false, "Add at least one condition, so the rule cannot match everything."),
                ("../Elsewhere", "report", false, "A folder name can't step outside the folder being sorted."),
                ("Reports", "report", true, "The rule could not be saved")
            ]
        )
        func validation(destination: String, text: String, refused: Bool, message: String) async {
            let store = EditorSmokeStore()
            store.setRefusesWrites(refused)
            let viewModel = RuleEditorViewModel(store: store)
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[0].id, kind: .nameContains, text: text))
            viewModel.destination = destination
            let sheet = await EditorSheet(viewModel)
            defer { sheet.stage.close() }

            #expect(await viewModel.save() == false)
            await sheet.stage.settle(until: { sheet.stage.shows(message) })

            #expect(sheet.stage.shows(message))
            #expect(!sheet.dismissed)
        }

        @Test("Filled in by hand, the rule is added and the sheet asks to close")
        func typedAndAdded() async throws {
            let store = EditorSmokeStore()
            let sheet = await EditorSheet(RuleEditorViewModel(store: store))
            let stage = sheet.stage
            defer { stage.close() }

            #expect(await stage.type("receipt", into: "value"))
            #expect(await stage.type("Finance/Receipts", into: "Folder, e.g. Finance/Invoices"))
            await stage.settle(until: { stage.shows("Move files whose name contains “receipt” to Finance/Receipts") })

            #expect(await stage.press("Add Rule"))
            await stage.settle(until: { sheet.dismissed })
            #expect(store.added.count == 1)
            let added = try #require(store.added.first)
            #expect(added.destinationSubpath == "Finance/Receipts")
            #expect(added.condition == .nameContains("receipt"))
            #expect(sheet.dismissed)
        }

        /// It said the folder is made in the folder being tidied, which is
        /// wrong for any folder set to file "In another folder" — and the
        /// editor cannot know which kind of folder a rule will run in.
        @Test("The note under the folder names both places it can be made")
        func folderNoteNamesBothPlaces() async {
            let sheet = await EditorSheet(RuleEditorViewModel(store: EditorSmokeStore()))
            defer { sheet.stage.close() }

            let screen = await sheet.stage.readThrough()

            #expect(screen.contains(localised(
                "If the folder isn't there yet, it's made inside the folder you sort, or inside the other folder you chose to file into."
            )))
            #expect(!screen.contains { $0.contains("The folder is made inside the folder you sort") })
        }

        /// The field wrote its number back only when editing ended, and
        /// clicking Add Rule does not end it: the rule was saved with thirty
        /// days while the field said forty-five.
        @Test("A number typed and not yet confirmed is the one the rule is saved with")
        func typedNumberIsSaved() async throws {
            let store = EditorSmokeStore()
            let viewModel = RuleEditorViewModel(store: store)
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[0].id, kind: .olderThan))
            viewModel.destination = "Old"
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }

            #expect(await stage.type("45", into: "Amount"))
            await stage.settle(until: { stage.shows("more than 45 days ago") })
            #expect(viewModel.conditions[0].number == 45)

            #expect(await stage.press("Add Rule"))
            await stage.settle(until: { sheet.dismissed })
            let added = try #require(store.added.first)
            #expect(added.condition == .olderThan(days: 45, field: .modified))
        }

        @Test(
            "Text in the number field that is no whole number leaves the clause unfinished, and nothing is saved",
            arguments: ["", "abc", "1.5", "4 5 6", "-3", "0"]
        )
        func untypableNumberIsNotSaved(typed: String) async {
            let store = EditorSmokeStore()
            let viewModel = RuleEditorViewModel(store: store)
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[0].id, kind: .largerThan, number: 30))
            viewModel.destination = "Big"
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }

            #expect(await stage.type(typed, into: "Amount"))
            await stage.settle(until: { stage.shows("Choose which files to move to Big") })

            #expect(viewModel.conditions[0].makeCondition() == nil)
            #expect(!viewModel.canSave)
            // What was typed stays in the field to be put right, rather than
            // being swapped for a number nobody typed.
            #expect(stage.count { $0.label == "Amount" && $0.value == typed } == 1)
            await stage.press("Add Rule")
            #expect(store.added.isEmpty)
        }

        @Test("A number changed from outside the field is shown in it")
        func numberFromElsewhereIsShown() async {
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore())
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[0].id, kind: .olderThan, number: 30))
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }
            #expect(stage.count { $0.label == "Amount" && $0.value == "30" } == 1)

            // Into pixels, where thirty is no size, so the clause starts at 800.
            viewModel.update(RuleConditionDraft(id: viewModel.conditions[0].id, kind: .narrowerThan, number: 30))
            await stage.settle(until: { stage.count { $0.label == "Amount" && $0.value == "800" } == 1 })

            #expect(stage.count { $0.label == "Amount" && $0.value == "800" } == 1)
        }

        @Test("Add Condition adds a clause; Remove takes one away but never the last; Cancel asks to close")
        func addRemoveCancel() async {
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore())
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }
            #expect(stage.count { $0.label == "Remove" } == 0)

            #expect(await stage.press("Add Condition"))
            await stage.settle(until: { stage.shows("A file must fit") })
            #expect(viewModel.conditions.count == 2)
            #expect(stage.count { $0.label == "Remove" } == 2)

            #expect(await stage.press("Remove"))
            await stage.settle(until: { !stage.shows("A file must fit") })
            #expect(viewModel.conditions.count == 1)

            #expect(await stage.press("Cancel"))
            #expect(sheet.dismissed)
        }

        @Test("Written from a folder, the rule is given to it, with a box per folder, until widened")
        func scopedToAFolder() async {
            let downloads = FolderSummary(id: FolderID(), displayName: "Downloads", path: "/D", hasLostAccess: false)
            let desktop = FolderSummary(id: FolderID(), displayName: "Desktop", path: "/E", hasLostAccess: false)
            let seed = RuleSeed(
                drafts: [RuleConditionDraft(kind: .fileExtension, text: "pdf")],
                description: "Statement.pdf",
                checksFirst: true
            )
            let viewModel = RuleEditorViewModel(
                seed: seed,
                store: EditorSmokeStore(),
                folderID: downloads.id,
                folderName: "Downloads",
                folders: [downloads, desktop]
            )
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }
            await stage.scrollToEnd()

            #expect(stage.shows("Applies to Downloads only."))
            #expect(stage.count { ($0.label ?? "").hasSuffix("Only the folders ticked below") } == 1)
            #expect(stage.count { $0.label == "Desktop" } == 1)
            // Nothing is being changed yet, so no other folder to warn about.
            #expect(!stage.shows("Changes reach every folder"))

            #expect(await stage.press { $0.label == "Desktop" })
            await stage.settle(until: { stage.shows("Applies to Downloads and Desktop.") })
            #expect(viewModel.scope == .folders([downloads.id, desktop.id]))

            #expect(await stage.press { ($0.label ?? "").hasSuffix("Every folder you sort") })
            await stage.settle(until: { stage.shows("Applies to every folder you sort.") })
            #expect(viewModel.appliesToEveryFolder)
            #expect(stage.count { $0.label == "Desktop" } == 0, "no boxes while the rule is for every folder")
        }

        @Test("A rule on no folder says it does nothing yet")
        func noFolderTicked() async {
            let downloads = FolderSummary(id: FolderID(), displayName: "Downloads", path: "/D", hasLostAccess: false)
            let viewModel = RuleEditorViewModel(
                store: EditorSmokeStore(), folderID: downloads.id, folderName: "Downloads", folders: [downloads]
            )
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }
            await stage.scrollToEnd()

            #expect(await stage.press { $0.label == "Downloads" })
            await stage.settle(until: { stage.shows("Applies to no folder yet.") })
            #expect(viewModel.scope.appliesNowhere)
        }

        @Test("Describing a rule in words fills in its clauses")
        func describedInWords() async {
            let suggester = EditorSmokeSuggester(
                answer: .success(RuleSuggestion(fileKind: "image", destination: "Shots"))
            )
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore(), suggester: suggester)
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }

            let screen = stage.read()
            #expect(screen.contains("Describe it"))
            #expect(screen.contains { $0.hasPrefix("Fills in the conditions below") })
            #expect(screen.contains("Fill In"))

            #expect(await stage.type("move screenshots into Shots", into: "e.g. put invoices", submits: true))
            await stage.settle(until: { viewModel.destination == "Shots" })
            #expect(stage.shows("Move images to Shots"))
        }

        @Test("While the model thinks, a spinner stands in for Fill In")
        func whileSuggesting() async {
            let suggester = EditorSmokeSuggester(
                answer: .success(RuleSuggestion(fileKind: "pdf", destination: "Papers")),
                holds: true
            )
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore(), suggester: suggester)
            viewModel.spokenDescription = "PDFs into Papers"
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }

            #expect(await stage.press("Fill In"))
            await stage.settle(until: { viewModel.isSuggesting })
            #expect(viewModel.isSuggesting)
            #expect(!stage.read().contains("Fill In"))

            suggester.release()
            await stage.settle(until: { !viewModel.isSuggesting })
            #expect(stage.read().contains("Fill In"))
            #expect(viewModel.destination == "Papers")
        }

        @Test("Closing the sheet while the model thinks stops it, and the answer lands nowhere")
        func closedWhileSuggesting() async {
            let suggester = EditorSmokeSuggester(
                answer: .success(RuleSuggestion(fileKind: "pdf", destination: "Papers")),
                holds: true
            )
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore(), suggester: suggester)
            viewModel.spokenDescription = "PDFs into Papers"
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage

            #expect(await stage.press("Fill In"))
            await stage.settle(until: { viewModel.isSuggesting })
            stage.close()
            await stage.settle(until: { !viewModel.isSuggesting })

            #expect(suggester.wasCancelled)
            #expect(!viewModel.isSuggesting)
            #expect(viewModel.destination.isEmpty)
            #expect(viewModel.suggestionMessage == nil)
        }

        @Test("A suggestion that does not come through says so under the field")
        func suggestionFails() async {
            let suggester = EditorSmokeSuggester(answer: .failure(.notUnderstood))
            let viewModel = RuleEditorViewModel(store: EditorSmokeStore(), suggester: suggester)
            viewModel.spokenDescription = "tidy it"
            let sheet = await EditorSheet(viewModel)
            defer { sheet.stage.close() }

            #expect(await sheet.stage.press("Fill In"))
            await sheet.stage.settle(until: { viewModel.suggestionMessage != nil })

            #expect(sheet.stage.shows("That didn't come through."))
        }

        @Test(
            "Moving a rule's folder asks about the rules that shared it, and does as answered",
            arguments: ["Move Them Too", "Only This Rule", "Cancel"]
        )
        func rulesLeftBehind(answer: String) async throws {
            let store = EditorSmokeStore(rules: [EditorSample.pdfs, EditorSample.invoices])
            let viewModel = try #require(
                RuleEditorViewModel(
                    editing: EditorSample.pdfs,
                    store: store,
                    neighbours: [EditorSample.pdfs, EditorSample.invoices]
                )
            )
            viewModel.destination = "Documents/PDFs"
            let sheet = await EditorSheet(viewModel)
            let stage = sheet.stage
            defer { stage.close() }

            #expect(await stage.press("Save Changes"))
            await stage.settle(until: { stage.sheetCount == 1 })
            let question = stage.read()
            #expect(question.contains("Other rules also file into this folder. Move them to “Documents/PDFs” too?"))
            #expect(question.contains("Invoices"))

            #expect(await stage.press(answer))
            await stage.settle(until: { answer == "Cancel" ? stage.sheetCount == 0 : sheet.dismissed })
            let moved = store.updated.map(\.id)
            switch answer {
            case "Move Them Too": #expect(moved == [EditorSample.pdfs.id, EditorSample.invoices.id])
            case "Only This Rule": #expect(moved == [EditorSample.pdfs.id])
            default: #expect(moved.isEmpty)
            }
            #expect(sheet.dismissed == (answer != "Cancel"))
        }
    }

    // MARK: - From the plan to the rules

    /// The main window's ways into Settings from a plan, drawn on their own.
    @Suite("Ways from the plan into the rules, drawn", .serialized)
    @MainActor
    struct RuleNavigationRenderTests {
        private func previewing() async -> MainViewModel {
            let viewModel = MainViewModel(workflow: PreviewWorkflow())
            await viewModel.open(url: PreviewSamples.folder.url, origin: .fileImporter)
            while viewModel.isReadingFiles { await Task.yield() }
            return viewModel
        }

        private func stage(_ content: some View, navigator: SettingsNavigator?) async -> EditorStage {
            let stage = if let navigator {
                EditorStage(VStack { content }.environment(navigator), size: CGSize(width: 420, height: 200))
            } else {
                EditorStage(VStack { content }, size: CGSize(width: 420, height: 200))
            }
            await stage.settle()
            return stage
        }

        @Test("The rule-sources line is a link to the folder's rules only when there is somewhere to go")
        func ruleSources() async {
            let viewModel = await previewing()
            let navigator = SettingsNavigator()
            let linked = await stage(
                RuleSourcesButton(viewModel: viewModel) { Text(verbatim: "Using: global rules") },
                navigator: navigator
            )
            defer { linked.close() }

            #expect(linked.count { $0.isPressable && $0.label == "Using: global rules" } == 1)
            #expect(await linked.press("Using: global rules"))
            #expect(navigator.tab == .folders)
            #expect(navigator.pendingFolder == PreviewSamples.folder.id)

            let notPreviewing = MainViewModel(workflow: PreviewWorkflow())
            let plain = await stage(
                RuleSourcesButton(viewModel: notPreviewing) { Text(verbatim: "Using: global rules") },
                navigator: SettingsNavigator()
            )
            defer { plain.close() }
            #expect(plain.shows("Using: global rules"))
            #expect(plain.count(where: \.isPressable) == 0)
        }

        @Test("Edit Rule… names each rule when a group was filled by several, and opens the one picked")
        func editRuleItems() async throws {
            let viewModel = await previewing()
            let navigator = SettingsNavigator()
            var group = PlanGroup(ruleID: RuleID("builtin.pdfs"), title: "PDFs", entries: [])
            let single = await stage(RuleEditMenuItems(group: group, viewModel: viewModel), navigator: navigator)
            defer { single.close() }
            #expect(single.read().contains("Edit Rule…"))

            group.absorb(ruleID: RuleID("custom.papers"), name: "Papers", entries: [])
            let several = await stage(RuleEditMenuItems(group: group, viewModel: viewModel), navigator: navigator)
            defer { several.close() }
            let screen = several.read()
            #expect(screen.contains("Edit Rule “PDFs”…"))
            #expect(screen.contains("Edit Rule “Papers”…"))

            #expect(await several.press("Edit Rule “Papers”…"))
            #expect(navigator.tab == .rules)
            #expect(navigator.pendingRule == .init(id: RuleID("custom.papers"), folder: viewModel.previewedFolderID))

            let nowhere = await stage(RuleEditMenuItems(group: group, viewModel: viewModel), navigator: nil)
            defer { nowhere.close() }
            #expect(!nowhere.shows("Edit Rule"))
        }

        @Test("Create Rule… names the one file, or says these files, and opens the editor on them")
        func createRuleItem() async throws {
            let viewModel = await previewing()
            let plain = await stage(CreateRuleMenuItem(viewModel: viewModel, path: "report.pdf"), navigator: nil)
            defer { plain.close() }
            #expect(!plain.shows("Create Rule"), "no way to make a rule, no item")

            viewModel.ruleEditorFactory = { seed, folder, onSaved in
                RuleEditorViewModel(
                    seed: seed,
                    store: EditorSmokeStore(),
                    folderID: folder.id,
                    folderName: folder.displayName,
                    onSaved: onSaved
                )
            }
            let one = await stage(CreateRuleMenuItem(viewModel: viewModel, path: "report.pdf"), navigator: nil)
            defer { one.close() }
            #expect(one.read().contains("Create Rule from “report.pdf”…"))

            viewModel.pick("report.pdf", .alone)
            viewModel.pick("Menu.pdf", .toggle)
            let several = await stage(
                CreateRuleMenuItem(viewModel: viewModel, path: "report.pdf"),
                navigator: nil
            )
            defer { several.close() }
            #expect(several.read().contains("Create Rule from These Files…"))

            #expect(await several.press("Create Rule from These Files…"))
            await several.settle(until: { viewModel.ruleEditor != nil })
            let editor = try #require(viewModel.ruleEditor)
            #expect(editor.conditions.contains { $0.kind == .fileKind && $0.fileKind == .pdf })
        }

        /// Only the marking: the pick itself is a tap gesture, which neither
        /// mouse events sent to the window nor an accessibility press reach, and
        /// is the view model's to test.
        @Test("A file row picked for a rule is marked as picked, and one that is not is not")
        func pickableRow() async {
            let viewModel = await previewing()
            viewModel.pick("Menu.pdf", .alone)
            let stage = await stage(
                VStack {
                    Text(verbatim: "report.pdf").pickableForRule("report.pdf", viewModel: viewModel)
                    Text(verbatim: "Menu.pdf").pickableForRule("Menu.pdf", viewModel: viewModel)
                }
                .environment(\.pickableFiles, ["report.pdf", "Menu.pdf"]),
                navigator: nil
            )
            defer { stage.close() }

            #expect(stage.count { $0.value == "Menu.pdf" && $0.isSelected } == 1)
            #expect(stage.count { $0.value == "report.pdf" && !$0.isSelected } == 1)
            #expect(stage.isPainted)
        }
    }
}
