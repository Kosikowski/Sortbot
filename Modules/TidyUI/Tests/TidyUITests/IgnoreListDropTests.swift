import AppKit
import Testing
@testable import TidyUI

private let report = URL(filePath: "/Users/tester/Downloads/report.pdf")
private let invoices = URL(filePath: "/Users/tester/Downloads/Invoices", directoryHint: .isDirectory)

/// The ignore list's drop target, apart from the window: what it answers a
/// drag with, what it hands on, and the access it gives back.
@MainActor
@Suite("The ignore list as a drop target")
struct IgnoreListDropTests {
    /// What the target handed on, and which URLs it gave the access of back.
    private final class Recorder {
        var dropped: [[URL]] = []
        var givenBack: [URL] = []
    }

    private func target() -> (IgnoreListDropView, Recorder) {
        let view = IgnoreListDropView()
        let recorder = Recorder()
        view.onDrop = { recorder.dropped.append($0) }
        view.relinquish = { recorder.givenBack.append($0) }
        return (view, recorder)
    }

    /// A folder dragged out of the Finder's sidebar offers no copy, and
    /// SwiftUI answered every drag with one: the drop was refused, and the
    /// Finder removed the sidebar item.
    @Test("A drag of files is answered with an operation it allows, and never with move or delete")
    func answerIsOneTheDragAllows() {
        let (view, _) = target()

        #expect(view.draggingEntered(StagedDrag([invoices], allowing: [.link, .delete])) == .link)
        #expect(view.draggingUpdated(StagedDrag([report], allowing: [.copy, .move])) == .copy)
        #expect(view.draggingEntered(StagedDrag([report])) == .generic)
        #expect(view.draggingEntered(StagedDrag([report], allowing: [.move, .delete])).isEmpty)
    }

    @Test("Text, and a web address, are not files to take")
    func nonFileContentIsRefused() {
        let (view, recorder) = target()
        let text = StagedDrag(strings: ["report.pdf"])
        let web = StagedDrag([URL(string: "https://example.com/report.pdf")!])

        #expect(view.draggingEntered(text).isEmpty)
        #expect(view.draggingEntered(web).isEmpty)
        #expect(!view.prepareForDragOperation(text))
        #expect(!view.performDragOperation(text))
        #expect(recorder.dropped.isEmpty)
        #expect(recorder.givenBack.isEmpty)
    }

    /// A dropped URL arrives with its security scope started, and the list
    /// keeps only where the file is. Without one stop each, every file ever
    /// dropped here held a scope open toward the system's cap.
    @Test("Each dropped file's access is given back once, and where it is handed on, in order")
    func everyScopeIsGivenBackOnce() {
        let (view, recorder) = target()
        let drag = StagedDrag([report, invoices], allowing: .generic)

        #expect(view.prepareForDragOperation(drag))
        #expect(view.performDragOperation(drag))

        #expect(recorder.givenBack.map(\.path) == [report.path, invoices.path])
        #expect(recorder.dropped.map { $0.map(\.path) } == [[report.path, invoices.path]])
    }

    @Test("What is handed on is the file's place alone, read from its path")
    func locationsArePlainPaths() {
        var givenBack: [URL] = []
        let spaced = URL(filePath: "/Users/tester/Downloads/Q3 report – draft.pdf")

        let locations = IgnoreListDropView.locations(of: [spaced, report]) { givenBack.append($0) }

        #expect(locations.map(\.path) == [spaced.path, report.path])
        #expect(locations.allSatisfy { $0.isFileURL })
        #expect(givenBack == [spaced, report])
    }

    @Test("Nothing dropped, nothing given back")
    func nothingDropped() {
        var givenBack: [URL] = []

        #expect(IgnoreListDropView.locations(of: []) { givenBack.append($0) }.isEmpty)
        #expect(givenBack.isEmpty)
    }

    /// Laid over the rows, it must not take their clicks: AppKit finds a
    /// drag's destination by the types a view registered for, and a click's by
    /// `hitTest(_:)`, which this answers no to.
    @Test("Clicks go past it, while it stays registered for files")
    func clicksGoPast() {
        let (view, _) = target()
        view.frame = NSRect(x: 0, y: 0, width: 200, height: 40)

        #expect(view.hitTest(NSPoint(x: 100, y: 20)) == nil)
        #expect(view.registeredDraggedTypes.contains(.fileURL))
    }
}
