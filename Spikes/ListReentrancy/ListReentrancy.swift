// A plain SwiftUI List, with nothing of Sortbot's in it, that makes AppKit log
//
//   WARNING: Application performed a reentrant operation in its NSTableView
//   delegate. This warning will become an assert in the future.
//
// Found in Sortbot's Classic and Workbench layouts, whose plans were SwiftUI
// Lists; every list of files in the app is a LazyVStack since. The stack, taken at the NSLog, has no app code in it: SwiftUI's
// OutlineListCoordinator.diffRows calls -[NSTableView endUpdates]; keeping the
// top row in place asks -rowAtPoint:, which caches row heights; caching them
// adjusts the table's size, and sizing it asks for the total height — which
// caches row heights again, inside the first caching.
//
// What it takes, measured on macOS 26 with this program:
// - enough rows arriving in one update: 200 never did it, 250 always did,
//   whether every row is one line or some are two;
// - nothing else. List style, section headers, a safe-area bar, the
//   accessibility tree and a minimum row height change nothing. In Sortbot's
//   tests a list that grew while its existing rows stayed in place did not do
//   it, and one whose rows were all replaced did.
//
// A LazyVStack, which no NSTableView backs, never logs it: Sortbot's four
// layouts draw their files in one, and a drawing test fails if any logs it.
//
// Run with ./run.sh. It prints the warning, if AppKit logs it, and says so.

import AppKit
import SwiftUI

@MainActor
@Observable
final class Rows {
    var names: [String] = []
}

struct RowsView: View {
    let rows: Rows

    var body: some View {
        List(rows.names, id: \.self) { name in
            Text(name)
        }
    }
}

@main
@MainActor
enum ListReentrancy {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let rows = Rows()
        let window = NSWindow(
            contentRect: NSRect(x: 200, y: 200, width: 640, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "List reentrancy"
        window.contentView = NSHostingView(rootView: RowsView(rows: rows))
        window.makeKeyAndOrderFront(nil)
        app.activate()

        // Rows in one update, once the empty list is on screen: 400 unless
        // the first argument says how many.
        let count = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 400
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            FileHandle.standardError.write(Data("== \(count) rows arrive ==\n".utf8))
            rows.names = (0 ..< count).map { "File \($0)" }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            app.terminate(nil)
        }
        app.run()
    }
}
