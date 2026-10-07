import AppKit
import SwiftUI
import Testing
@testable import TidyUI

extension DrawnWindows {
    /// A list of failures in a receipt: as tall as it is, up to a cap, and
    /// scrolling past it — whatever room the screen has around it.
    @Suite("BoundedScroll — as tall as its content, up to a cap", .serialized)
    @MainActor
    struct BoundedScrollTests {
        /// The box's height, laid out in a window with far more room than it
        /// needs, a flexible neighbour below it as the receipt's list is.
        private func height(lines: Int, cap: CGFloat, passes: Int = 4) -> CGFloat {
            let measured = Measured()
            let view = VStack(spacing: 0) {
                BoundedScroll(maxHeight: cap) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0 ..< lines, id: \.self) { _ in
                            Color.clear.frame(width: 100, height: 20)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured.height = $0 }
                Color.clear.frame(maxHeight: .infinity)
            }
            .frame(width: 300, height: 600)

            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 300, height: 600)
            window.contentView = host
            window.orderFrontRegardless()
            for _ in 0 ..< passes {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date())
            }
            window.orderOut(nil)
            window.contentView = nil
            return measured.height
        }

        @Test("Two lines take the height of two lines, not the cap, with room to spare around them")
        func shortContent() {
            #expect(height(lines: 2, cap: 132) == 40)
        }

        /// Measured and set a pass later, the box was drawn at the cap first
        /// and then shrank: an empty box for a moment, and in a snapshot.
        @Test("The first layout pass already has the content's height")
        func firstPass() {
            #expect(height(lines: 2, cap: 132, passes: 1) == 40)
        }

        @Test("More than fits takes the cap, and scrolls within it")
        func longContent() {
            #expect(height(lines: 30, cap: 132) == 132)
        }

        @Test("Exactly the cap's worth takes the cap")
        func exactContent() {
            #expect(height(lines: 6, cap: 120) == 120)
        }
    }
}

@MainActor
private final class Measured {
    var height: CGFloat = 0
}
