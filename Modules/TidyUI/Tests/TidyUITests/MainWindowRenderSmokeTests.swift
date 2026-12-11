import AppKit
import PurchaseCore
import PurchaseTestKit
import PurchaseUI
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
// once, cheaply, check that it drew and says what that state is for, and press
// its buttons the way VoiceOver would.

extension DrawnWindows {
    @Suite("The main window, drawn", .serialized)
    @MainActor
    struct MainWindowRenderSmokeTests {}
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The main window draws every layout in every state")
    @MainActor
    struct States {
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

                    // Drawing is the slow part, and dark draws the same layout.
                    if scheme == .light {
                        #expect(render.drewSomething, "\(layout) \(stage)")
                    }
                    for expected in staged.expectedTexts(in: layout) {
                        #expect(render.shows(expected), "\(layout) \(stage) \(scheme) should say “\(expected)”")
                    }
                    staged.finish()
                }
            }
        }

        @Test("The window draws at its smallest and at a very large size", arguments: MainWindowLayout.allCases)
        func sizes(layout: MainWindowLayout) async {
            for size in [MainWindowLayout.minimumSize, CGSize(width: 1_600, height: 1_200)] {
                for stage in [MainWindowPreview.Stage.preview, .done] {
                    let staged = await StagedWindow(stage)
                    let render = WindowRender(staged.window(layout: layout), size: size)
                    defer { render.close() }
                    await staged.settle(render)

                    if size == MainWindowLayout.minimumSize {
                        #expect(render.drewSomething, "\(layout) \(stage) at its smallest")
                    }
                    for expected in staged.expectedTexts(in: layout) {
                        #expect(render.shows(expected), "\(layout) \(stage) at \(size) should say “\(expected)”")
                    }
                    staged.finish()
                }
            }
        }

        @Test("A folder that cannot be tidied says why, in every layout", arguments: MainWindowLayout.allCases)
        func refusals(layout: MainWindowLayout) async {
            let errors: [any Error] = [
                TidyError.folderRefused(.homeRoot),
                TidyError.folderRefused(.volumeRoot),
                TidyError.folderRefused(.insideAPackage),
                FolderAccessError.accessLost(FolderID()),
                FolderGrantError.unreachable,
                CocoaError(.fileReadNoPermission)
            ]
            for error in errors {
                let staged = await StagedWindow(.failure, workflow: SmokeWorkflow(openFailure: error))
                let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
                defer { render.close() }
                await staged.settle(render)

                #expect(render.shows(FailureMessage.text(for: error)), "\(layout) \(error)")
                staged.finish()
            }
        }

        @Test("A tidy that fails on the way leaves the plan for the reason", arguments: MainWindowLayout.allCases)
        func tidyFails(layout: MainWindowLayout) async {
            let error = CocoaError(.fileWriteOutOfSpace)
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(tidyFailure: error))
            let tidy = staged.viewModel.primaryActionTitle
            await staged.viewModel.tidy()
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows(FailureMessage.text(for: error)))
            #expect(!render.shows(tidy))
            staged.finish()
        }

        @Test(
            "A folder held over a refusal says what letting go will do instead",
            arguments: [MainWindowLayout.ledger, .workbench, .beforeAfter]
        )
        func draggingOverARefusal(layout: MainWindowLayout) async {
            let staged = await StagedWindow(.failure)
            staged.viewModel.setDropTargeted(true)
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("Release to see the plan"))
            #expect(!render.shows(FailureMessage.text(for: TidyError.folderRefused(.systemLocation))))
            staged.finish()
        }

        @Test("With no folders opened before, the drop target offers none", arguments: MainWindowLayout.allCases)
        func noRecentFolders(layout: MainWindowLayout) async {
            let staged = await StagedWindow(.drop, workflow: SmokeWorkflow(recents: []))
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("Drop a folder to sort"))
            // Names no layout uses for anything else: Before & After draws an
            // example tree with a Screenshots folder in it.
            for name in ["Project Dump", "Old Mac Backup"] {
                #expect(!render.shows(name), "\(layout) \(name)")
            }
            staged.finish()
        }

        @Test("Picking another layout tells the window, so it can grow to fit")
        func layoutChoice() async {
            let staged = await StagedWindow(.drop)
            let defaults = UserDefaults(suiteName: "TidyUI.smoke.choice") ?? .standard
            defaults.set(MainWindowLayout.classic.rawValue, forKey: MainWindowLayout.storageKey)
            let chosen = Calls<MainWindowLayout>()
            let window = MainWindowView(viewModel: staged.viewModel, historyViewModel: staged.history) {
                chosen.values.append($0)
            }
            .defaultAppStorage(defaults)
            let render = WindowRender(window, size: MainWindowLayout.classic.idealSize)
            defer { render.close() }
            await staged.settle(render)
            #expect(chosen.values.isEmpty)

            defaults.set(MainWindowLayout.workbench.rawValue, forKey: MainWindowLayout.storageKey)
            await render.settle(until: { !chosen.values.isEmpty })

            #expect(chosen.values == [.workbench])
            #expect(render.shows("Sidebar"))
            staged.finish()
        }

        @Test("A change in where the store stands asks the gate again")
        func storeStanding() async {
            let workflow = SmokeWorkflow(access: .unlocked)
            let staged = await StagedWindow(.drop, workflow: workflow)
            #expect(staged.viewModel.access == nil)
            let front = SimulatedStoreFront(catalogue: TidyProducts.catalogue)
            let store = PurchaseStore(catalogue: TidyProducts.catalogue, front: front)
            let render = WindowRender(
                staged.window(layout: .classic).purchaseStore(store),
                size: MainWindowLayout.classic.idealSize
            )
            defer { render.close() }

            // The store's first answer moves it off "unknown".
            await render.settle(until: { staged.viewModel.access != nil })

            #expect(staged.viewModel.access == .unlocked)
            staged.finish()
        }

        @Test("The rule-sources line opens where the plan's rules are kept", arguments: MainWindowLayout.allCases)
        func ruleSources(layout: MainWindowLayout) async throws {
            for preview in [PreviewSamples.preview, SmokeFolders.calm] {
                let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: preview, suggestions: []))
                let navigator = SettingsNavigator()
                let render = WindowRender(staged.window(layout: layout).environment(navigator), size: layout.idealSize)
                defer { render.close() }
                await staged.settle(render)
                let summary = try #require(staged.viewModel.ruleSourceSummary)

                try #require(render.press(containing: summary), "\(layout) \(summary)")

                // A folder that differs from the rest opens on its settings;
                // any other, on the main list.
                if !preview.ruleUse.differs {
                    #expect(navigator.tab == .rules, "\(layout)")
                } else {
                    #expect(navigator.tab == .folders, "\(layout)")
                    #expect(navigator.pendingFolder == preview.folder.id, "\(layout)")
                }
                staged.finish()
            }
        }

        @Test("The Xcode previews walk the window into the state each is named for")
        func previews() async {
            let expected: [(MainWindowPreview.Stage, String)] = [
                (.drop, "Drop a folder to sort"),
                (.dragging, "Drop a folder to sort"),
                (.scanning, "Reading Downloads…"),
                (.preview, "Sort 129 Files"),
                (.tidying, "Sorting Downloads…"),
                (.done, "Downloads is sorted"),
                (.undone, "Restored 126 files"),
                (.partlyUndone, "Restored 123 of 126 files"),
                (.failure, FailureMessage.text(for: TidyError.folderRefused(.systemLocation)))
            ]
            for (stage, text) in expected {
                let render = WindowRender(MainWindowPreview(stage), size: MainWindowLayout.classic.idealSize)
                defer { render.close() }

                // Passing through the plan on the way, whose rows are slow to
                // read and never say what is waited for.
                await render.settle(until: { render.shows(text, inRows: false) })

                #expect(render.shows(text), "\(stage)")
            }
        }

        @Test("The tidying screen names the folder even without the plan it is moving")
        func tidyingWithoutAPlan() {
            let screens: [(String, AnyView)] = [
                ("ledger", AnyView(LedgerTidyingView(folderName: "Nameless", plan: nil))),
                ("beforeAfter", AnyView(BeforeAfterTidyingView(folderName: "Nameless", plan: nil))),
                ("workbench", AnyView(HStack {
                    WorkbenchTidyingSidebar(folderName: "Nameless", plan: nil)
                    WorkbenchTidyingDetail(folderName: "Nameless", plan: nil, destination: nil)
                }))
            ]
            for (name, screen) in screens {
                let render = WindowRender(screen, size: MainWindowLayout.beforeAfter.idealSize)
                defer { render.close() }

                #expect(render.shows("Nameless"), "\(name)")
            }
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    /// A SwiftUI `List` or `Table` handed 250 rows or more in one update makes
    /// AppKit log a reentrant operation in its NSTableView delegate — "this
    /// warning will become an assert in the future". The plans, the queue,
    /// the receipt and the progress list are drawn without one, so a folder
    /// of any size is safe from it in every layout. `Spikes/ListReentrancy`
    /// shows the warning with nothing of Sortbot's in it.
    @Suite("No layout hands hundreds of files to a table")
    @MainActor
    struct LongLists {
        /// AppKit's warning, matched on its words that matter rather than
        /// on the whole sentence, which a release may reword.
        private func warns(_ log: String) -> Bool {
            log.lowercased().contains("reentrant") && log.contains("NSTableView")
        }

        @Test("A long plan, read again, opened in every part, tidied and drawn as it moves, logs no reentrant table", arguments: MainWindowLayout.allCases)
        func noReentrantTable(layout: MainWindowLayout) async throws {
            let marker = "LongLists capture \(UUID().uuidString)"
            let captured = await StandardError.captured {
                // Proof the capture sees what AppKit writes, which goes
                // through NSLog: without it, a capture that saw nothing
                // would pass.
                NSLog("%@", marker)
                // Drawn fresh, then replaced by a small plan and by the long
                // one again.
                let staged = await StagedWindow(
                    .preview,
                    workflow: SmokeWorkflow(preview: SmokeFolders.long, replans: [SmokeFolders.calm, SmokeFolders.long])
                )
                let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
                await staged.settle(render)
                for _ in 0 ..< 2 {
                    await staged.viewModel.planInputsChanged()
                    render.settle()
                }
                render.close()

                // Every part of the Workbench's plan, each a list of its own.
                if layout == .workbench, let digest = staged.viewModel.planDigest {
                    let parts: [WorkbenchSelection] = [.needsALook, .unsorted, .skipped]
                        + digest.plan.groups.map { .group($0.id) }
                    for part in parts {
                        let pane = WindowRender(
                            WorkbenchWindowContent(viewModel: staged.viewModel, selection: part),
                            size: layout.idealSize
                        )
                        pane.settle()
                        pane.close()
                    }
                }
                staged.finish()

                // Moving, and moved.
                for stage in [MainWindowPreview.Stage.tidying, .done] {
                    let preview = SmokeFolders.long
                    let tidied = await StagedWindow(stage, workflow: SmokeWorkflow(
                        preview: preview,
                        receipt: SmokeFolders.receipt(for: preview.plan),
                        stall: stage == .tidying ? .tidying : .none
                    ))
                    let drawn = WindowRender(tidied.window(layout: layout), size: layout.idealSize)
                    await tidied.settle(drawn)
                    drawn.close()
                    tidied.finish()
                }
            }

            let log = try #require(captured, "standard error could not be captured")
            try #require(log.contains(marker), "the capture saw nothing NSLog wrote")
            #expect(!warns(log), "\(layout): \(log.components(separatedBy: "\n").first { warns($0) } ?? "")")
        }

        /// Drawn lazily, rows are made as they come into view: each list the
        /// plan is drawn in has to show its files, not only its headings.
        @Test("Classic's plan, and every part of the Workbench's, shows its files")
        func listsShowTheirFiles() async throws {
            let staged = await StagedWindow(.preview)
            let plan = try #require(staged.viewModel.plan)
            let digest = try #require(staged.viewModel.planDigest)
            let classic = WindowRender(staged.window(layout: .classic), size: MainWindowLayout.classic.idealSize)
            await staged.settle(classic)
            let first = try #require(plan.groups.first?.entries.first)
            #expect(classic.shows(first.candidate.name), "classic: \(first.candidate.name)")
            classic.close()

            let queued = try #require(WorkbenchQueueSection.sections(of: digest, keeping: [:]).first?.entries.first)
            let group = try #require(plan.groups.last)
            let unsorted = try #require(plan.unsorted.first)
            let skipped = try #require(plan.skipped.first)
            let parts: [(WorkbenchSelection, String)] = [
                (.needsALook, queued.candidate.name),
                (.group(group.id), try #require(group.entries.first).candidate.name),
                (.unsorted, unsorted.name),
                (.skipped, skipped.candidate.name)
            ]
            for (part, name) in parts {
                let pane = WindowRender(
                    WorkbenchWindowContent(viewModel: staged.viewModel, selection: part),
                    size: MainWindowLayout.workbench.idealSize
                )
                #expect(pane.shows(name), "\(part): \(name)")
                pane.close()
            }
            staged.finish()
        }

        /// The headings and the rows were laid out apart, so a cell that
        /// could not shrink pushed its row out of line with them.
        @Test("A folder's rows line up with its headings, cell for cell")
        func columnsLineUp() async throws {
            let staged = await StagedWindow(.preview)
            let images = try #require(staged.viewModel.plan?.groups.first { $0.title == "Images" })
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .group(images.id)),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }
            await staged.settle(render)

            let heading = try #require(render.frame(ofElementSaying: "Lands as"))
            // An unticked file's cell says only that it stays put.
            let cell = try #require(render.frame(ofElementSaying: "Stays put"))
            #expect(abs(cell.minX - heading.minX) <= 1, "\(cell.minX) under \(heading.minX)")
            staged.finish()
        }

        @Test("The Workbench's moves list every file moved, as it moves and once it has")
        func movesListTheirFiles() async throws {
            for stage in [MainWindowPreview.Stage.tidying, .done] {
                let staged = await StagedWindow(stage, workflow: SmokeWorkflow(
                    stall: stage == .tidying ? .tidying : .none
                ))
                let render = WindowRender(staged.window(layout: .workbench), size: MainWindowLayout.workbench.idealSize)
                await staged.settle(render)
                let moved = try #require(PreviewSamples.plan.movingEntries.first)
                #expect(render.shows(moved.candidate.name), "\(stage): \(moved.candidate.name)")
                render.close()
                staged.finish()
            }
        }

        /// The rows were a list's or a table's, whose selection VoiceOver
        /// could make; drawn in a stack, they say how to be picked instead.
        @Test("A file in Classic's plan, Ledger's or a Workbench folder can be picked for a rule, and unpicked, with VoiceOver")
        func pickWithVoiceOver() async throws {
            let staged = await StagedWindow(.preview)
            let group = try #require(staged.viewModel.plan?.groups.last)
            let windows: [(String, AnyView)] = [
                ("classic", AnyView(staged.window(layout: .classic))),
                ("ledger", AnyView(staged.window(layout: .ledger))),
                ("workbench", AnyView(WorkbenchWindowContent(viewModel: staged.viewModel, selection: .group(group.id))))
            ]
            for (name, window) in windows {
                let render = WindowRender(window, size: MainWindowLayout.workbench.idealSize)
                await staged.settle(render)
                staged.viewModel.clearPicks()

                try #require(render.performAction(named: "Pick for a Rule"), "\(name): nothing offers a pick")
                #expect(staged.viewModel.pickedForRule.count == 1, "\(name)")

                try #require(render.performAction(named: "Unpick for a Rule"), "\(name): the pick offers no way back")
                #expect(staged.viewModel.pickedForRule.isEmpty, "\(name)")
                render.close()
            }
            staged.finish()
        }

        @Test("No table in any layout's plan, receipt or progress holds the files", arguments: MainWindowLayout.allCases)
        func noTableOfFiles(layout: MainWindowLayout) async throws {
            for stage in [MainWindowPreview.Stage.preview, .tidying, .done] {
                let preview = SmokeFolders.long
                let staged = await StagedWindow(stage, workflow: SmokeWorkflow(
                    preview: preview,
                    receipt: SmokeFolders.receipt(for: preview.plan),
                    stall: stage == .tidying ? .tidying : .none
                ))
                let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
                await staged.settle(render)

                // The Workbench's sidebar is a list of the folders, and the drop
                // screen's of recent folders: neither is the files.
                let rows = render.tables.map(\.numberOfRows).max() ?? 0
                #expect(rows < 100, "\(layout) \(stage): a table of \(rows) rows")
                render.close()
                staged.finish()
            }
        }
    }
}

