import AppKit
import Synchronization
import SwiftUI
import Testing
import TidyApplication
import TidyDomain
import UniformTypeIdentifiers
@testable import TidyUI

// Every view of the main window, rendered in a real window on every run.
//
// `RenderWindowTests` draws the same states to PNG, but only when asked to, so
// on an ordinary run no view body executed at all and a crash in one — an index
// out of range on an empty plan, say — would ship. These render each state
// once, cheaply, and check that it drew and says what that state is for.

@Suite("The main window draws every layout in every state", .serialized)
@MainActor
struct MainWindowRenderSmokeTests {
    @Test("Each state draws, in light and dark, and says what it is for", arguments: MainWindowLayout.allCases)
    func everyStage(layout: MainWindowLayout) async throws {
        for stage in MainWindowPreview.Stage.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let staged = await StagedWindow(stage)
                let render = WindowRender(
                    staged.window(layout: layout),
                    size: layout.idealSize,
                    scheme: scheme,
                    // The real glass in light, the render stand-ins in dark, so
                    // both sides of every `tidyButtonStyle` run.
                    isSnapshot: scheme == .dark
                )
                defer { render.close() }
                await staged.settle(render)

                #expect(render.drewSomething, "\(layout) \(stage) \(scheme)")
                for expected in staged.expectedTexts(in: layout) {
                    #expect(render.shows(expected), "\(layout) \(stage) \(scheme) should say “\(expected)”")
                }
                staged.finish()
            }
        }
    }
}


// MARK: - A window in one state

/// A view model walked into one of the window's states the way the app walks
/// it there, with the workflow that answered it.
@MainActor
private final class StagedWindow {
    let stage: MainWindowPreview.Stage
    let workflow: SmokeWorkflow
    let viewModel: MainViewModel
    let history: HistoryViewModel
    private var inFlight: [Task<Void, Never>] = []

    init(_ stage: MainWindowPreview.Stage, workflow: SmokeWorkflow? = nil) async {
        self.stage = stage
        let workflow = workflow ?? SmokeWorkflow(
            stall: stage == .scanning ? .opening : stage == .tidying ? .tidying : .none,
            openFailure: stage == .failure ? TidyError.folderRefused(.systemLocation) : nil
        )
        self.workflow = workflow
        viewModel = MainViewModel(workflow: workflow)
        history = HistoryViewModel(workflow: workflow)
        await walk()
    }

    private func walk() async {
        let url = workflow.preview.folder.url
        switch stage {
        case .drop, .dragging:
            await viewModel.refreshRecentFolders()
            if stage == .dragging { viewModel.setDropTargeted(true) }
        case .scanning:
            inFlight.append(Task { await viewModel.open(url: url, origin: .fileImporter) })
            await until { if case .scanning = self.viewModel.state { true } else { false } }
        case .preview, .failure:
            await viewModel.open(url: url, origin: .fileImporter)
            await until { !self.viewModel.isReadingFiles }
        case .tidying:
            await viewModel.open(url: url, origin: .fileImporter)
            await until { !self.viewModel.isReadingFiles }
            inFlight.append(Task { await viewModel.tidy() })
            await until { if case .tidying = self.viewModel.state { true } else { false } }
        case .done, .undone:
            await viewModel.open(url: url, origin: .fileImporter)
            await viewModel.tidy()
            if stage == .undone { await viewModel.undo() }
        }
    }

    /// The whole window, in one layout, kept in a store of its own.
    func window(layout: MainWindowLayout) -> some View {
        let defaults = UserDefaults(suiteName: "TidyUI.smoke.\(layout.rawValue)") ?? .standard
        defaults.set(layout.rawValue, forKey: MainWindowLayout.storageKey)
        return MainWindowView(viewModel: viewModel, historyViewModel: history)
            .defaultAppStorage(defaults)
    }

    /// Lets the window's own `.task`s run — the recent folders it asks for on
    /// appearing — and lays it out again with what they brought.
    func settle(_ render: WindowRender) async {
        await until { self.workflow.recentFolderReads > 0 }
        render.settle()
    }

    /// What this state says in `layout`, and no other state says.
    func expectedTexts(in layout: MainWindowLayout) -> [String] {
        let folder = workflow.preview.folder.displayName
        return switch stage {
        case .drop: ["Drop a folder to tidy", "Desktop"]
        // The classic window says it only with its symbol.
        case .dragging: [layout == .classic ? "Drop a folder to tidy" : "Release to see the plan"]
        case .scanning, .tidying: [folder]
        case .preview: [viewModel.primaryActionTitle]
        case .done: [folder, "\(workflow.receipt.movedCount) files"]
        case .undone: ["\(workflow.undoRestoredCount)"]
        case .failure: [FailureMessage.text(for: TidyError.folderRefused(.systemLocation))]
        }
    }

