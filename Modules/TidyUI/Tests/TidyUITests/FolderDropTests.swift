import AppKit
import SwiftUI
import Testing
import TidyDomain
@testable import TidyUI

/// A drag as AppKit hands one to its destination: a pasteboard, and the
/// operations the source allows. The ignore list's drop tests use it too.
final class StagedDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingSourceOperationMask: NSDragOperation

    @MainActor
    init(_ urls: [URL] = [], strings: [String] = [], allowing mask: NSDragOperation = .every) {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FolderDropTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL } + strings.map { $0 as NSString })
        draggingPasteboard = pasteboard
        draggingSourceOperationMask = mask
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation {
        get { .default }
        set {}
    }
    var animatesToDestination: Bool {
        get { false }
        set {}
    }
    var numberOfValidItemsForDrop: Int {
        get { 0 }
        set {}
    }
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

private let downloads = URL(filePath: "/Users/tester/Downloads", directoryHint: .isDirectory)
private let desktop = URL(filePath: "/Users/tester/Desktop", directoryHint: .isDirectory)

@MainActor
@Suite("A drag's answer, and what is taken from it")
struct FolderDropDecisionTests {
    @Test("A drag is answered with an operation it allows, preferring generic, then link, then copy")
    func answerIsOneTheDragAllows() {
        let cases: [(NSDragOperation, NSDragOperation)] = [
            (.every, .generic),
            ([.copy, .link, .generic, .move, .delete], .generic),
            ([.link, .delete], .link),
            ([.copy, .move], .copy),
            ([.copy], .copy)
        ]
        for (mask, expected) in cases {
            #expect(FolderDrop.operation(allowedBy: mask) == expected, "\(mask.rawValue)")
            #expect(mask.contains(FolderDrop.operation(allowedBy: mask)))
        }
    }

    /// A Finder sidebar item let go with "delete" is the sidebar item gone,
    /// and "move" asks the source to take the original away. Neither is an
    /// answer a folder dropped to be tidied should give.
    @Test("A drag that allows only moving or deleting is refused, never answered with either")
    func moveAndDeleteAreNeverTheAnswer() {
        let masks: [NSDragOperation] = [.delete, .move, [.move, .delete], .private, []]
        for mask in masks {
            let answer = FolderDrop.operation(allowedBy: mask)

            #expect(answer.isEmpty, "\(mask.rawValue)")
            #expect(!answer.contains(.delete))
            #expect(!answer.contains(.move))
        }
    }

    @Test("Folders on the pasteboard are read in the order they were dragged")
    func fileURLsInOrder() {
        let drag = StagedDrag([desktop, downloads])

        #expect(FolderDrop.hasFileURLs(on: drag.draggingPasteboard))
        #expect(FolderDrop.fileURLs(on: drag.draggingPasteboard).map(\.path) == [desktop.path, downloads.path])
    }

    @Test("Text, and a web address, are not folders to take")
    func nonFileContentIsNotTaken() {
        let text = StagedDrag(strings: ["/Users/tester/Downloads"])
        let web = StagedDrag([URL(string: "https://example.com/folder")!])

        #expect(!FolderDrop.hasFileURLs(on: text.draggingPasteboard))
        #expect(FolderDrop.fileURLs(on: text.draggingPasteboard).isEmpty)
        #expect(!FolderDrop.hasFileURLs(on: web.draggingPasteboard))
        #expect(FolderDrop.fileURLs(on: web.draggingPasteboard).isEmpty)
    }
}

@MainActor
@Suite("The main window as a drop target")
struct FolderDropWindowTests {
    /// A window with what it says recorded.
    private final class Recorder {
        var lit: [Bool] = []
        var dropped: [[URL]] = []
    }

    private func window() -> (FolderDropWindow, Recorder) {
        let window = FolderDropWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let recorder = Recorder()
        window.onTargetedChange = { recorder.lit.append($0) }
        window.onDrop = { recorder.dropped.append($0) }
        return (window, recorder)
    }