/// Everything the process writes to its standard error while `body` runs —
/// where AppKit's warnings go — or nil when it could not be captured.
///
/// The whole process's, while it runs: what other suites write meanwhile is
/// caught too, and written on to the real standard error afterwards, so none
/// of it is lost from the run's output.
@MainActor
private enum StandardError {
    static func captured(_ body: @MainActor () async -> Void) async -> String? {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "stderr-\(UUID().uuidString).log", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: file) }
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: file)
        else {
            // Run anyway: a capture that cannot be made must not skip what
            // it was to watch.
            await body()
            return nil
        }
        fflush(stderr)
        let saved = dup(STDERR_FILENO)
        dup2(handle.fileDescriptor, STDERR_FILENO)
        await body()
        fflush(stderr)
        dup2(saved, STDERR_FILENO)
        close(saved)
        try? handle.close()
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        FileHandle.standardError.write(Data(text.utf8))
        return text
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("Every layout draws a plan of any shape")
    @MainActor
    struct PlanShapes {
        @Test(
            "A plan draws whatever its shape, and offers the tidy only when something will move",
            arguments: MainWindowLayout.allCases
        )
        func previews(layout: MainWindowLayout) async {
            let shapes = [
                SmokeFolders.crowded, SmokeFolders.empty, SmokeFolders.nothingMoves,
                SmokeFolders.allUnticked, SmokeFolders.calm, SmokeFolders.sweep, SmokeFolders.shared
            ]
            for preview in shapes {
                let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: preview, suggestions: []))
                let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
                defer { render.close() }
                await staged.settle(render)
                let name = "\(layout) \(preview.folder.displayName)"

                #expect(render.drewSomething, "\(name)")
                let title = staged.viewModel.primaryActionTitle
                #expect(render.isEnabled(title) == staged.viewModel.canTidy, "\(name): \(title)")
                if !staged.viewModel.canTidy, let summary = staged.viewModel.summary {
                    #expect(render.shows(summary), "\(name) should say “\(summary)”")
                }
                staged.finish()
            }
        }

        @Test("A folder not read in full names what was left out of the plan", arguments: MainWindowLayout.allCases)
        func unreadable(layout: MainWindowLayout) async {
            // Five names, and two: past three the rest become a count.
            for preview in [SmokeFolders.crowded, SmokeFolders.sweep] {
                let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: preview, suggestions: []))
                let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
                defer { render.close() }
                await staged.settle(render)

                for caution in preview.plan.cautions {
                    #expect(render.shows(PreviewView.describe(caution)), "\(layout) \(caution)")
                }
                staged.finish()
            }
        }

        @Test("A suggestion for a file no rule took is offered beside it", arguments: [MainWindowLayout.ledger, .beforeAfter, .classic])
        func unsortedSuggestion(layout: MainWindowLayout) async throws {
            let unsorted = try #require(PreviewSamples.plan.unsorted.last)
            let suggestion = try #require(CategorySuggestion(relativePath: unsorted.relativePath, category: .letter))
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(suggestions: [suggestion]))
            let render = WindowRender(staged.window(layout: layout), size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows(suggestion.reading))
            staged.finish()
        }

        @Test("A tidy that could not be written down offers no undo, and says why", arguments: MainWindowLayout.allCases)
        func unrecordedReceipt(layout: MainWindowLayout) async {
            let plan = SmokeFolders.calm.plan
            let workflow = SmokeWorkflow(
                preview: SmokeFolders.calm,
                receipt: SmokeFolders.receipt(for: plan, isRecorded: false)
            )
            let staged = await StagedWindow(.done, workflow: workflow)
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("could not be written to the history"))
            #expect(render.find("Undo") == nil)
            #expect(render.find("New Sort") != nil)
            staged.finish()
        }

        @Test("A receipt counts the files that could not move, however many", arguments: MainWindowLayout.allCases)
        func manyFailures(layout: MainWindowLayout) async {
            let preview = SmokeFolders.crowded
            let workflow = SmokeWorkflow(preview: preview, receipt: SmokeFolders.receipt(for: preview.plan, failing: 150))
            let staged = await StagedWindow(.done, workflow: workflow)
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("150"))
            #expect(render.shows("\(workflow.receipt.movedCount)"))
            staged.finish()
        }

        /// Every move failed: the folder is as it was, so it is not "tidy",
        /// and there is nothing to undo — which every layout used to offer.
        @Test("A tidy in which nothing moved says so, lists every file that failed, and offers no undo", arguments: MainWindowLayout.allCases)
        func everythingFailed(layout: MainWindowLayout) async {
            let plan = SmokeFolders.calm.plan
            let receipt = SmokeFolders.receipt(for: plan, failing: plan.movingCount)
            #expect(receipt.movedCount == 0)
            let staged = await StagedWindow(.done, workflow: SmokeWorkflow(preview: SmokeFolders.calm, receipt: receipt))
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            let failed = layout == .beforeAfter ? "\(plan.movingCount) couldn’t move" : "Skipped: \(plan.movingCount) files"
            #expect(render.drewSomething)
            #expect(render.shows(failed), "\(layout)")
            #expect(render.shows("Nothing could be moved"), "\(layout)")
            #expect(!render.shows("is sorted"), "\(layout)")
            #expect(render.find("Undo") == nil, "\(layout)")
            #expect(render.find("New Sort") != nil, "\(layout)")
            staged.finish()
        }

        /// The receipt's folders are relative to the folder filed into. Only
        /// the Workbench named it, and only after its own Tidy button had
        /// noted it: after a switch of layout it said "Where they went".
        @Test("A receipt names the folder the tidy filed into, in every layout", arguments: MainWindowLayout.allCases)
        func namesTheDestination(layout: MainWindowLayout) async {
            #expect(PreviewSamples.preview.destinationFolderName == "Sorted")
            let staged = await StagedWindow(.done)
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("Now in “Sorted”"), "\(layout)")
            staged.finish()
        }

        /// The files that failed sat in an unbounded list above the table of
        /// moves, and 150 of them pushed the table out of the window.
        @Test("The Workbench's receipt keeps its table of moves under a long list of failures")
        func workbenchTableUnderFailures() async throws {
            let preview = SmokeFolders.crowded
            let failing = 150
            let workflow = SmokeWorkflow(preview: preview, receipt: SmokeFolders.receipt(for: preview.plan, failing: failing))
            let staged = await StagedWindow(.done, workflow: workflow)
            let moved = try #require(staged.viewModel.tidiedPlan?.movingEntries.dropFirst(failing).first)
            let render = WindowRender(staged.window(layout: .workbench), size: MainWindowLayout.workbench.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows(moved.candidate.name))
            // Room for several rows of it, in a window of the size the layout
            // was designed at.
            #expect(render.visibleHeight(ofIdentifier: "workbench.moves") >= 150, "\(render.visibleHeight(ofIdentifier: "workbench.moves"))")
            staged.finish()
        }

        /// Bounded by a scroll view, which takes all the width it is
        /// offered, the list sat against the window's edge under a centred
        /// heading.
        @Test("Classic's receipt opens its list of failures centred under the heading, as wide as it was")
        func classicFailuresCentred() async throws {
            let preview = SmokeFolders.crowded
            let workflow = SmokeWorkflow(preview: preview, receipt: SmokeFolders.receipt(for: preview.plan, failing: 3))
            let staged = await StagedWindow(.done, workflow: workflow)
            let size = MainWindowLayout.classic.idealSize
            let render = WindowRender(staged.window(layout: .classic), size: size)
            defer { render.close() }
            await staged.settle(render)

            try #require(render.press(containing: "Skipped: 3 files"))
            let line = try #require(render.frame(ofElementSaying: "It is in use by another app"))

            let column = (size.width - 380) / 2
            #expect(line.minX - render.window.frame.minX >= column - 1, "\(line.minX - render.window.frame.minX)")
            #expect(line.maxX - render.window.frame.minX <= size.width - column + 1)
            staged.finish()
        }

        @Test("An undo that brought nothing back says so", arguments: MainWindowLayout.allCases)
        func nothingRestored(layout: MainWindowLayout) async {
            let staged = await StagedWindow(.undone, workflow: SmokeWorkflow(undoRestoredCount: 0))
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("0 files"))
            staged.finish()
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The window's buttons do what they say")
    @MainActor
    struct Buttons {
        @Test("Cancel leaves the plan for the drop target", arguments: MainWindowLayout.allCases)
        func cancel(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.preview, in: layout)
            defer { render.close() }

            try #require(render.press("Cancel"))

            #expect(staged.viewModel.isAtDrop)
            staged.finish()
        }

        /// Cancel threw a plan's unticks and settled clashes away unasked, and
        /// Esc, which is its key, did so from three of the layouts.
        @Test("Cancel on a plan with a file unticked asks first, and the plan stays until answered", arguments: MainWindowLayout.allCases)
        func cancelAsksWhenThereAreChoices(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.preview, in: layout)
            defer { render.close() }
            let entry = try #require(staged.viewModel.plan?.movingEntries.first)
            staged.viewModel.setSelected(false, entryID: entry.id)
            render.settle()

            try #require(render.press("Cancel"), "\(layout)")

            #expect(staged.viewModel.isConfirmingCancel, "\(layout)")
            #expect(staged.viewModel.plan != nil, "\(layout)")
            staged.viewModel.keepPlan()
            #expect(staged.viewModel.plan?.allEntries.first { $0.id == entry.id }?.isSelected == false, "\(layout)")

            try #require(render.press("Cancel"), "\(layout)")
            staged.viewModel.discardPlan()
            render.settle()
            #expect(staged.viewModel.isAtDrop, "\(layout)")
            staged.finish()
        }

        /// A read of a big folder, or of the wrong one, could not be stopped
        /// in any layout: the only way out was to wait for the plan.
        @Test("Cancel stops a read and goes back to the drop target", arguments: MainWindowLayout.allCases)
        func cancelScanning(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.scanning, in: layout)
            defer { render.close() }

            try #require(render.press("Cancel"), "\(layout)")

            #expect(staged.viewModel.isAtDrop, "\(layout)")
            #expect(render.shows("Drop a folder to sort", inRows: false), "\(layout)")
            staged.finish()
        }

        @Test("The tidy button tidies, and the receipt follows", arguments: MainWindowLayout.allCases)
        func tidy(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.preview, in: layout)
            defer { render.close() }

            try #require(render.press(staged.viewModel.primaryActionTitle))
            await render.settle(until: { staged.viewModel.isDone })

            #expect(staged.viewModel.isDone)
            #expect(render.shows("\(staged.workflow.receipt.movedCount) files"))
            staged.finish()
        }

        // The Ledger's receipt used to crash as it was left, by any button: its
        // folder lines were read again mid-change, after the receipt had gone.
        @Test("Undo on the receipt puts the files back", arguments: MainWindowLayout.allCases)
        func undo(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.done, in: layout)
            defer { render.close() }

            try #require(render.press("Undo"))
            await render.settle(until: { staged.viewModel.isUndone })

            #expect(staged.viewModel.isUndone)
            #expect(render.shows("\(staged.workflow.undoRestoredCount)"))
            staged.finish()
        }

        @Test("New Tidy goes back to the drop target, from the receipt and after an undo", arguments: MainWindowLayout.allCases)
        func newTidy(layout: MainWindowLayout) async throws {
            for stage in [MainWindowPreview.Stage.done, .undone] {
                let (staged, render) = await open(stage, in: layout)
                defer { render.close() }

                try #require(render.press("New Sort"), "\(layout) \(stage)")

                #expect(staged.viewModel.isAtDrop, "\(layout) \(stage)")
                staged.finish()
            }
        }

        @Test("Tidy Again reads the same folder again", arguments: [MainWindowLayout.ledger, .workbench, .beforeAfter])
        func tidyAgain(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.undone, in: layout)
            defer { render.close() }

            try #require(render.press("Sort Again"))
            await render.settle(until: { staged.viewModel.plan != nil })

            #expect(staged.viewModel.plan != nil)
            staged.finish()
        }

        @Test(
            "Show in Finder says so when the folder can no longer be opened",
            arguments: [MainWindowLayout.ledger, .workbench, .beforeAfter]
        )
        func showInFinder(layout: MainWindowLayout) async throws {
            // The Workbench says it beside its buttons, and at its ideal width
            // there is no room left for it (see the report with these tests).
            let size = layout == .workbench ? CGSize(width: 1_000, height: 560) : layout.idealSize
            for reachable in [true, false] {
                let (staged, render) = await open(.done, in: layout, workflow: SmokeWorkflow(reachable: reachable), size: size)
                defer { render.close() }

                try #require(render.press("Show in Finder"))
                await render.settle(until: { reachable ? staged.workflow.reveals == 1 : render.shows("can no longer be opened") })

                #expect(staged.workflow.reveals == 1)
                #expect(render.shows("can no longer be opened") == !reachable, "\(layout) reachable: \(reachable)")
                staged.finish()
            }
        }

        @Test("A recent folder opens from the drop target", arguments: MainWindowLayout.allCases)
        func recentFolder(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.drop, in: layout)
            defer { render.close() }

            try #require(render.press("Desktop"))
            await render.settle(until: { staged.viewModel.plan != nil })

            #expect(staged.workflow.recentOpens == 1)
            #expect(staged.viewModel.plan != nil)
            staged.finish()
        }

        @Test(
            "Choose Another Folder on a refusal goes back to the drop target",
            arguments: [MainWindowLayout.ledger, .beforeAfter, .classic]
        )
        func chooseAnotherFolder(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.failure, in: layout)
            defer { render.close() }

            try #require(render.press("Choose Another Folder"))

            #expect(staged.viewModel.isAtDrop)
            staged.finish()
        }

        @Test("A notice about the plan clears when it is dismissed", arguments: MainWindowLayout.allCases)
        func notice(layout: MainWindowLayout) async throws {
            let workflow = SmokeWorkflow()
            let staged = await StagedWindow(.drop, workflow: workflow)
            let second = URL(filePath: "/Users/smoke/Second", directoryHint: .isDirectory)
            await staged.viewModel.open(urls: [workflow.preview.folder.url, second], origin: .drop)
            let notice = try #require(staged.viewModel.notice)
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)
            #expect(render.shows(notice))

            // The Ledger's banner has a close button; the rest are buttons whole.
            try #require(layout == .ledger ? render.press("Dismiss") : render.press(containing: notice))

            #expect(staged.viewModel.notice == nil)
            #expect(!render.shows(notice))
            staged.finish()
        }

        @Test("A suggestion is taken up, or turned down, from the plan", arguments: MainWindowLayout.allCases)
        func suggestions(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.preview, in: layout, size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            let offered = staged.viewModel.suggestions.count
            try #require(offered == 2)

            try #require(render.press(layout == .beforeAfter ? "Move to Finance/Receipts" : "Move There"))
            await render.settle(until: { !staged.viewModel.acceptedSuggestions.isEmpty })
            #expect(staged.viewModel.acceptedSuggestions.count == 1)

            try #require(render.press("No Thanks"))
            #expect(staged.viewModel.suggestions.isEmpty)
            staged.finish()
        }

        @Test("A folder's heading folds it away and back", arguments: [MainWindowLayout.ledger, .beforeAfter, .classic])
        func fold(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.preview, in: layout)
            defer { render.close() }
            let images = try #require(staged.viewModel.plan?.groups.first { $0.title == "Images" })

            try #require(render.press("Hide the files in Images"))
            #expect(!staged.viewModel.isExpanded(groupID: images.id))

            try #require(render.press("Show the files in Images"))
            #expect(staged.viewModel.isExpanded(groupID: images.id))
            staged.finish()
        }

        /// Every folder switched off is one decision per folder, already on its
        /// checkbox: nothing in them is worth a look, so no dated folder opens
        /// by itself to show it.
        @Test("Folders switched off whole open no dated folder and flag nothing")
        func switchedOffFolders() async throws {
            let workflow = SmokeWorkflow(preview: SmokeFolders.allUnticked, suggestions: [])
            let (staged, render) = await open(.preview, in: .beforeAfter, workflow: workflow, size: CGSize(width: 1_000, height: 1_600))
            defer { render.close() }

            #expect(render.find("Show the files in 2026-09") != nil)
            #expect(render.find("Hide the files in 2026-09") == nil)
            staged.finish()
        }

        @Test("Show All unfolds a folder's quiet files, and Show Fewer folds them", arguments: [MainWindowLayout.ledger, .beforeAfter])
        func showAll(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.preview, in: layout, size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            let showAll = try #require(render.firstLabel(startingWith: "Show All"))

            try #require(render.press(showAll))
            #expect(render.shows("Show Fewer"))

            try #require(render.press(containing: "Show Fewer"))
            #expect(render.find(showAll) != nil)
            staged.finish()
        }

        @Test("The Ledger's files no rule took unfold under Show All, and fold again")
        func unsortedShowAll() async throws {
            let (staged, render) = await open(.preview, in: .ledger, size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            let unsorted = try #require(staged.viewModel.plan?.unsorted)
            let last = try #require(unsorted.last)
            #expect(!render.shows(last.name))

            try #require(render.press("Show All \(unsorted.count) in Unsorted"))
            #expect(render.shows(last.name))

            try #require(render.press("Show Fewer in Unsorted"))
            // The rows fold away with an animation, and are there until it ends.
            await render.settle(until: { !render.shows(last.name) })
            #expect(!render.shows(last.name))
            staged.finish()
        }

        @Test("A dated folder in the After tree folds, and says what folded away needs a look")
        func periodFold() async throws {
            let workflow = SmokeWorkflow(preview: SmokeFolders.septemberUnticked, suggestions: [])
            let (staged, render) = await open(.preview, in: .beforeAfter, workflow: workflow, size: CGSize(width: 1_000, height: 1_600))
            defer { render.close() }
            #expect(!render.shows("worth a look"))

            try #require(render.press("Hide the files in 2026-09"))
            #expect(render.shows("7 worth a look"))

            try #require(render.press("Show the files in 2026-09"))
            #expect(!render.shows("worth a look"))
            staged.finish()
        }

        @Test("A receipt's failures open to the files and reasons", arguments: [MainWindowLayout.ledger, .classic])
        func failureDetail(layout: MainWindowLayout) async throws {
            let (staged, render) = await open(.done, in: layout)
            defer { render.close() }
            let failure = try #require(staged.workflow.receipt.failures.first)
            let wasShown = render.shows(failure.reason)

            try #require(render.press(containing: "2 files"))

            #expect(render.shows(failure.reason) == !wasShown)
            staged.finish()
        }

        /// The window in one state and layout, drawn.
        private func open(
            _ stage: MainWindowPreview.Stage,
            in layout: MainWindowLayout,
            workflow: SmokeWorkflow? = nil,
            size: CGSize? = nil
        ) async -> (StagedWindow, WindowRender) {
            let staged = await StagedWindow(stage, workflow: workflow)
            let render = WindowRender(staged.window(layout: layout), size: size ?? layout.idealSize)
            await staged.settle(render)
            return (staged, render)
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The window goes from state to state without coming apart")
    @MainActor
    struct Transitions {
        @Test("A folder is read, planned, tidied, undone and started over, live", arguments: MainWindowLayout.allCases)
        func lifecycle(layout: MainWindowLayout) async throws {
            let opening = SmokeGate()
            let tidying = SmokeGate()
            let workflow = SmokeWorkflow(openGate: opening, tidyGate: tidying)
            let staged = await StagedWindow(.drop, workflow: workflow)
            let viewModel = staged.viewModel
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)
            let folder = workflow.preview.folder

            let reading = Task { await viewModel.open(url: folder.url, origin: .fileImporter) }
            await render.settle(until: { if case .scanning = viewModel.state { true } else { false } })
            #expect(render.shows(folder.displayName, inRows: false), "\(layout) reading")

            opening.open()
            await reading.value
            await render.settle(until: { !viewModel.isReadingFiles })
            let tidy = viewModel.primaryActionTitle
            #expect(render.shows(tidy, inRows: false), "\(layout) plan")

            let moving = Task { await viewModel.tidy() }
            await render.settle(until: { if case .tidying = viewModel.state { true } else { false } })
            #expect(render.shows(folder.displayName, inRows: false), "\(layout) tidying")

            tidying.open()
            await moving.value
            render.settle()
            #expect(render.shows("\(workflow.receipt.movedCount) files", inRows: false), "\(layout) receipt")

            await viewModel.undo()
            render.settle()
            #expect(render.shows("\(workflow.undoRestoredCount)", inRows: false), "\(layout) undone")

            await viewModel.tidyAgain()
            render.settle()
            #expect(render.shows(tidy, inRows: false), "\(layout) plan again")

            viewModel.startOver()
            render.settle()
            #expect(render.shows("Drop a folder to sort", inRows: false), "\(layout) drop")
            staged.finish()
        }

        @Test("A refusal gives way to the drop target when the person starts over", arguments: MainWindowLayout.allCases)
        func refusalAndBack(layout: MainWindowLayout) async {
            let error = TidyError.folderRefused(.libraryFolder)
            let staged = await StagedWindow(.drop, workflow: SmokeWorkflow(openFailure: error))
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            await staged.viewModel.open(url: staged.workflow.preview.folder.url, origin: .drop)
            render.settle()
            #expect(render.shows(FailureMessage.text(for: error), inRows: false))

            staged.viewModel.startOver()
            render.settle()
            #expect(render.shows("Drop a folder to sort", inRows: false))
            #expect(!render.shows(FailureMessage.text(for: error), inRows: false))
            staged.finish()
        }

        @Test("The plan on screen can be replaced by a bigger one, an empty one and a smaller one", arguments: MainWindowLayout.allCases)
        func replans(layout: MainWindowLayout) async throws {
            let folder = PreviewSamples.folder
            let shapes = [SmokeFolders.crowded, SmokeFolders.empty, SmokeFolders.calm].map {
                SmokeFolders.preview("Replanned", $0.plan, folder: folder)
            }
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(replans: shapes))
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            for shape in shapes {
                await staged.viewModel.planInputsChanged()
                render.settle()

                #expect(staged.viewModel.plan?.candidateCount == shape.plan.candidateCount, "\(layout)")
                #expect(render.shows(staged.viewModel.primaryActionTitle, inRows: false), "\(layout) \(shape.plan.candidateCount) files")
            }
            staged.finish()
        }

        @Test("A folder unfolded to all its files survives a re-plan that shrinks it", arguments: [MainWindowLayout.ledger, .beforeAfter])
        func unfoldedThenShrunk(layout: MainWindowLayout) async throws {
            let calm = SmokeFolders.preview("Replanned", SmokeFolders.calm.plan, folder: PreviewSamples.folder)
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(replans: [calm]))
            let render = WindowRender(staged.window(layout: layout), size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            await staged.settle(render)
            try #require(render.press(containing: "Show All 48"))
            #expect(render.shows("IMG_4445.HEIC"))

            await staged.viewModel.planInputsChanged()
            await render.settle(until: { !render.shows("IMG_4445.HEIC") })

            #expect(render.shows("b.png"))
            #expect(!render.shows("IMG_4445.HEIC"))
            staged.finish()
        }

        /// Before & After kept what it had lit up and unfolded in its own
        /// state, which went with it when another layout was picked.
        @Test("Before & After's unfolded folders survive a switch to another layout and back")
        func beforeAfterRemembersAcrossLayouts() async throws {
            let staged = await StagedWindow(.preview)
            let defaults = try #require(UserDefaults(suiteName: "TidyUI.smoke.memory"))
            defaults.set(MainWindowLayout.beforeAfter.rawValue, forKey: MainWindowLayout.storageKey)
            let window = MainWindowView(viewModel: staged.viewModel, historyViewModel: staged.history)
                .defaultAppStorage(defaults)
            let render = WindowRender(window, size: CGSize(width: 1_000, height: 1_600))
            defer { render.close() }
            await staged.settle(render)

            try #require(render.press("Show All 48"))
            #expect(render.shows("Show Fewer"))

            defaults.set(MainWindowLayout.ledger.rawValue, forKey: MainWindowLayout.storageKey)
            await render.settle(until: { render.shows("Show All 48 in Images") })
            defaults.set(MainWindowLayout.beforeAfter.rawValue, forKey: MainWindowLayout.storageKey)
            await render.settle(until: { render.shows("After sorting") })

            #expect(render.shows("Show Fewer"))

            // Another plan starts afresh.
            staged.viewModel.startOver()
            render.settle()
            await staged.viewModel.open(url: staged.workflow.preview.folder.url, origin: .fileImporter)
            await render.settle(until: { render.shows("After sorting") })
            #expect(!render.shows("Show Fewer"))
            staged.finish()
        }

        /// A tidy the last gate turns back returns to the plan the user
        /// approved, and what they had unfolded there has to come back too.
        @Test("A tidy turned back by the gate finds Before & After as it was left")
        func gateBounceKeepsTheLayoutsState() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(tidyFailure: TidyAccessError.unlockRequired))
            let defaults = try #require(UserDefaults(suiteName: "TidyUI.smoke.bounce"))
            defaults.set(MainWindowLayout.beforeAfter.rawValue, forKey: MainWindowLayout.storageKey)
            let window = MainWindowView(viewModel: staged.viewModel, historyViewModel: staged.history)
                .defaultAppStorage(defaults)
            let render = WindowRender(window, size: CGSize(width: 1_000, height: 1_600))
            defer { render.close() }
            await staged.settle(render)
            try #require(render.press("Show All 48"))

            await staged.viewModel.tidy()
            staged.viewModel.dismissUnlock()
            await render.settle(until: { render.sheet == nil })

            #expect(staged.viewModel.plan != nil)
            #expect(render.shows("Show Fewer"))
            staged.finish()
        }

        /// The fallback was worked out afresh on every drawing, so the detail
        /// moved with the plan under the reader's eyes.
        @Test("The Workbench stays on the folder it fell back to when a file comes to need a look")
        func workbenchFallbackHolds() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: SmokeFolders.calm, suggestions: []))
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }
            let first = try #require(staged.viewModel.plan?.groups.first { $0.entries.count > 1 })
            try #require(staged.viewModel.plan?.groups.first?.id == first.id)
            #expect(!render.shows("Where Sortbot made a choice for you"))

            // One file of the folder on screen unticked: it now needs a look,
            // and a plan opened now would start on the queue.
            staged.viewModel.setSelected(false, entryID: first.entries[1].id)
            render.settle()

            #expect(staged.viewModel.planDigest?.needsALookCount == 1)
            #expect(!render.shows("Where Sortbot made a choice for you"))
            #expect(render.shows("Move 1 of \(first.entries.count)"))
            staged.finish()
        }

        @Test("A Workbench folder that a re-plan takes away gives way to where the new plan opens")
        func workbenchSelectionVanishes() async throws {
            let folder = PreviewSamples.folder
            let calm = SmokeFolders.preview("Replanned", SmokeFolders.calm.plan, folder: folder)
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(replans: [calm]))
            let installers = try #require(staged.viewModel.plan?.groups.first { $0.title == "Installers" })
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .group(installers.id)),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }
            #expect(render.shows("Move 10 of 10 to Sorted/Installers"))

            await staged.viewModel.planInputsChanged()
            render.settle()

            let digest = try #require(staged.viewModel.planDigest)
            #expect(!render.shows("Installers"))
            #expect(render.shows(WorkbenchOutline(digest: digest).destinations[0].title))
            staged.finish()
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("After the plan: what the window still has to say")
    @MainActor
    struct AfterThePlan {
        /// A folder dropped while files move is refused, and the notice says
        /// so — but only the plan drew notices, so it was never seen: the
        /// tidy ran on, and the receipt replaced the screen.
        @Test("A folder refused during a tidy is said while it runs, on the receipt and after an undo", arguments: MainWindowLayout.allCases)
        func noticeOutlivesThePlan(layout: MainWindowLayout) async throws {
            let tidying = SmokeGate()
            let workflow = SmokeWorkflow(tidyGate: tidying)
            let staged = await StagedWindow(.preview, workflow: workflow)
            let viewModel = staged.viewModel
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            let moving = Task { await viewModel.tidy() }
            await render.settle(until: { if case .tidying = viewModel.state { true } else { false } })
            await viewModel.open(url: URL(filePath: "/Users/smoke/Elsewhere", directoryHint: .isDirectory), origin: .drop)
            let notice = try #require(viewModel.notice)
            render.settle()
            #expect(render.shows(notice, inRows: false), "\(layout) tidying")

            tidying.open()
            await moving.value
            render.settle()
            #expect(render.shows(notice, inRows: false), "\(layout) receipt")

            await viewModel.undo()
            render.settle()
            #expect(render.shows(notice, inRows: false), "\(layout) undone")

            // The Ledger's banner has a close button; the rest are buttons whole.
            try #require(layout == .ledger ? render.press("Dismiss") : render.press(containing: notice))
            #expect(viewModel.notice == nil)
            staged.finish()
        }

        @Test("A receipt whose tidy History has put back says so, and offers no Undo", arguments: MainWindowLayout.allCases)
        func undoneFromHistory(layout: MainWindowLayout) async {
            let receipt = PreviewSamples.receipt
            var record = TidyRecord(
                id: receipt.recordID,
                performedAt: PreviewSamples.now,
                sourceFolderID: PreviewSamples.folder.id,
                destinationFolderID: PreviewSamples.folder.id,
                sourceFolderName: PreviewSamples.folder.displayName,
                entries: [TidyRecordEntry(sourceRelativePath: "a.pdf", destinationRelativePath: "Documents/a.pdf", strategy: .move)],
                appVersion: "1.0"
            )
            record.markUndone(by: [FileOperation(sourceRelativePath: "Documents/a.pdf", destinationRelativePath: "a.pdf", resolution: .skip)])
            let staged = await StagedWindow(.done, workflow: SmokeWorkflow(receipt: receipt, records: [record]))
            await staged.viewModel.historyDidChange()
            #expect(staged.viewModel.lastTidyWasUndoneElsewhere)
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("This sort was undone from History"), "\(layout)")
            #expect(render.find("Undo") == nil, "\(layout)")
            #expect(!render.shows("Reversible any time from History."), "\(layout)")
            staged.finish()
        }

        /// Before & After drew every file back, and every folder the tidy made
        /// as removed, whatever the undo had managed.
        @Test("A partial undo is drawn as far as it went, in every layout", arguments: MainWindowLayout.allCases)
        func partialUndo(layout: MainWindowLayout) async {
            let stayed = MoveFailure(
                operation: FileOperation(
                    sourceRelativePath: "Images/IMG_4401.HEIC",
                    destinationRelativePath: "IMG_4401.HEIC",
                    resolution: .keepBoth
                ),
                reason: "It is in use by another app"
            )
            let workflow = SmokeWorkflow(undoRestoredCount: 120, undoFailures: [stayed])
            let staged = await StagedWindow(.undone, workflow: workflow)
            let render = WindowRender(staged.window(layout: layout), size: CGSize(width: 1_000, height: 900))
            defer { render.close() }
            await staged.settle(render)

            #expect(render.shows("Restored 120 of 121 files"), "\(layout)")
            #expect(render.shows("IMG_4401.HEIC"), "\(layout)")
            #expect(!render.shows("back to how it was"), "\(layout)")
            switch layout {
            case .beforeAfter:
                #expect(render.shows("1 couldn’t be put back"))
                #expect(render.shows("1 still here"))
                #expect(render.shows("Partly undone"))
                #expect(render.shows("Folders still holding a file"))
                #expect(!render.shows("The folders this sort made were removed"))
            case .workbench:
                #expect(render.shows("Partly undone"))
                #expect(render.shows("History shows this sort as partly undone."))
            case .ledger, .classic:
                break
            }
            staged.finish()
        }

        /// The window cannot leave the receipt while an undo moves files, and
        /// the buttons that would leave it said otherwise.
        @Test("While an undo runs, New Tidy waits", arguments: MainWindowLayout.allCases)
        func newTidyWaitsForTheUndo(layout: MainWindowLayout) async {
            let undoing = SmokeGate()
            let staged = await StagedWindow(.done, workflow: SmokeWorkflow(undoGate: undoing))
            let viewModel = staged.viewModel
            let render = WindowRender(staged.window(layout: layout), size: layout.idealSize)
            defer { render.close() }
            await staged.settle(render)
            #expect(render.isEnabled("New Sort") == true, "\(layout) before")

            let putting = Task { await viewModel.undo() }
            await render.settle(until: { viewModel.isUndoing })
            #expect(render.isEnabled("New Sort") == false, "\(layout) during")

            undoing.open()
            await putting.value
            render.settle()
            #expect(render.isEnabled("New Sort") == true, "\(layout) after")
            staged.finish()
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The layouts can be read and worked without a pointer")
    @MainActor
    struct Accessibility {
        /// Only Unsorted and Skipped were headings: the name of each folder of
        /// the plan was a checkbox's label, and a rotor of headings found none.
        @Test("Each Ledger folder is a heading, beside its checkbox")
        func ledgerHeadings() async throws {
            let staged = await StagedWindow(.preview)
            let render = WindowRender(staged.window(layout: .ledger), size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            await staged.settle(render)
            let groups = try #require(staged.viewModel.plan?.groups)

            for group in groups {
                #expect(render.find(group.title, role: "AXHeading") != nil, "\(group.title)")
                #expect(render.find(group.title, role: "AXCheckBox") != nil, "\(group.title)")
            }
            staged.finish()
        }

        @Test("A Ledger fold says whether it is open, and Show All names its folder")
        func ledgerFoldsSayTheirState() async throws {
            let staged = await StagedWindow(.preview)
            let render = WindowRender(staged.window(layout: .ledger), size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            await staged.settle(render)
            #expect(render.value(of: "Hide the files in Images") == "Expanded")

            try #require(render.press("Show All 48 in Images"))
            #expect(render.find("Show Fewer in Images") != nil)

            try #require(render.press("Hide the files in Images"))
            #expect(render.value(of: "Show the files in Images") == "Collapsed")
            staged.finish()
        }

        /// The highlight was a tap and a hover on the row: nothing the
        /// keyboard or VoiceOver could reach.
        @Test("A folder in the After tree lights up from its name, as a button")
        func beforeAfterHighlight() async throws {
            let staged = await StagedWindow(.preview)
            let render = WindowRender(staged.window(layout: .beforeAfter), size: CGSize(width: 1_000, height: 1_600))
            defer { render.close() }
            await staged.settle(render)
            let name = try #require(render.find("Images", role: "AXButton"))
            #expect(!render.isSelected(name))

            try #require(render.press(element: name))

            let chosen = try #require(render.find("Images", role: "AXButton"))
            #expect(render.isSelected(chosen))
            staged.finish()
        }

        @Test("The classic window's clash menu says what the choice is about")
        func classicClashMenu() async throws {
            let staged = await StagedWindow(.preview)
            let render = WindowRender(staged.window(layout: .classic), size: CGSize(width: 1_000, height: 2_400))
            defer { render.close() }
            await staged.settle(render)

            try await knownOnMacOS27("macOS 27: the clash menu's title is not found in the accessibility tree") {
                #expect(render.find("Name taken: Replace") != nil)
                #expect(render.find("Name taken: Keep Both") != nil)
            }
            staged.finish()
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The window's sheets")
    @MainActor
    struct Sheets {
        @Test("A tidy the free ones no longer cover puts the unlock over the plan, and Not Now puts it away")
        func unlockSheet() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(access: .exhausted))
            let render = WindowRender(staged.window(layout: .ledger), size: MainWindowLayout.ledger.idealSize)
            defer { render.close() }
            await staged.settle(render)
            #expect(staged.viewModel.primaryActionTitle == "Unlock to Sort")

            try #require(render.press("Unlock to Sort"))
            await render.settle(until: { render.sheet != nil })
            let sheet = try #require(render.sheet)
            #expect(render.shows("Unlock Sortbot", in: sheet))
            #expect(staged.viewModel.plan != nil)

            try #require(render.press("Not Now", in: sheet))
            await render.settle(until: { render.sheet == nil })

            #expect(!staged.viewModel.isShowingUnlock)
            #expect(render.sheet == nil)
            #expect(staged.workflow.executions == 0)
            staged.finish()
        }

        @Test("A rule made from the plan is edited in a sheet over it, and Cancel puts it away")
        func ruleEditorSheet() async throws {
            let staged = await StagedWindow(.preview)
            let render = WindowRender(staged.window(layout: .classic), size: MainWindowLayout.classic.idealSize)
            defer { render.close() }
            await staged.settle(render)

            staged.viewModel.ruleEditor = RuleEditorViewModel(
                seed: RuleSeed(drafts: [RuleConditionDraft(kind: .nameBeginsWith, text: "Invoice-")], description: "", checksFirst: false),
                store: RecordingSettingsStore(),
                folderID: staged.workflow.preview.folder.id,
                folderName: staged.workflow.preview.folder.displayName
            )
            await render.settle(until: { render.sheet != nil })
            let sheet = try #require(render.sheet)

            try #require(render.press("Cancel", in: sheet))
            await render.settle(until: { render.sheet == nil })

            #expect(staged.viewModel.ruleEditor == nil)
            staged.finish()
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    /// The items of the plan's context menus, drawn outside a menu: a menu
    /// opened in a test would hold the main thread until it closed.
    @Suite("The plan's menu items open the rules they name")
    @MainActor
    struct MenuItems {
        @Test("Edit Rule… opens the one rule that filled a folder, in the folder on screen")
        func editOneRule() async throws {
            let staged = await StagedWindow(.preview)
            let group = try #require(staged.viewModel.plan?.groups.first { $0.title == "Images" })
            let navigator = SettingsNavigator()
            let render = WindowRender(
                VStack { RuleEditMenuItems(group: group, viewModel: staged.viewModel) }.environment(navigator),
                size: CGSize(width: 400, height: 120)
            )
            defer { render.close() }

            try #require(render.press("Edit Rule…"))

            #expect(navigator.tab == .rules)
            #expect(navigator.takePendingRule() == .init(id: group.ruleID, folder: staged.workflow.preview.folder.id))
            staged.finish()
        }

        @Test("A folder two rules filled offers each by name")
        func editEitherRule() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: SmokeFolders.shared, suggestions: []))
            let group = try #require(staged.viewModel.plan?.groups.first)
            try #require(group.rules.count == 2)
            let navigator = SettingsNavigator()
            let render = WindowRender(
                VStack { RuleEditMenuItems(group: group, viewModel: staged.viewModel) }.environment(navigator),
                size: CGSize(width: 400, height: 120)
            )
            defer { render.close() }
            #expect(render.find("Edit Rule…") == nil)

            try #require(render.press("Edit Rule “Receipts”…"))

            #expect(navigator.takePendingRule()?.id == RuleID("custom.receipts"))
            staged.finish()
        }

        @Test("Without the settings to open, a folder offers no Edit Rule")
        func noNavigator() async throws {
            let staged = await StagedWindow(.preview)
            let group = try #require(staged.viewModel.plan?.groups.first)
            let render = WindowRender(
                VStack { RuleEditMenuItems(group: group, viewModel: staged.viewModel) },
                size: CGSize(width: 400, height: 120)
            )
            defer { render.close() }

            #expect(render.find("Edit Rule…") == nil)
            staged.finish()
        }

        @Test("Create Rule… from one file, or from every file picked, opens the editor on them")
        func createRule() async throws {
            let staged = await StagedWindow(.preview)
            let viewModel = staged.viewModel
            let names = ["logo.png", "report.pdf"]
            let render = WindowRender(
                VStack { CreateRuleMenuItem(viewModel: viewModel, path: names[0]) },
                size: CGSize(width: 400, height: 120)
            )
            defer { render.close() }
            // No way to make a rule, no item.
            #expect(render.firstLabel(startingWith: "Create Rule") == nil)

            let seeds = Calls<RuleSeed>()
            viewModel.ruleEditorFactory = { seed, folder, _ in
                seeds.values.append(seed)
                return RuleEditorViewModel(
                    seed: seed,
                    store: RecordingSettingsStore(),
                    folderID: folder.id,
                    folderName: folder.displayName
                )
            }
            render.settle()
            try #require(render.press("Create Rule from “logo.png”…"))
            await render.settle(until: { viewModel.ruleEditor != nil })
            #expect(seeds.values.last?.files.map(\.name) == ["logo.png"])

            // The item is made with the row, so a row made after the picks.
            viewModel.ruleEditor = nil
            viewModel.pick(names[0], .alone)
            viewModel.pick(names[1], .toggle)
            let picked = WindowRender(
                VStack { CreateRuleMenuItem(viewModel: viewModel, path: names[0]) },
                size: CGSize(width: 400, height: 120)
            )
            defer { picked.close() }
            try #require(picked.press("Create Rule from These Files…"))
            await picked.settle(until: { viewModel.ruleEditor != nil })

            #expect(Set(seeds.values.last?.files.map(\.name) ?? []) == Set(names))
            staged.finish()
        }
    }
}

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("Main window layouts — each with a name and a symbol of its own")
    struct LayoutNames {
        @Test("No two layouts share a name or a symbol, and none is blank")
        func distinct() {
            let layouts = MainWindowLayout.allCases
            #expect(Set(layouts.map(\.title)).count == layouts.count)
            #expect(Set(layouts.map(\.systemImage)).count == layouts.count)
            #expect(layouts.allSatisfy { !$0.title.isEmpty && $0.id == $0.rawValue })
            #expect(MainWindowLayout.default == .ledger)
        }
    }
}