    /// Lets go of anything still waiting on the workflow.
    func finish() {
        viewModel.startOver()
        inFlight.forEach { $0.cancel() }
    }
}

// MARK: - The rest of the app

/// Answers from `PreviewSamples` unless told otherwise, and waits for ever
/// where a state has to stay put — until the waiting task is cancelled.
private final class SmokeWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    enum Stall { case none, opening, tidying, suggesting }

    let preview: FolderPreview
    let receipt: TidyReceipt
    let undoRestoredCount: Int
    let stall: Stall
    let openFailure: (any Error)?
    let tidyFailure: (any Error)?
    let undoFailure: (any Error)?
    let access: TidyAccess
    let suggestionsFound: [CategorySuggestion]
    let recents: [RecentFolder]
    let records: [TidyRecord]
    let intents: [TidyIntent]
    let historyLost: Bool
    let historyFailure: (any Error)?
    let reachable: Bool
    private let counts = Mutex(Counts())

    private struct Counts {
        var recentFolders = 0
        var history = 0
        var access = 0
    }

    init(
        preview: FolderPreview = PreviewSamples.preview,
        receipt: TidyReceipt = PreviewSamples.receipt,
        undoRestoredCount: Int = 126,
        stall: Stall = .none,
        openFailure: (any Error)? = nil,
        tidyFailure: (any Error)? = nil,
        undoFailure: (any Error)? = nil,
        access: TidyAccess = .free(remaining: 3),
        suggestions: [CategorySuggestion] = PreviewSamples.suggestions,
        recents: [RecentFolder] = PreviewSamples.recentFolders,
        records: [TidyRecord] = PreviewSamples.history,
        intents: [TidyIntent] = [],
        historyLost: Bool = false,
        historyFailure: (any Error)? = nil,
        reachable: Bool = true
    ) {
        self.preview = preview
        self.receipt = receipt
        self.undoRestoredCount = undoRestoredCount
        self.stall = stall
        self.openFailure = openFailure
        self.tidyFailure = tidyFailure
        self.undoFailure = undoFailure
        self.access = access
        self.suggestionsFound = suggestions
        self.recents = recents
        self.records = records
        self.intents = intents
        self.historyLost = historyLost
        self.historyFailure = historyFailure
        self.reachable = reachable
    }

    var recentFolderReads: Int { counts.withLock { $0.recentFolders } }
    var historyReads: Int { counts.withLock { $0.history } }
    var accessReads: Int { counts.withLock { $0.access } }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        if let openFailure { throw openFailure }
        if stall == .opening { try await Task.sleep(for: .seconds(3_600)) }
        return preview
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        try await openFolder(at: preview.folder.url, origin: .fileImporter)
    }

    func execute(plan: TidyPlan, folder: FolderReference, filing: PreviewedFiling) async throws -> TidyReceipt {
        if stall == .tidying { try await Task.sleep(for: .seconds(3_600)) }
        if let tidyFailure { throw tidyFailure }
        return receipt
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        if let undoFailure { throw undoFailure }
        return UndoReceipt(recordID: recordID, restoredCount: undoRestoredCount, failures: [], state: .fullyUndone)
    }

    func canSuggestCategories() async -> Bool { !suggestionsFound.isEmpty || stall == .suggesting }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        if stall == .suggesting { try? await Task.sleep(for: .seconds(3_600)) }
        return suggestionsFound
    }

    func reopenFolder(id: FolderID, acceptingSuggestions accepted: [String: String]) async throws -> FolderPreview {
        preview
    }

    func recentFolders() async -> [RecentFolder] {
        counts.withLock { $0.recentFolders += 1 }
        return recents
    }

    func history() async throws -> [TidyRecord] {
        counts.withLock { $0.history += 1 }
        if let historyFailure { throw historyFailure }
        return records
    }

    func unfinishedTidies() async throws -> [TidyIntent] { intents }
    func historyWasLost() async -> Bool { historyLost }
    func clearHistory() async throws {}
    func showInFinder(folderID: FolderID) async -> Bool { reachable }
    func neverMove(relativePath: String) async throws {}

    func tidyAccess() async -> TidyAccess {
        counts.withLock { $0.access += 1 }
        return access
    }
}

// MARK: - A window to draw into

/// One view in a borderless window far off screen, never made key.
@MainActor
private final class WindowRender {
    let window: NSWindow
    let host: NSView

