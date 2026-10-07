import AppKit
import SwiftUI
import Testing
@testable import TidyUI

extension DrawnWindows {
    /// The chips' layout, measured in a real window: where each child lands and
    /// how big the whole flow says it is.
    @Suite("FlowLayout — chips in rows that wrap", .serialized)
    @MainActor
    struct FlowLayoutTests {
        @Test("Children that fit share one row, spaced as asked")
        func oneRow() {
            let flow = FlowMeasure.lay([size(50, 20), size(70, 20)], width: 300, spacing: 10)

            #expect(flow.frames == [rect(0, 0, 50, 20), rect(60, 0, 70, 20)])
            #expect(flow.size == size(300, 20))
        }

        @Test("A child that would overrun the width starts a row of its own, lineSpacing below")
        func wraps() {
            let flow = FlowMeasure.lay([size(100, 20), size(100, 20), size(100, 20)], width: 250, spacing: 10, lineSpacing: 6)

            #expect(flow.frames == [rect(0, 0, 100, 20), rect(110, 0, 100, 20), rect(0, 26, 100, 20)])
            #expect(flow.size.height == 46)
        }

        @Test("A row that fills the width exactly does not wrap; one point less and it does")
        func exactFit() {
            let exact = FlowMeasure.lay([size(100, 20), size(100, 20)], width: 210, spacing: 10)
            let short = FlowMeasure.lay([size(100, 20), size(100, 20)], width: 209, spacing: 10)

            #expect(exact.frames.map(\.minY) == [0, 0])
            #expect(short.frames.map(\.minY) == [0, 28])
        }

        @Test("A child wider than the flow keeps its size, alone on its row")
        func tooWide() {
            let flow = FlowMeasure.lay([size(40, 20), size(400, 20), size(40, 20)], width: 200, spacing: 10)

            #expect(flow.frames == [rect(0, 0, 40, 20), rect(0, 28, 400, 20), rect(0, 56, 40, 20)])
        }

        @Test("A row is as tall as its tallest child, and the rest sit centred in it")
        func verticalCentring() {
            let flow = FlowMeasure.lay([size(30, 10), size(30, 30), size(30, 20)], width: 300, spacing: 4)

            #expect(flow.frames == [rect(0, 10, 30, 10), rect(34, 0, 30, 30), rect(68, 5, 30, 20)])
            #expect(flow.size.height == 30)
        }

        @Test("Rows sit at the leading edge, the centre or the trailing edge, each on its own")
        func alignment() {
            let sizes = [size(100, 20), size(100, 20), size(60, 20)]

            let leading = FlowMeasure.lay(sizes, width: 250, spacing: 10, alignment: .leading)
            let centred = FlowMeasure.lay(sizes, width: 250, spacing: 10, alignment: .center)
            let trailing = FlowMeasure.lay(sizes, width: 250, spacing: 10, alignment: .trailing)

            #expect(leading.frames.map(\.minX) == [0, 110, 0])
            // Rows of 210 and of 60 in 250.
            #expect(centred.frames.map(\.minX) == [20, 130, 95])
            #expect(trailing.frames.map(\.minX) == [40, 150, 190])
        }

        @Test("Offered no width, it lays everything in one row and is as wide as that row")
        func idealSize() {
            let flow = FlowMeasure.lay([size(50, 20), size(70, 24)], width: nil, spacing: 10)

            #expect(flow.frames.map(\.minY) == [2, 0])
            #expect(flow.size == size(130, 24))
        }

        @Test("Offered as much width as it likes, it is as wide as its one row, never infinite")
        func infiniteOffer() {
            let layout = FlowLayout(spacing: 10)

            let measured = layout.size(fitting: [size(50, 20), size(70, 24)], proposedWidth: .infinity)

            #expect(measured == size(130, 24))
            #expect(layout.size(fitting: [], proposedWidth: .infinity) == .zero)
        }

        @Test("Measured without a window, it agrees with the window on width and wrapping")
        func measuredDirectly() {
            let layout = FlowLayout(spacing: 10, lineSpacing: 6)
            let sizes = [size(100, 20), size(100, 20), size(100, 20)]

            #expect(layout.size(fitting: sizes, proposedWidth: 250) == size(250, 46))
            #expect(layout.size(fitting: sizes, proposedWidth: nil) == size(320, 20))
            // Narrower than any child: one to a row, at the width offered.
            #expect(layout.size(fitting: sizes, proposedWidth: 50) == size(50, 72))
        }

        @Test("With nothing in it, it takes no height")
        func empty() {
            let flow = FlowMeasure.lay([], width: 200)

            #expect(flow.frames.isEmpty)
            #expect(flow.size == size(200, 0))
        }

        @Test("Its defaults space children by eight points, both ways")
        func defaults() {
            let layout = FlowLayout()

            #expect(layout.spacing == 8)
            #expect(layout.lineSpacing == 8)
        }

        private func size(_ width: CGFloat, _ height: CGFloat) -> CGSize {
            CGSize(width: width, height: height)
        }

        private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: x, y: y, width: width, height: height)
        }
    }
}

/// Lays fixed-size children out in a `FlowLayout` inside a real window and
/// reads back where each landed, relative to the flow.
@MainActor
private final class FlowMeasure {
    var frames: [Int: CGRect] = [:]
    var size: CGSize = .zero

    struct Result {
        let frames: [CGRect]
        let size: CGSize
    }

    /// - Parameter width: the width offered to the flow, or nil to ask for
    ///   its ideal size.
    static func lay(
        _ sizes: [CGSize],
        width: CGFloat?,
        spacing: CGFloat = 8,
        lineSpacing: CGFloat = 8,
        alignment: HorizontalAlignment = .leading
    ) -> Result {
        let measure = FlowMeasure()
        let flow = FlowLayout(spacing: spacing, lineSpacing: lineSpacing, alignment: alignment) {
            ForEach(sizes.indices, id: \.self) { index in
                Color.clear
                    .frame(width: sizes[index].width, height: sizes[index].height)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("flow")) } action: {
                        measure.frames[index] = $0
                    }
            }
        }
        .coordinateSpace(.named("flow"))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { measure.size = $0 }

        let content = Group {
            if let width {
                flow.frame(width: width)
            } else {
                flow.fixedSize()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        let frame = NSRect(x: 0, y: 0, width: 800, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let host = NSHostingView(rootView: content)
        host.frame = frame
        window.contentView = host
        window.orderFrontRegardless()
        for _ in 0 ..< 2 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date())
        }
        window.orderOut(nil)
        window.contentView = nil
        window.close()

        return Result(frames: sizes.indices.compactMap { measure.frames[$0] }, size: measure.size)
    }
}