// MARK: - Workbench

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The Workbench shows each part of the plan")
    @MainActor
    struct Workbench {
        @Test("Each part of the plan shows under its own heading, in light and dark")
        func selections() async throws {
            let staged = await StagedWindow(.preview)
            let groups = try #require(staged.viewModel.plan?.groups)
            var selections: [(WorkbenchSelection, String)] = [
                (.needsALook, "Where Sortbot made a choice for you"),
                (.unsorted, "No rule matched these, so they stay where they are."),
                (.skipped, "Left where they are on purpose.")
            ]
            selections += groups.map { (.group($0.id), $0.title) }

            for (index, (selection, heading)) in selections.enumerated() {
                // Dark for the three kinds of list; every folder's table in light.
                for scheme in index < 3 ? [ColorScheme.light, .dark] : [.light] {
                    let render = WindowRender(
                        WorkbenchWindowContent(viewModel: staged.viewModel, selection: selection),
                        size: MainWindowLayout.workbench.idealSize,
                        scheme: scheme,
                        isSnapshot: scheme == .dark
                    )
                    defer { render.close() }

                    #expect(render.shows(heading), "\(selection) \(scheme) should say “\(heading)”")
                    // A caution is above every part of the plan, not only the queue.
                    #expect(render.shows("Sortbot.xcodeproj"), "\(selection) \(scheme)")
                }
            }
            staged.finish()
        }

        @Test("A folder the plan no longer has shows the review queue instead of a blank pane")
        func vanishedSelection() async {
            let staged = await StagedWindow(.preview)
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .group(RuleID("gone"))),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            #expect(render.shows("Where Sortbot made a choice for you"))
            staged.finish()
        }

        @Test("A plan with nothing to decide says so, and still offers the queue")
        func nothingNeedsALook() async {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: SmokeFolders.calm, suggestions: []))
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .needsALook),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            #expect(render.shows("Nothing needs a look"))
            staged.finish()
        }

        @Test("While the files are still being read, the queue says it is looking", arguments: [true, false])
        func stillLooking(isCalm: Bool) async {
            let workflow = SmokeWorkflow(preview: isCalm ? SmokeFolders.calm : PreviewSamples.preview, stall: .suggesting)
            let staged = await StagedWindow(.preview, workflow: workflow)
            #expect(staged.viewModel.isReadingFiles)
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .needsALook),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            #expect(render.shows("Looking for anything worth suggesting…"))
            staged.finish()
        }

        @Test("A suggestion for a file no rule took is offered beside it")
        func unsortedSuggestion() async throws {
            let unsorted = try #require(PreviewSamples.plan.unsorted.first)
            let suggestion = try #require(CategorySuggestion(relativePath: unsorted.relativePath, category: .manual))
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(suggestions: [suggestion]))
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .unsorted),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            #expect(render.shows(suggestion.reading))
            try #require(render.press("Move There"))
            await render.settle(until: { staged.viewModel.acceptedSuggestions[unsorted.relativePath] != nil })
            #expect(staged.viewModel.acceptedSuggestions[unsorted.relativePath] == suggestion.destination)
            staged.finish()
        }

        @Test("A folder held over the plan says what letting go will do")
        func draggingOverThePlan() async {
            let staged = await StagedWindow(.preview)
            staged.viewModel.setDropTargeted(true)
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            #expect(render.shows("Release to see the plan"))
            #expect(render.shows(staged.viewModel.primaryActionTitle))
            staged.finish()
        }

        @Test("Folders that share no parent are counted, not placed")
        func sweep() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: SmokeFolders.sweep, suggestions: []))
            let group = try #require(staged.viewModel.plan?.groups.first)
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .group(group.id)),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            #expect(render.shows("Move 3 of 3 into 3 folders"))
            #expect(render.shows("2026-03/loose 1.txt"))
            staged.finish()
        }

        @Test("Each file left alone says why")
        func skippedReasons() async {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: SmokeFolders.nothingMoves, suggestions: []))
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .skipped),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            for reason in SkipReason.allCases {
                #expect(render.shows(SkipWording.phrase(reason)), "\(reason)")
            }
            staged.finish()
        }

        @Test("A suggestion squeezed to its symbol beside a clash or a download still says its words to VoiceOver")
        func squeezedSuggestions() async throws {
            let clash = try #require(PreviewSamples.plan.allEntries.first { $0.conflict != nil })
            let cloud = try #require(PreviewSamples.plan.allEntries.first { $0.candidate.cloudStatus != .local })
            let suggestions = [clash, cloud].compactMap { CategorySuggestion(relativePath: $0.id, category: .report) }
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(suggestions: suggestions))
            let groups = try #require(staged.viewModel.plan?.groups)

            for entry in [clash, cloud] {
                let group = try #require(groups.first { $0.entries.contains { $0.id == entry.id } })
                let render = WindowRender(
                    WorkbenchWindowContent(viewModel: staged.viewModel, selection: .group(group.id)),
                    size: CGSize(width: 820, height: 1_600)
                )
                defer { render.close() }

                #expect(render.shows(DocumentCategory.report.reading ?? "?"), "\(entry.id)")
            }
            staged.finish()
        }

        @Test("A file ticked from the queue stays in it, and says it will move")
        func tickedFromTheQueue() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(suggestions: []))
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .needsALook),
                size: CGSize(width: 820, height: 1_200)
            )
            defer { render.close() }
            #expect(render.shows("wallpaper-KEEP.png"))

            try #require(render.press("wallpaper-KEEP.png"))

            #expect(staged.viewModel.plan?.allEntries.first { $0.id == "wallpaper-KEEP.png" }?.isSelected == true)
            #expect(render.shows("wallpaper-KEEP.png"))
            #expect(render.shows("Ticked, so it will move"))
            staged.finish()
        }

        @Test("A folder switched off as a whole puts nothing in the queue")
        func switchedOffFolder() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: SmokeFolders.calm, suggestions: []))
            let group = try #require(staged.viewModel.plan?.groups.first)
            staged.viewModel.setSelected(false, groupID: group.id)
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .needsALook),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }

            #expect(render.shows("Nothing needs a look"))
            for entry in group.entries {
                #expect(!render.shows(entry.candidate.name), "\(entry.id)")
            }
            staged.finish()
        }

        @Test("A folder's box ticks and unticks every file in it")
        func groupToggle() async throws {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(preview: SmokeFolders.calm, suggestions: []))
            let group = try #require(staged.viewModel.plan?.groups.first)
            let render = WindowRender(
                WorkbenchWindowContent(viewModel: staged.viewModel, selection: .group(group.id)),
                size: MainWindowLayout.workbench.idealSize
            )
            defer { render.close() }
            let sentence = "Move \(group.entries.count) of \(group.entries.count) to Images"

            try #require(render.press(sentence))
            #expect(staged.viewModel.plan?.groups.first?.movingEntries.isEmpty == true)

            try #require(render.press("Move 0 of \(group.entries.count) to Images"))
            #expect(staged.viewModel.plan?.groups.first?.movingEntries.count == group.entries.count)
            staged.finish()
        }
    }
}