    init(_ content: some View, size: CGSize, scheme: ColorScheme = .light, isSnapshot: Bool = true) {
        Self.exposeAccessibility()
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let host = NSHostingView(rootView: content
            .environment(\.colorScheme, scheme)
            .environment(\.isSnapshotRendering, isSnapshot)
            .frame(width: size.width, height: size.height)
            .background(Theme.windowBackground))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        self.host = host
        window.orderFrontRegardless()
        settle()
    }

    /// SwiftUI builds its accessibility tree only for an app something is
    /// reading with — which is what this attribute tells it.
    private static func exposeAccessibility() {
        _ = NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"),
            with: NSNumber(value: true),
            with: "AXEnhancedUserInterface"
        )
    }

    /// One layout pass, and one turn of the run loop for what it scheduled.
    /// Lists and tables fill in their visible rows on the first.
    func settle() {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date())
        host.layoutSubtreeIfNeeded()
    }


    func close() {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    /// True when the window drew more than one colour: something, rather than
    /// an empty frame.
    var drewSomething: Bool {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.bitmapData, rep.bitsPerPixel == 32 else { return false }
        let first = UnsafeRawPointer(data).loadUnaligned(as: UInt32.self)
        for y in stride(from: 0, to: rep.pixelsHigh, by: 3) {
            let row = UnsafeRawPointer(data + y * rep.bytesPerRow)
            for x in stride(from: 0, to: rep.pixelsWide, by: 3)
            where row.loadUnaligned(fromByteOffset: x * 4, as: UInt32.self) != first {
                return true
            }
        }
        return false
    }

    /// Every label, value and title the window offers VoiceOver.
    var texts: [String] {
        var found: [String] = []
        visit(host, depth: 0) { element in
            for key in ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"] {
                if let text = Self.ask(element, key) as? String, !text.isEmpty { found.append(text) }
            }
            return false
        }
        return found
    }


    /// Whether anything in the window says `text`. Breadth first, because
    /// what a state says is near the top and a long list's rows are not.
    func shows(_ text: String) -> Bool {
        var queue: [Any] = [host]
        var index = 0
        while index < queue.count {
            guard let element = queue[index] as? NSObject else { index += 1; continue }
            index += 1
            for key in ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"] {
                if let said = Self.ask(element, key) as? String, said.contains(text) { return true }
            }
            queue += (Self.ask(element, "accessibilityChildren") as? [Any]) ?? []
        }
        return false
    }

    /// Presses the first button whose label, title or value is `label`, the
    /// way VoiceOver would, and lays the window out again.
    @discardableResult
    func press(_ label: String) -> Bool {
        var pressed = false
        visit(host, depth: 0) { element in
            let names = ["accessibilityLabel", "accessibilityTitle"].compactMap { Self.ask(element, $0) as? String }
            guard names.contains(label),
                  element.responds(to: NSSelectorFromString("accessibilityPerformPress"))
            else { return false }
            _ = element.perform(NSSelectorFromString("accessibilityPerformPress"))
            pressed = true
            return true
        }
        settle()
        return pressed
    }

    /// Walks the accessibility tree until `found` says stop. SwiftUI's own
    /// elements answer the informal protocol only, so they are asked by
    /// selector rather than cast.
    @discardableResult
    private func visit(_ element: Any, depth: Int, _ found: (NSObject) -> Bool) -> Bool {
        guard depth < 60, let object = element as? NSObject else { return false }
        if found(object) { return true }
        for child in (Self.ask(object, "accessibilityChildren") as? [Any]) ?? [] {
            if visit(child, depth: depth + 1, found) { return true }
        }
        return false
    }

    private static func ask(_ object: NSObject, _ key: String) -> Any? {
        let selector = NSSelectorFromString(key)
        if object.responds(to: selector) {
            return object.perform(selector)?.takeUnretainedValue()
        }
        // Table rows answer only the older, attribute-named protocol.
        let attribute = NSSelectorFromString("accessibilityAttributeValue:")
        let names = [
            "accessibilityChildren": "AXChildren", "accessibilityLabel": "AXDescription",
            "accessibilityValue": "AXValue", "accessibilityTitle": "AXTitle", "accessibilityRole": "AXRole"
        ]
        guard let name = names[key], object.responds(to: attribute) else { return nil }
        return object.perform(attribute, with: name)?.takeUnretainedValue()
    }
}

// MARK: - Waiting

/// Yields the main actor until `condition` holds, or ten seconds pass: long
/// enough for any answer the workflow gives, short enough that a state that
/// never arrives fails the test rather than hanging it.
@MainActor
@discardableResult
private func until(_ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        await Task.yield()
    }
    return true
}
