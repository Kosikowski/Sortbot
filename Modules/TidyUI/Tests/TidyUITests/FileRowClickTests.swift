import AppKit
import SwiftUI
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

extension DrawnWindows {
    /// A click on a file's name in the plan is where it is picked for a rule. When
    /// the name was the checkbox's label, the click unticked the file instead, and
    /// it was silently left out of the next tidy.
    ///
    /// Real mouse events, sent to a real window. They reach the checkbox, which is
    /// AppKit underneath, but not SwiftUI's tap gesture, so the pick itself is
    /// covered by the view model's tests; this covers what the click must not do.
    @Suite("A click on a file's name in the plan", .serialized)
    @MainActor
    struct FileRowClickTests {
        @Test("leaves the file ticked, in every layout that draws its own rows")
        func nameClickKeepsTheTick() async throws {
            try await knownOnMacOS27("macOS 27: the row's checkbox is not a 16-point NSButton any more") {
                for layout in Layout.allCases {
                    let (viewModel, group, entry) = try await plan()

                    try click(layout.row(entry: entry, group: group, viewModel: viewModel), at: .name)

                    #expect(isTicked(entry, in: viewModel), "\(layout)")
                }
            }
        }

        @Test("while a click on the box still unticks it")
        func boxClickUnticks() async throws {
            try await knownOnMacOS27("macOS 27: the row's checkbox is not a 16-point NSButton any more") {
                for layout in Layout.allCases {
                    let (viewModel, group, entry) = try await plan()

                    try click(layout.row(entry: entry, group: group, viewModel: viewModel), at: .box)

                    #expect(!isTicked(entry, in: viewModel), "\(layout)")
                }
            }
        }

        /// The Compare button sits beside the clash's menu on the same row:
        /// it must neither take the click on the name nor pass for a checkbox.
        @Test("leaves a clashing file ticked too, in Before & After, whose row offers a comparison")
        func clashingRowKeepsTheTick() async throws {
            try await knownOnMacOS27("macOS 27: the row's checkbox is not a 16-point NSButton any more") {
                let folder = FolderReference(id: FolderID(), url: URL(fileURLWithPath: "/Users/tester/Downloads"))
                let clash = PlanEntry(
                    candidate: FileCandidate(relativePath: "IMG_0042.HEIC"),
                    ruleID: RuleID("images"),
                    destinationDirectory: "Images",
                    intendedName: "IMG_0042.HEIC",
                    numberedName: "IMG_0042 2.HEIC",
                    conflict: .existingFile
                )
                let viewModel = MainViewModel(workflow: ClashWorkflow(preview: FolderPreview(
                    folder: folder,
                    plan: TidyPlan(groups: [PlanGroup(ruleID: RuleID("images"), title: "Images", entries: [clash])])
                )))
                await viewModel.open(url: folder.url, origin: .fileImporter)

                let row = AnyView(BeforeAfterFileRow(file: .init(entry: clash, depth: 1), viewModel: viewModel))
                try click(row, at: .name)
                #expect(isTicked(clash, in: viewModel))

                try click(row, at: .box)
                #expect(!isTicked(clash, in: viewModel))
            }
        }

        // MARK: Helpers

        private enum Layout: CaseIterable {
            case classic, ledger, beforeAfter

            @MainActor
            func row(entry: PlanEntry, group: PlanGroup, viewModel: MainViewModel) -> AnyView {
                switch self {
                case .classic:
                    AnyView(PreviewFileLine(entry: entry, viewModel: viewModel))
                case .ledger:
                    AnyView(LedgerFileRow(
                        entry: entry, group: group, suggestion: nil, viewModel: viewModel, onTouch: { _ in }
                    ))
                case .beforeAfter:
                    AnyView(BeforeAfterFileRow(file: .init(entry: entry, depth: 1), viewModel: viewModel))
                }
            }
        }

        private enum Spot {
            /// The box itself.
            case box
            /// Well past the box, on the file's name.
            case name
        }

        private func plan() async throws -> (MainViewModel, PlanGroup, PlanEntry) {
            let viewModel = MainViewModel(workflow: PreviewWorkflow())
            await viewModel.open(url: PreviewSamples.folder.url, origin: .fileImporter)
            while viewModel.isReadingFiles { await Task.yield() }
            let group = try #require(viewModel.plan?.groups.first)
            let entry = try #require(group.entries.first)
            try #require(entry.isSelected)
            return (viewModel, group, entry)
        }

        private func isTicked(_ entry: PlanEntry, in viewModel: MainViewModel) -> Bool {
            viewModel.plan?.allEntries.first { $0.id == entry.id }?.isSelected == true
        }

        /// Hosts one row in a window, finds its checkbox — the only 16-point button
        /// in it — and clicks relative to that.
        private func click(_ row: AnyView, at spot: Spot) throws {
            let frame = NSRect(x: 0, y: 0, width: 600, height: 60)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            let host = NSHostingView(rootView: row.frame(width: 600, height: 60))
            host.frame = frame
            window.contentView = host
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            settle(host)

            let boxes = checkboxes(in: host)
            try #require(boxes.count == 1)
            let box = boxes[0].convert(boxes[0].bounds, to: nil)
            let point = switch spot {
            case .box: NSPoint(x: box.midX, y: box.midY)
            case .name: NSPoint(x: box.maxX + 40, y: box.midY)
            }

            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type,
                    location: point,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0
                ))
                window.sendEvent(event)
                settle(host)
            }
        }

        private func checkboxes(in view: NSView) -> [NSButton] {
            let own = (view as? NSButton).map { $0.frame.size == CGSize(width: 16, height: 16) ? [$0] : [] } ?? []
            return own + view.subviews.flatMap(checkboxes(in:))
        }

        private func settle(_ host: NSView) {
            for _ in 0 ..< 4 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
    }
}