// MARK: - History

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The history sheet")
    @MainActor
    struct History {
        @Test("With nothing on record, it says there have been no tidies")
        func empty() async {
            let (render, _, _) = await history(SmokeWorkflow(records: []))
            defer { render.close() }

            #expect(render.shows("No sorts yet"))
            #expect(render.find("Clear History…") == nil)
        }

        @Test("A history that could not be read is said, not passed off as an empty one")
        func lost() async {
            let (render, _, _) = await history(SmokeWorkflow(records: [], historyLost: true))
            defer { render.close() }

            #expect(render.shows("The sorting history could not be read"))
            #expect(!render.shows("No sorts yet"))
        }

        @Test("Each past tidy is listed with what can still be done about it, in light and dark", arguments: [ColorScheme.light, .dark])
        func populated(scheme: ColorScheme) async {
            let intent = TidyIntent(
                startedAt: PreviewSamples.now,
                sourceFolderID: FolderID(),
                destinationFolderID: FolderID(),
                sourceFolderName: "Interrupted",
                plannedMoves: [PlannedMove(sourceRelativePath: "a", destinationRelativePath: "b/a")],
                appVersion: "1.0"
            )
            let (render, _, _) = await history(SmokeWorkflow(intents: [intent]), scheme: scheme)
            defer { render.close() }

            #expect(render.drewSomething)
            #expect(render.shows("Interrupted"))
            #expect(render.shows("Check this folder"))
            #expect(render.shows("partly undone"))
            // Named for the tidy it puts back, as VoiceOver reads it.
            #expect(render.firstLabel(startingWith: "Undo the sort of “") != nil)
            #expect(render.find("Clear History…") != nil)
        }

        @Test("A history that fails to load says why beside Done")
        func loadFails() async {
            let (render, _, _) = await history(SmokeWorkflow(historyFailure: CocoaError(.fileReadCorruptFile)))
            defer { render.close() }

            #expect(render.shows("The history could not be read"))
        }

        @Test("Undo from the list says how it went, and the message clears when pressed")
        func undo() async throws {
            let (render, viewModel, _) = await history(SmokeWorkflow())
            defer { render.close() }

            try #require(render.press(containing: "Undo the sort of “"))
            await render.settle(until: { viewModel.message != nil && viewModel.undoingID == nil })
            let message = try #require(viewModel.message)
            #expect(render.shows(message))

            try #require(render.press(containing: message))
            #expect(viewModel.message == nil)
        }

        @Test("Show in Finder opens the folder a tidy read, or says it cannot")
        func showInFinder() async throws {
            let (render, viewModel, workflow) = await history(SmokeWorkflow(reachable: false))
            defer { render.close() }

            try #require(render.press(containing: "in Finder"))
            await render.settle(until: { viewModel.message != nil })

            #expect(workflow.reveals == 1)
            #expect(render.shows("can no longer be opened"))
        }

        @Test("Done closes the sheet")
        func done() async throws {
            let closes = Calls<Void>()
            let (render, _, _) = await history(SmokeWorkflow()) { closes.values.append(()) }
            defer { render.close() }

            try #require(render.press("Done"))

            #expect(closes.values.count == 1)
        }

        @Test("Clearing the history asks first, then leaves it empty")
        func clear() async throws {
            let (render, viewModel, workflow) = await history(SmokeWorkflow())
            defer { render.close() }

            try #require(render.press("Clear History…"))
            await render.settle(until: { render.sheet != nil })
            let sheet = try #require(render.sheet)
            #expect(workflow.clears == 0)

            try #require(render.press("Clear History", in: sheet))
            await render.settle(until: { workflow.clears == 1 && !viewModel.isLoading })

            #expect(workflow.clears == 1)
        }

        private func history(
            _ workflow: SmokeWorkflow,
            scheme: ColorScheme = .light,
            dismiss: @escaping () -> Void = {}
        ) async -> (WindowRender, HistoryViewModel, SmokeWorkflow) {
            let viewModel = HistoryViewModel(workflow: workflow)
            let render = WindowRender(
                HistoryView(viewModel: viewModel, dismiss: dismiss),
                size: CGSize(width: 520, height: 420),
                scheme: scheme,
                isSnapshot: scheme == .dark
            )
            // The sheet reads the history as it appears.
            await render.settle(until: { workflow.historyReads > 0 && !viewModel.isLoading })
            return (render, viewModel, workflow)
        }
    }
}