    @Test("A folder dragged over lights the window, answered with what the drag allows, and dims when it leaves")
    func overAndAway() {
        let (window, recorder) = window()
        let drag = StagedDrag([downloads], allowing: [.link, .delete])

        #expect(window.draggingEntered(drag) == .link)
        #expect(window.draggingUpdated(drag) == .link)
        window.draggingExited(drag)

        // Said once each way, not on every move of the pointer.
        #expect(recorder.lit == [true, false])
        #expect(recorder.dropped.isEmpty)
    }

    @Test("A folder dropped is handed over, and the window dims before it is")
    func dropped() {
        let (window, recorder) = window()
        let drag = StagedDrag([downloads, desktop])

        _ = window.draggingEntered(drag)
        #expect(window.prepareForDragOperation(drag))
        #expect(window.performDragOperation(drag))
        window.concludeDragOperation(drag)
        window.draggingEnded(drag)

        #expect(recorder.dropped.map { $0.map(\.path) } == [[downloads.path, desktop.path]])
        #expect(recorder.lit == [true, false])
    }

    /// The fault this window exists to fix: a drop that never arrives, with no
    /// "exited" to say the drag went away. However the drag ends, the window
    /// does not stay lit.
    @Test("A drag that ends without leaving or dropping still dims the window")
    func endedWithoutExitOrDrop() {
        let (window, recorder) = window()
        let drag = StagedDrag([downloads])

        _ = window.draggingEntered(drag)
        window.draggingEnded(drag)

        #expect(recorder.lit == [true, false])
        #expect(recorder.dropped.isEmpty)
    }

    @Test("A drag the window has to refuse never lights it, and a refused folder is reported")
    func refusedDragDoesNotLight() {
        let (window, recorder) = window()
        var refused: [NSDragOperation] = []
        window.onRefused = { refused.append($0) }
        let deleteOnly = StagedDrag([downloads], allowing: .delete)
        let text = StagedDrag(strings: ["hello"])

        #expect(window.draggingEntered(deleteOnly).isEmpty)
        #expect(window.draggingUpdated(deleteOnly).isEmpty)
        #expect(window.draggingEntered(text).isEmpty)
        window.draggingEnded(text)

        #expect(recorder.lit.isEmpty)
        // Once, on entering, and only for files: text is simply not ours.
        #expect(refused == [.delete])
    }

    @Test("A drop with nothing to take is refused, and hands nothing over")
    func emptyDropIsRefused() {
        let (window, recorder) = window()
        let text = StagedDrag(strings: ["hello"])

        #expect(!window.prepareForDragOperation(text))
        #expect(!window.performDragOperation(text))
        #expect(recorder.dropped.isEmpty)
    }

    @Test("A second drag after a dropped one lights the window again")
    func secondDrag() {
        let (window, recorder) = window()
        let first = StagedDrag([downloads])
        let second = StagedDrag([desktop])

        _ = window.draggingEntered(first)
        _ = window.performDragOperation(first)
        window.draggingEnded(first)
        _ = window.draggingEntered(second)
        window.draggingExited(second)

        #expect(recorder.lit == [true, false, true, false])
    }

    /// A view in the window registered for files would take every drag over
    /// it ahead of the window — which is what SwiftUI's `dropDestination` did.
    @Test("Nothing the main window draws takes file drags ahead of the window")
    func contentLeavesDragsToTheWindow() {
        let (window, _) = window()
        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        let host = NSHostingView(
            rootView: MainWindowView(viewModel: viewModel, historyViewModel: HistoryViewModel(workflow: PreviewWorkflow()))
        )
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        window.contentView = host
        for _ in 0 ..< 4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        func takingFiles(_ view: NSView) -> [NSView] {
            (view.registeredDraggedTypes.contains(.fileURL) ? [view] : []) + view.subviews.flatMap(takingFiles)
        }
        #expect(takingFiles(host).isEmpty)
    }

    @Test("Lit by the window, the view model says so, and stops saying so")
    func viewModelFollowsTheWindow() {
        let (window, _) = window()
        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        window.onTargetedChange = { viewModel.setDropTargeted($0) }
        let drag = StagedDrag([downloads])

        _ = window.draggingEntered(drag)
        #expect(viewModel.isDropTargeted)

        window.draggingEnded(drag)
        #expect(!viewModel.isDropTargeted)
    }
}