// MARK: - The unlock

extension DrawnWindows.MainWindowRenderSmokeTests {
    @Suite("The unlock sheet")
    @MainActor
    struct Unlock {
        @Test("Without a store it names no price, and cannot be bought from")
        func noStore() async throws {
            let (render, _, _) = await unlock(store: nil)
            defer { render.close() }

            #expect(render.drewSomething)
            #expect(render.shows("Unlock Sortbot"))
            #expect(render.shows("\(TidyAccess.freeTidies)"))
            #expect(render.isEnabled(UnlockView.buyTitle(price: nil)) == false)
        }

        @Test("With the store's price, the button says what the unlock costs")
        func priced() async throws {
            let store = Self.store()
            let (render, _, _) = await unlock(store: store)
            defer { render.close() }
            await render.settle(until: { !store.products.isEmpty })

            let price = try #require(store.products.first?.displayPrice)
            #expect(render.isEnabled(UnlockView.buyTitle(price: price)) == true)
        }

        @Test("A purchase sent for approval says it is waiting")
        func pending() async throws {
            let store = Self.store(purchase: .pending)
            let (render, _, _) = await unlock(store: store)
            defer { render.close() }
            await render.settle(until: { !store.products.isEmpty })

            try #require(render.press(UnlockView.buyTitle(price: store.products.first?.displayPrice)))
            await render.settle(until: { render.shows("Waiting for approval.") })

            #expect(render.shows("Waiting for approval."))
            #expect(store.pendingApprovals.contains(TidyProducts.unlock))
        }

        @Test("A purchase that fails says why, and the sheet stays")
        func purchaseFails() async throws {
            let store = Self.store(purchase: .fails(.network))
            let (render, viewModel, _) = await unlock(store: store)
            defer { render.close() }
            await render.settle(until: { !store.products.isEmpty })

            try #require(render.press(UnlockView.buyTitle(price: store.products.first?.displayPrice)))
            let sentence = UnlockWording.sentence(for: .network)
            await render.settle(until: { render.shows(sentence) })

            #expect(render.shows(sentence))
            #expect(viewModel.isShowingUnlock)
        }

        @Test("A restore that finds nothing says so, and the sheet stays")
        func restoreFindsNothing() async throws {
            let store = Self.store()
            let (render, viewModel, _) = await unlock(store: store)
            defer { render.close() }

            try #require(render.press("Restore Purchases"))
            let sentence = "There was nothing to restore for this Apple Account."
            await render.settle(until: { render.shows(sentence) })

            #expect(render.shows(sentence))
            #expect(viewModel.isShowingUnlock)
        }

        @Test("A restore that fails says why")
        func restoreFails() async throws {
            let store = Self.store(restore: .fails(.purchaseNotAllowed))
            let (render, _, _) = await unlock(store: store)
            defer { render.close() }

            try #require(render.press("Restore Purchases"))
            let sentence = UnlockWording.sentence(for: .purchaseNotAllowed)
            await render.settle(until: { render.shows(sentence) })

            #expect(render.shows(sentence))
        }

        @Test("A restore that brings the unlock back puts the sheet away and runs the tidy")
        func restoreUnlocks() async throws {
            let store = Self.store()
            let (render, viewModel, workflow) = await unlock(store: store)
            defer { render.close() }
            workflow.grant(.unlocked)

            try #require(render.press("Restore Purchases"))
            await render.settle(until: { workflow.executions == 1 })

            #expect(!viewModel.isShowingUnlock)
            #expect(workflow.executions == 1)
        }

        @Test("Not Now puts the sheet away without tidying")
        func notNow() async throws {
            let (render, viewModel, workflow) = await unlock(store: nil)
            defer { render.close() }

            try #require(render.press("Not Now"))

            #expect(!viewModel.isShowingUnlock)
            #expect(workflow.executions == 0)
        }

        private static func store(
            purchase: SimulatedStoreFront.Behaviour.PurchaseScript = .succeeds,
            restore: SimulatedStoreFront.Behaviour.RestoreScript = .succeeds
        ) -> PurchaseStore {
            var behaviour = SimulatedStoreFront.Behaviour()
            behaviour.purchase = purchase
            behaviour.restore = restore
            let front = SimulatedStoreFront(catalogue: TidyProducts.catalogue, behaviour: behaviour)
            return PurchaseStore(catalogue: TidyProducts.catalogue, front: front)
        }

        /// The unlock as a tidy asks for it: over a plan, with the free tidies
        /// used up.
        private func unlock(store: PurchaseStore?) async -> (WindowRender, MainViewModel, SmokeWorkflow) {
            let staged = await StagedWindow(.preview, workflow: SmokeWorkflow(access: .exhausted))
            await staged.viewModel.tidy()
            let sheet = UnlockView(viewModel: staged.viewModel)
            let render = if let store {
                WindowRender(sheet.purchaseStore(store), size: CGSize(width: 460, height: 420))
            } else {
                WindowRender(sheet, size: CGSize(width: 460, height: 420))
            }
            return (render, staged.viewModel, staged.workflow)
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
            undoRestoredCount: stage == .partlyUndone ? 126 - PreviewSamples.undoFailures.count : 126,
            stall: stage == .scanning ? .opening : stage == .tidying ? .tidying : .none,
            openFailure: stage == .failure ? TidyError.folderRefused(.systemLocation) : nil,
            undoFailures: stage == .partlyUndone ? PreviewSamples.undoFailures : []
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
            if workflow.stall != .suggesting {
                await until { !self.viewModel.isReadingFiles }
            }
        case .tidying:
            await viewModel.open(url: url, origin: .fileImporter)
            await until { !self.viewModel.isReadingFiles }
            inFlight.append(Task { await viewModel.tidy() })
            await until { if case .tidying = self.viewModel.state { true } else { false } }
        case .done, .undone, .partlyUndone:
            await viewModel.open(url: url, origin: .fileImporter)
            await viewModel.tidy()
            if stage != .done { await viewModel.undo() }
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
        await render.settle(until: { self.workflow.recentFolderReads > 0 })
    }

    /// What this state says in `layout`, and no other state says.
    func expectedTexts(in layout: MainWindowLayout) -> [String] {
        let folder = workflow.preview.folder.displayName
        return switch stage {
        case .drop: ["Drop a folder to sort", "Desktop"]
        // The classic window says it only with its symbol.
        case .dragging: [layout == .classic ? "Drop a folder to sort" : "Release to see the plan"]
        case .scanning, .tidying: [folder]
        case .preview: [viewModel.primaryActionTitle]
        case .done: [folder, "\(workflow.receipt.movedCount) files"]
        case .undone: ["\(workflow.undoRestoredCount)"]
        // How many came back out of how many, and the first that did not.
        case .partlyUndone: ["\(workflow.undoRestoredCount)", "IMG_0412.jpg"]
        case .failure: [FailureMessage.text(for: workflow.openFailure ?? TidyError.folderRefused(.systemLocation))]
        }
    }

    /// Lets go of anything still waiting on the workflow.
    func finish() {
        viewModel.startOver()
        inFlight.forEach { $0.cancel() }
    }
}

extension MainViewModel {
    fileprivate var isAtDrop: Bool {
        if case .drop = state { true } else { false }
    }

    fileprivate var isDone: Bool {
        if case .done = state { true } else { false }
    }

    fileprivate var isUndone: Bool {
        if case .undone = state { true } else { false }
    }
}

/// What a callback was told, in order.
@MainActor
private final class Calls<Value> {
    var values: [Value] = []
}

// MARK: - A clash, compared

extension DrawnWindows.MainWindowRenderSmokeTests {
    /// The popover that puts a clash's two files side by side, drawn on its
    /// own: a popover opens over a window the person is looking at, which an
    /// offscreen one is not.
    @Suite("A clash, compared")
    @MainActor
    struct ClashCompared {
        private static let folder = FolderReference(id: FolderID(), url: URL(fileURLWithPath: "/Users/tester/Downloads"))
        private static let modified = Date(timeIntervalSince1970: 1_790_000_000)

        private static func entry(
            _ path: String,
            conflict: ConflictKind? = .existingFile,
            clashesWith: PlanEntry.ID? = nil,
            selected: Bool = true,
            size: Int64 = 3_100_000
        ) -> PlanEntry {
            PlanEntry(
                candidate: FileCandidate(
                    relativePath: path,
                    byteSize: size,
                    modifiedAt: modified,
                    pixelSize: PixelSize(width: 4032, height: 3024)
                ),
                ruleID: KindRules.images.id,
                destinationDirectory: "Images",
                intendedName: "IMG_0042.HEIC",
                numberedName: conflict == nil ? nil : "IMG_0042 2.HEIC",
                conflict: conflict,
                clashesWith: clashesWith,
                isSelected: selected,
                replacing: conflict == .existingFile
                    ? FileFingerprint(size: 812_000, modifiedAt: modified.addingTimeInterval(-86_400 * 200))
                    : nil
            )
        }

        private static func details(size: Int64, pixels: PixelSize) -> FileDetails {
            FileDetails(name: "IMG_0042.HEIC", kind: "HEIF Image", byteSize: size, modifiedAt: modified, pixelSize: pixels)
        }

        /// The clash of the loose IMG_0042.HEIC with the one already in Images.
        private static let subject = ClashSubject(
            entryID: "IMG_0042.HEIC",
            kind: .existingFile,
            other: "Images/IMG_0042.HEIC",
            otherPlace: .destination
        )

        /// A window on the comparison of the plan's first clash, its files
        /// read as `workflow` says.
        private func drawn(
            _ entries: [PlanEntry],
            clash: ClashComparison? = nil,
            same: Bool? = nil
        ) async -> (WindowRender, MainViewModel, Calls<Void>, PlanEntry.ID) {
            let workflow = SmokeWorkflow(
                preview: FolderPreview(
                    folder: Self.folder,
                    plan: TidyPlan(groups: [PlanGroup(ruleID: KindRules.images.id, title: "Images", entries: entries)])
                ),
                suggestions: [],
                clash: clash,
                clashSame: same
            )
            let viewModel = MainViewModel(workflow: workflow)
            await viewModel.open(url: Self.folder.url, origin: .fileImporter)
            let id = entries.last { $0.conflict != nil }?.id ?? ""
            let closed = Calls<Void>()
            let render = WindowRender(
                ClashComparisonView(entryID: id, viewModel: viewModel) { closed.values.append(()) },
                size: CGSize(width: 480, height: 560)
            )
            return (render, viewModel, closed, id)
        }

        @Test("Draws both files, what the plan knows, and every way to settle a clash with a file already there")
        func existingFile() async {
            let (render, _, _, _) = await drawn([Self.entry("IMG_0042.HEIC")])
            defer { render.close() }
            await render.settle { render.shows("Moving in") }

            #expect(render.drewSomething)
            for text in [
                "“IMG_0042.HEIC” is already in “Images”", "Already there", "Size", "Modified",
                "Dimensions", "4032 × 3024", "Keep Both", "Skip", "Replace"
            ] {
                #expect(render.shows(text), "should say “\(text)”")
            }
        }

        @Test("Fills in what the files say once they are read")
        func readFiles() async {
            let (render, _, _, _) = await drawn(
                [Self.entry("IMG_0042.HEIC")],
                clash: ClashComparison(
                    subject: Self.subject,
                    incoming: Self.details(size: 3_100_000, pixels: PixelSize(width: 4032, height: 3024)),
                    other: Self.details(size: 812_000, pixels: PixelSize(width: 1920, height: 1440)),
                    wasRead: true
                )
            )
            defer { render.close() }

            await render.settle { render.shows("1920 × 1440") }

            #expect(render.shows("HEIF Image"))
            #expect(!render.shows("Identical copies"))
        }

        @Test("Says when the two are the same file, and only then")
        func identical() async {
            let same = Self.details(size: 3_100_000, pixels: PixelSize(width: 4032, height: 3024))
            let (render, _, _, _) = await drawn(
                [Self.entry("IMG_0042.HEIC")],
                clash: ClashComparison(subject: Self.subject, incoming: same, other: same, wasRead: true),
                same: true
            )
            defer { render.close() }

            await render.settle { render.shows("Identical copies") }

            #expect(render.shows("Identical copies — nothing is lost whichever you keep."))
            #expect(!render.shows("Checking whether they’re identical…"))
        }

        @Test("Two files moving to one name: no Replace, and where the other one is now")
        func planCollision() async {
            let first = Self.entry("Trips/IMG_0042.HEIC", conflict: nil)
            let second = Self.entry("IMG_0042.HEIC", conflict: .planCollision, clashesWith: first.id)
            let (render, _, _, _) = await drawn([first, second])
            defer { render.close() }
            await render.settle { render.shows("Also moving here") }

            #expect(render.shows("Two files want “IMG_0042.HEIC” in “Images”"))
            #expect(render.shows("from Trips"))
            #expect(render.shows("Keep Both"))
            #expect(!render.shows("Replace"))
        }

        @Test("Another file of the plan that is not moving is said to stay where it is")
        func idlePartner() async {
            let first = Self.entry("Trips/IMG_0042.HEIC", conflict: nil, selected: false)
            let second = Self.entry("IMG_0042.HEIC", conflict: .planCollision, clashesWith: first.id)
            let (render, _, _, _) = await drawn([first, second])
            defer { render.close() }
            await render.settle { render.shows("Staying where it is") }

            #expect(render.shows("in Trips"))
            #expect(!render.shows("Also moving here"))
        }

        /// A comparison read of one clash is not shown for another: the read
        /// here is of a different file in the way than the plan's.
        @Test("What was read about other files is not shown for this clash")
        func readOfAnotherClashIsNotShown() async {
            let (render, _, _, _) = await drawn(
                [Self.entry("IMG_0042.HEIC")],
                clash: ClashComparison(
                    subject: ClashSubject(
                        entryID: "IMG_0042.HEIC",
                        kind: .existingFile,
                        other: "Elsewhere/IMG_0042.HEIC",
                        otherPlace: .destination
                    ),
                    incoming: Self.details(size: 3_100_000, pixels: PixelSize(width: 4032, height: 3024)),
                    other: Self.details(size: 812_000, pixels: PixelSize(width: 1920, height: 1440)),
                    wasRead: true
                )
            )
            defer { render.close() }
            await render.settle { render.shows("Moving in") }
            // Long enough for the read to have come back and been set aside.
            for _ in 0 ..< 20 { await Task.yield(); render.settle() }

            #expect(render.shows("4032 × 3024"))
            #expect(!render.shows("1920 × 1440"))
            #expect(!render.shows("HEIF Image"))
        }

        /// A popover closed while its files are read must not leave the read
        /// running, holding the folders' grants for no one.
        @Test("Closing the comparison stops the read of its files")
        func closingStopsTheRead() async {
            let workflow = SmokeWorkflow(
                preview: FolderPreview(
                    folder: Self.folder,
                    plan: TidyPlan(groups: [
                        PlanGroup(ruleID: KindRules.images.id, title: "Images", entries: [Self.entry("IMG_0042.HEIC")])
                    ])
                ),
                suggestions: [],
                clashStalls: true
            )
            let viewModel = MainViewModel(workflow: workflow)
            await viewModel.open(url: Self.folder.url, origin: .fileImporter)
            let render = WindowRender(
                ClashComparisonView(entryID: "IMG_0042.HEIC", viewModel: viewModel) {},
                size: CGSize(width: 480, height: 560)
            )
            #expect(await until { render.settle(); return workflow.clashReads == 1 }, "the read never began")
            #expect(workflow.clashReadsStopped == 0)

            render.close()

            #expect(await until { workflow.clashReadsStopped == 1 }, "the read went on after the comparison closed")
        }

        @Test("A choice made here settles the clash and closes the comparison")
        func choosing() async throws {
            let (render, viewModel, closed, id) = await drawn([Self.entry("IMG_0042.HEIC")])
            defer { render.close() }
            await render.settle { render.shows("Skip") }

            #expect(render.press("Skip"))
            await render.settle { !closed.values.isEmpty }

            #expect(viewModel.plan?.allEntries.first { $0.id == id }?.resolution == .skip)
            #expect(closed.values.count == 1)
        }

        @Test("Says so when the file no longer clashes")
        func noLongerClashing() async {
            let (render, _, _, _) = await drawn([Self.entry("IMG_0042.HEIC", conflict: nil)])
            defer { render.close() }

            #expect(render.shows("This file no longer clashes with another."))
        }

        @Test("A clashing row in Before & After offers the comparison; an ordinary one does not")
        func compareButton() async throws {
            let clash = Self.entry("IMG_0042.HEIC")
            let ordinary = Self.entry("other.HEIC", conflict: nil)
            let (render, viewModel, _, _) = await drawn([ordinary, clash])
            render.close()

            let clashRow = WindowRender(
                BeforeAfterFileRow(file: .init(entry: clash, depth: 1), viewModel: viewModel),
                size: CGSize(width: 600, height: 60)
            )
            defer { clashRow.close() }
            #expect(clashRow.find("Compare with the file already there") != nil)

            let plainRow = WindowRender(
                BeforeAfterFileRow(file: .init(entry: ordinary, depth: 1), viewModel: viewModel),
                size: CGSize(width: 600, height: 60)
            )
            defer { plainRow.close() }
            #expect(plainRow.find("Compare with the file already there") == nil)
        }
    }
}

// MARK: - Folders of other shapes

/// Folders shaped to reach what the sample Downloads folder does not: the
/// empty, the enormous, the one where nothing moves.
private enum SmokeFolders {
    static let now = PreviewSamples.now
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    /// Hundreds of files in folders five deep: long names in several scripts,
    /// empty files, files in the cloud, and every kind of name clash.
    static let crowded: FolderPreview = {
        let kinds = ["png", "pdf", "docx", "zip", "dmg", "mp4", "mp3", "swift", "key", "xlsx", "ttf", "txt", ""]
        var files: [FileCandidate] = []
        for index in 0 ..< 400 {
            let kind = kinds[index % kinds.count]
            let folders = (0 ..< index % 5).map { "Level \($0)" }
            let stem = index % 7 == 0
                ? "Zażółć gęślą jaźń — データ 📁 " + String(repeating: "a very long name ", count: 8) + "\(index)"
                : "file \(index)"
            let name = kind.isEmpty ? stem : "\(stem).\(kind)"
            files.append(file(
                (folders + [name]).joined(separator: "/"),
                size: index % 11 == 0 ? 0 : Int64(index) * 7_919,
                cloud: index % 13 == 0 ? .dataless : .local
            ))
        }
        // One name three times over, from three folders: the later two clash
        // with the first.
        files += ["Level 1/Report.pdf", "Level 2/report.pdf", "Level 3/REPORT.pdf"].map { file($0) }
        // Already where its rule files it.
        files.append(file("Images/in place.png"))
        var plan = TidyPlanner().makePlan(
            candidates: files,
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true, datalessPolicy: .download),
            inventory: DestinationInventory(namesByDirectory: [
                "Images": ["file 13.png", "file 26.png", "file 39.png"],
                "PDFs": ["file 27.pdf"]
            ]),
            unreadableItems: ["Private", "Locked", "Secrets", "Old Backups", "Mail"],
            now: now,
            calendar: utc
        )
        let clashes = plan.allEntries.filter { $0.conflict == .existingFile }
        for (clash, resolution) in zip(clashes, [ConflictResolution.replace, .skip]) {
            plan.setResolution(resolution, entryID: clash.id)
        }
        for group in plan.groups.prefix(2) {
            for entry in group.entries.prefix(3) { plan.setSelected(false, entryID: entry.id) }
        }
        return preview("Everything", plan, ruleUse: RuleUse(applied: 15, listed: 18))
    }()

    /// Hundreds of files in every part of the plan: 400 images in one
    /// folder, 300 of which clash with files already there, 300 files no rule
    /// takes and 300 left alone on purpose. Past the 250 rows a SwiftUI table
    /// cannot take in one update without AppKit warning.
    static let long: FolderPreview = {
        let images = (0 ..< 400).map { file("Image \($0).png") }
        let notes = (0 ..< 300).map { file("Notes \($0)") }
        let planned = TidyPlanner().makePlan(
            candidates: images + notes,
            rules: RuleSet(),
            inventory: DestinationInventory(namesByDirectory: [
                "Images": Set((0 ..< 300).map { "Image \($0).png" })
            ]),
            now: now,
            calendar: utc
        )
        let skipped = (0 ..< 300).map {
            SkippedEntry(candidate: file("Kept \($0).pdf"), reason: .excluded)
        }
        return preview(
            "Long",
            TidyPlan(groups: planned.groups, unsorted: planned.unsorted, skipped: skipped)
        )
    }()

    /// A folder with nothing in it at all.
    static var empty: FolderPreview {
        preview("Empty", TidyPlan())
    }

    /// Files, none of which will move: no rule takes them, or they are left
    /// alone on purpose.
    static var nothingMoves: FolderPreview {
        let plan = TidyPlan(
            unsorted: [file("Brewfile"), file("LICENSE")],
            skipped: [
                SkippedEntry(candidate: file("~$Budget.xlsx"), reason: .excluded),
                SkippedEntry(candidate: file("Film.mov", cloud: .dataless), reason: .dataless),
                SkippedEntry(candidate: file("Images/logo.png"), reason: .alreadyInPlace),
                SkippedEntry(candidate: file("Fresh.pdf"), reason: .settling, settlesAt: Date(timeIntervalSince1970: 1_800_000_000)),
                SkippedEntry(candidate: file("Kept.png"), reason: .movedBack)
            ]
        )
        return preview("Leftovers", plan, ruleUse: RuleUse(applied: 18, listed: 18, sweeps: true))
    }

    /// The sample plan with every file unticked.
    static var allUnticked: FolderPreview {
        var plan = PreviewSamples.plan
        for group in plan.groups { plan.setSelected(false, groupID: group.id) }
        return preview("Unticked", plan)
    }

    /// The sample plan with September's seven screenshots unticked, and
    /// August's left ticked, so their folder is not switched off whole.
    static var septemberUnticked: FolderPreview {
        var plan = PreviewSamples.plan
        for entry in plan.allEntries where entry.destinationDirectory.hasSuffix("2026-09") {
            plan.setSelected(false, entryID: entry.id)
        }
        return preview("September", plan)
    }

    /// Nothing to decide: every file ticked, on this Mac, with a name of its
    /// own, and filed where it lies.
    static var calm: FolderPreview {
        let plan = TidyPlanner().makePlan(
            candidates: ["a.png", "b.png", "c.pdf", "d.docx", "e.zip"].map { file($0) },
            rules: RuleSet(),
            now: now,
            calendar: utc
        )
        return preview("Calm", plan)
    }

    /// Two rules of the user's that file into one folder, which the plan shows
    /// as one group made by both.
    static var shared: FolderPreview {
        let rules = [("invoices", "Invoices", "invoice"), ("receipts", "Receipts", "receipt")].map { id, name, word in
            TidyRule(id: RuleID("custom.\(id)"), name: name, destinationSubpath: "Finance", condition: .nameContains(word))
        }
        let plan = TidyPlanner().makePlan(
            candidates: ["invoice 1.pdf", "invoice 2.pdf", "receipt 1.pdf", "notes.txt"].map { file($0) },
            rules: RuleSet(custom: rules),
            now: now,
            calendar: utc
        )
        return preview("Shared", plan)
    }

    /// Swept into a folder per month at the top of the folder, so the months
    /// share no parent.
    static var sweep: FolderPreview {
        let months = ["2026-01-15", "2026-03-15", "2026-07-15"]
        let files = months.enumerated().map { index, day in
            file("loose \(index).txt", modified: (try? Date(day + "T12:00:00Z", strategy: .iso8601)) ?? now)
        }
        let plan = TidyPlanner().makePlan(
            candidates: files,
            rules: RuleSet(custom: [KindRules.desktopArchive(destination: "")], builtIn: []),
            unreadableItems: ["Private", "Locked"],
            now: now,
            calendar: utc
        )
        return preview("Loose", plan)
    }

    static func preview(
        _ name: String,
        _ plan: TidyPlan,
        destination: String? = nil,
        ruleUse: RuleUse = .everyRule,
        folder: FolderReference? = nil
    ) -> FolderPreview {
        FolderPreview(
            folder: folder ?? FolderReference(
                id: FolderID(),
                url: URL(filePath: "/Users/smoke/\(name)", directoryHint: .isDirectory)
            ),
            plan: plan,
            ruleUse: ruleUse,
            destinationFolderName: destination
        )
    }

    /// Typed the way the scanner types a file, so it is planned by kind.
    static func file(
        _ path: String,
        size: Int64 = 24_000,
        cloud: CloudStatus = .local,
        modified: Date? = nil
    ) -> FileCandidate {
        let type = UTType(filenameExtension: (path as NSString).pathExtension).map {
            FileTypeDescriptor(identifier: $0.identifier, conformsTo: Set($0.supertypes.map(\.identifier)))
        }
        return FileCandidate(
            relativePath: path,
            type: type,
            byteSize: size,
            createdAt: modified ?? now,
            modifiedAt: modified ?? now,
            addedAt: modified ?? now,
            cloudStatus: cloud
        )
    }

    /// A receipt for `plan` in which every file moved, or `failing` of them
    /// did not.
    static func receipt(for plan: TidyPlan, failing: Int = 0, isRecorded: Bool = true) -> TidyReceipt {
        let failures = plan.movingEntries.prefix(failing).map {
            MoveFailure(
                operation: FileOperation(
                    sourceRelativePath: $0.id,
                    destinationRelativePath: $0.destinationRelativePath,
                    resolution: .keepBoth
                ),
                reason: "It is in use by another app"
            )
        }
        return TidyReceipt(
            recordID: UUID(),
            movedCount: plan.movingCount - failures.count,
            folderCount: plan.destinationFolderCount,
            failures: failures,
            duration: 12.25,
            isRecorded: isRecorded
        )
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
    let suggestionsFound: [CategorySuggestion]
    let recents: [RecentFolder]
    let records: [TidyRecord]
    let intents: [TidyIntent]
    let historyLost: Bool
    let historyFailure: (any Error)?
    let reachable: Bool
    /// Held shut until the test opens it, for a state to be seen on the way
    /// to the next.
    let openGate: SmokeGate?
    let tidyGate: SmokeGate?
    /// Holds an undo until the test opens it, for the window to be seen while
    /// it runs.
    let undoGate: SmokeGate?
    /// The files an undo could not put back: none, unless told otherwise.
    let undoFailures: [MoveFailure]
    /// What a clash's files are found to be on disk: nothing read, unless told.
    let clash: ClashComparison?
    let clashSame: Bool?
    /// Reads a clash's files until the read is cancelled, for the closing of
    /// the comparison to be seen to stop it.
    let clashStalls: Bool
    private let state: Mutex<Counts>

    private struct Counts {
        var access: TidyAccess
        /// What each re-plan answers, in turn; then the preview again.
        var replans: [FolderPreview]
        var recentFolderReads = 0
        var recentOpens = 0
        var historyReads = 0
        var accessReads = 0
        var executions = 0
        var reveals = 0
        var clears = 0
        var clashReads = 0
        var clashReadsStopped = 0
    }

    init(
        preview: FolderPreview = PreviewSamples.preview,
        receipt: TidyReceipt = PreviewSamples.receipt,
        undoRestoredCount: Int = 126,
        stall: Stall = .none,
        openFailure: (any Error)? = nil,
        tidyFailure: (any Error)? = nil,
        access: TidyAccess = .free(remaining: 3),
        suggestions: [CategorySuggestion] = PreviewSamples.suggestions,
        recents: [RecentFolder] = PreviewSamples.recentFolders,
        records: [TidyRecord] = PreviewSamples.history,
        intents: [TidyIntent] = [],
        historyLost: Bool = false,
        historyFailure: (any Error)? = nil,
        reachable: Bool = true,
        openGate: SmokeGate? = nil,
        tidyGate: SmokeGate? = nil,
        undoGate: SmokeGate? = nil,
        undoFailures: [MoveFailure] = [],
        replans: [FolderPreview] = [],
        clash: ClashComparison? = nil,
        clashSame: Bool? = nil,
        clashStalls: Bool = false
    ) {
        self.preview = preview
        self.receipt = receipt
        self.undoRestoredCount = undoRestoredCount
        self.stall = stall
        self.openFailure = openFailure
        self.tidyFailure = tidyFailure
        self.suggestionsFound = suggestions
        self.recents = recents
        self.records = records
        self.intents = intents
        self.historyLost = historyLost
        self.historyFailure = historyFailure
        self.reachable = reachable
        self.openGate = openGate
        self.tidyGate = tidyGate
        self.undoGate = undoGate
        self.undoFailures = undoFailures
        self.clash = clash
        self.clashSame = clashSame
        self.clashStalls = clashStalls
        self.state = Mutex(Counts(access: access, replans: replans))
    }

    var recentFolderReads: Int { state.withLock { $0.recentFolderReads } }
    var recentOpens: Int { state.withLock { $0.recentOpens } }
    var historyReads: Int { state.withLock { $0.historyReads } }
    var executions: Int { state.withLock { $0.executions } }
    var reveals: Int { state.withLock { $0.reveals } }
    var clears: Int { state.withLock { $0.clears } }
    var clashReads: Int { state.withLock { $0.clashReads } }
    var clashReadsStopped: Int { state.withLock { $0.clashReadsStopped } }

    /// What the gate says from now on: a purchase or a restore, say.
    func grant(_ access: TidyAccess) {
        state.withLock { $0.access = access }
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        await openGate?.wait()
        if let openFailure { throw openFailure }
        if stall == .opening { try await Task.sleep(for: .seconds(3_600)) }
        return preview
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        state.withLock { $0.recentOpens += 1 }
        return try await openFolder(at: preview.folder.url, origin: .fileImporter)
    }

    func execute(plan: TidyPlan, folder: FolderReference, filing: PreviewedFiling) async throws -> TidyReceipt {
        await tidyGate?.wait()
        if stall == .tidying { try await Task.sleep(for: .seconds(3_600)) }
        state.withLock { $0.executions += 1 }
        if let tidyFailure { throw tidyFailure }
        return receipt
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        await undoGate?.wait()
        let state: UndoState = switch (undoRestoredCount, undoFailures.isEmpty) {
        case (_, true): .fullyUndone
        case (0, false): .notUndone
        default: .partiallyUndone
        }
        return UndoReceipt(
            recordID: recordID,
            restoredCount: undoRestoredCount,
            failures: undoFailures,
            state: state
        )
    }

    func canSuggestCategories() async -> Bool { !suggestionsFound.isEmpty || stall == .suggesting }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        if stall == .suggesting { try? await Task.sleep(for: .seconds(3_600)) }
        return suggestionsFound
    }

    func reopenFolder(id: FolderID, acceptingSuggestions accepted: [String: String]) async throws -> FolderPreview {
        state.withLock { $0.replans.isEmpty ? preview : $0.replans.removeFirst() }
    }

    func recentFolders() async -> [RecentFolder] {
        state.withLock { $0.recentFolderReads += 1 }
        return recents
    }

    func history() async throws -> [TidyRecord] {
        state.withLock { $0.historyReads += 1 }
        if let historyFailure { throw historyFailure }
        return records
    }

    func unfinishedTidies() async throws -> [TidyIntent] { intents }
    func historyWasLost() async -> Bool { historyLost }

    func clearHistory() async throws {
        state.withLock { $0.clears += 1 }
    }

    func showInFinder(folderID: FolderID) async -> Bool {
        state.withLock { $0.reveals += 1 }
        return reachable
    }

    func neverMove(relativePath: String) async throws {}

    func clashComparison(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> ClashComparison? {
        state.withLock { $0.clashReads += 1 }
        if clashStalls {
            do {
                try await Task.sleep(for: .seconds(3_600))
            } catch {
                state.withLock { $0.clashReadsStopped += 1 }
                return nil
            }
        }
        return clash
    }

    func clashHasSameContents(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> Bool? { clashSame }

    func tidyAccess() async -> TidyAccess {
        state.withLock {
            $0.accessReads += 1
            return $0.access
        }
    }
}

/// A door the workflow waits at until the test opens it.
private final class SmokeGate: Sendable {
    private let state = Mutex<(isOpen: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, []))

    func wait() async {
        await withCheckedContinuation { continuation in
            let isOpen = state.withLock { state in
                if !state.isOpen { state.waiting.append(continuation) }
                return state.isOpen
            }
            if isOpen { continuation.resume() }
        }
    }

    func open() {
        let waiting = state.withLock { state in
            state.isOpen = true
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }
}

// MARK: - A window to draw into

/// One view in a borderless window far off screen, never made key.
@MainActor
private final class WindowRender {
    let window: NSWindow
    let host: NSView

    init(_ content: some View, size: CGSize, scheme: ColorScheme = .light, isSnapshot: Bool = true) {
        Self.exposeAccessibility(true)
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
    /// reading with — which is what this attribute tells it. Put back as each
    /// window closes, so the tests in other files run as they would alone.
    private static func exposeAccessibility(_ isExposed: Bool) {
        _ = NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"),
            with: NSNumber(value: isExposed),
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

    /// Lays out and yields until `condition` holds: for what a button starts
    /// in a task of its own, and for sheets, which come and go over a few
    /// turns of the run loop.
    func settle(until condition: @MainActor () -> Bool) async {
        await until {
            self.settle()
            return condition()
        }
        settle()
    }

    func close() {
        for sheet in window.sheets { window.endSheet(sheet) }
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        Self.exposeAccessibility(false)
    }

    /// The sheet over the window, if one is up.
    var sheet: NSView? {
        window.attachedSheet?.contentView
    }

    /// True when the window drew more than one colour: something, rather than
    /// an empty frame. Drawn at one pixel a point, which is all this needs and
    /// a quarter of the drawing.
    var drewSomething: Bool {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(host.bounds.width),
            pixelsHigh: Int(host.bounds.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 32
        ) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.bitmapData else { return false }
        let first = UnsafeRawPointer(data).loadUnaligned(as: UInt32.self)
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            let row = UnsafeRawPointer(data + y * rep.bytesPerRow)
            for x in stride(from: 0, to: rep.pixelsWide, by: 2)
            where row.loadUnaligned(fromByteOffset: x * 4, as: UInt32.self) != first {
                return true
            }
        }
        return false
    }


    /// Whether anything in the window says `text`. Breadth first, because
    /// what a state says is near the top and a long list's rows are not.
    ///
    /// - Parameter inRows: false to leave out the rows of lists and tables,
    ///   which are made one by one as they are asked for: much the slowest
    ///   part of the window to read, and read in full on every miss.
    func shows(_ text: String, in root: NSView? = nil, inRows: Bool = true) -> Bool {
        first(in: root, intoRows: inRows) { Self.said(by: $0).contains { $0.contains(text) } } != nil
    }

    /// Performs the first custom action named `name` that any element
    /// offers VoiceOver, as VoiceOver would; false when none offers it.
    func performAction(named name: String) -> Bool {
        var queue: [Any] = [host]
        var index = 0
        while index < queue.count {
            defer { index += 1 }
            guard let element = queue[index] as? NSObject else { continue }
            let actions = (Self.ask(element, "accessibilityCustomActions") as? [NSAccessibilityCustomAction]) ?? []
            if let action = actions.first(where: { $0.name == name }) {
                if let handler = action.handler {
                    _ = handler()
                } else if let target = action.target as? NSObject, let selector = action.selector {
                    _ = target.perform(selector, with: action)
                }
                settle()
                return true
            }
            queue += (Self.ask(element, "accessibilityChildren") as? [Any]) ?? []
        }
        return false
    }

    /// Where the first element saying `text` is drawn, in screen points.
    func frame(ofElementSaying text: String) -> NSRect? {
        first(in: nil) { Self.said(by: $0).contains { $0.contains(text) } }
            .flatMap { $0.value(forKey: "accessibilityFrame") as? NSRect }
    }

    /// The element whose label or title is exactly `label`.
    func find(_ label: String, in root: NSView? = nil) -> NSObject? {
        first(in: root) { Self.names(of: $0).contains(label) }
    }


    /// The element of `role` — "AXHeading", "AXButton" — named exactly
    /// `label`: where a checkbox and a button share a folder's name, say.
    func find(_ label: String, role: String) -> NSObject? {
        first(in: nil) {
            Self.names(of: $0).contains(label) && Self.ask($0, "accessibilityRole") as? String == role
        }
    }

    /// What the element named `label` says its state is, to VoiceOver.
    func value(of label: String) -> String? {
        find(label).flatMap { Self.ask($0, "accessibilityValue") as? String }
    }

    /// Every table and outline the window draws, as AppKit holds them.
    var tables: [NSTableView] {
        func tables(in view: NSView) -> [NSTableView] {
            ((view as? NSTableView).map { [$0] } ?? []) + view.subviews.flatMap(tables(in:))
        }
        return tables(in: host)
    }

    /// How much of the element with this identifier shows in the window.
    func visibleHeight(ofIdentifier identifier: String) -> CGFloat {
        guard let element = first(in: nil, where: { Self.ask($0, "accessibilityIdentifier") as? String == identifier }),
              let frame = element.value(forKey: "accessibilityFrame") as? NSRect
        else { return 0 }
        return frame.intersection(window.frame).height
    }

    /// Whether VoiceOver hears `element` as selected.
    func isSelected(_ element: NSObject) -> Bool {
        let selector = NSSelectorFromString("isAccessibilitySelected")
        guard element.responds(to: selector) else { return false }
        return element.value(forKey: "accessibilitySelected") as? Bool ?? false
    }

    /// Presses `element` the way VoiceOver would.
    @discardableResult
    func press(element: NSObject) -> Bool {
        press(element)
    }

    /// The first label or title that starts with `prefix`.
    func firstLabel(startingWith prefix: String) -> String? {
        first(in: nil) { Self.names(of: $0).contains { $0.hasPrefix(prefix) } }
            .flatMap { Self.names(of: $0).first { $0.hasPrefix(prefix) } }
    }

    /// Whether the control named `label` can be used, or nil when there is none.
    func isEnabled(_ label: String) -> Bool? {
        guard let element = find(label),
              element.responds(to: NSSelectorFromString("isAccessibilityEnabled"))
        else { return nil }
        return element.value(forKey: "accessibilityEnabled") as? Bool
    }

    /// Presses the control named `label` the way VoiceOver would, and lays
    /// the window out again.
    @discardableResult
    func press(_ label: String, in root: NSView? = nil) -> Bool {
        press(first(in: root) { Self.names(of: $0).contains(label) && Self.isPressable($0) })
    }

    /// Presses the control whose label includes `text`.
    @discardableResult
    func press(containing text: String) -> Bool {
        press(first(in: nil) { Self.names(of: $0).contains { $0.contains(text) } && Self.isPressable($0) })
    }

    private func press(_ element: NSObject?) -> Bool {
        guard let element else { return false }
        _ = element.perform(NSSelectorFromString("accessibilityPerformPress"))
        settle()
        return true
    }

    private func first(
        in root: NSView?,
        intoRows: Bool = true,
        where matches: (NSObject) -> Bool
    ) -> NSObject? {
        var queue: [Any] = [root ?? host]
        var index = 0
        while index < queue.count {
            defer { index += 1 }
            guard let element = queue[index] as? NSObject else { continue }
            if matches(element) { return element }
            if !intoRows, let role = Self.ask(element, "accessibilityRole") as? String,
               ["AXOutline", "AXTable", "AXList"].contains(role) {
                continue
            }
            queue += (Self.ask(element, "accessibilityChildren") as? [Any]) ?? []
        }
        return nil
    }

    /// Controls only: every SwiftUI element answers a press, text included,
    /// and pressing text does nothing.
    private static func isPressable(_ element: NSObject) -> Bool {
        let controls: Set = ["AXButton", "AXCheckBox", "AXLink", "AXPopUpButton", "AXMenuButton", "AXRadioButton"]
        guard let role = ask(element, "accessibilityRole") as? String else { return false }
        return controls.contains(role) && element.responds(to: NSSelectorFromString("accessibilityPerformPress"))
    }

    private static func names(of element: NSObject) -> [String] {
        ["accessibilityLabel", "accessibilityTitle"].compactMap { ask(element, $0) as? String }
    }

    private static func said(by element: NSObject) -> [String] {
        ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"].compactMap { ask(element, $0) as? String }
    }

    /// SwiftUI's own elements answer the informal protocol only, so they are
    /// asked by selector rather than cast; table rows answer only the older,
    /// attribute-named one.
    private static func ask(_ object: NSObject, _ key: String) -> Any? {
        let selector = NSSelectorFromString(key)
        if object.responds(to: selector) {
            return object.perform(selector)?.takeUnretainedValue()
        }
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

/// Yields the main actor until `condition` holds, or thirty seconds pass:
/// long enough for any answer the workflow gives, even under the Thread
/// Sanitizer, and short enough that a state that never arrives fails the test
/// rather than hanging it.
@MainActor
@discardableResult
private func until(_ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(30)
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        await Task.yield()
    }
    return true
}

// The tidy as a panel of another app's window, drawn in every state at the
// width half of a two-panel window leaves it, with its shortcuts off as a
// host sets them. It shares the Classic layout's views, so what it must say
// is what Classic says.

extension DrawnWindows {
    @Suite("The tidy as a panel, drawn", .serialized)
    @MainActor
    struct TidyPanelRenderTests {
        @Test("Each state draws in half a window, and says what it is for")
        func everyStage() async {
            for stage in MainWindowPreview.Stage.allCases {
                let staged = await StagedWindow(stage)
                let render = WindowRender(
                    TidyPanelView(viewModel: staged.viewModel)
                        .environment(\.tidyShortcutsEnabled, false),
                    size: CGSize(width: 480, height: 600)
                )
                defer { render.close() }
                await staged.settle(render)

                #expect(render.drewSomething, "\(stage)")
                for expected in staged.expectedTexts(in: .classic) {
                    #expect(render.shows(expected), "\(stage) should say “\(expected)”")
                }
                staged.finish()
            }
        }

        @Test("Shortcuts are on unless the host turns them off")
        func shortcutsDefault() {
            #expect(EnvironmentValues().tidyShortcutsEnabled)
        }
    }
}
