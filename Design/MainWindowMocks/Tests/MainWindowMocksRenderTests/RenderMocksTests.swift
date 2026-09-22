import AppKit
import SwiftUI
import Testing
@testable import MainWindowMocks

/// Renders every mock to a PNG, in light and dark, so the designs can be
/// looked at rather than guessed at.
///
///     MOCK_RENDER_DIR=/some/dir xcrun swift test --package-path Design/MainWindowMocks
///
/// Skipped, not failed, when MOCK_RENDER_DIR is unset.
///
/// Offscreen capture cannot draw Liquid Glass, so the views are rendered with
/// `isSnapshotRendering` on, which swaps glass for a flat stand-in. Judge
/// layout, hierarchy, spacing, type and density from these; judge glass in
/// the Xcode canvas.
@Suite(.serialized)
@MainActor
struct RenderMocksTests {
    nonisolated static let outputDirectory = ProcessInfo.processInfo.environment["MOCK_RENDER_DIR"]

    @Test(
        "Render every mock in light and dark",
        .enabled(if: outputDirectory != nil, "Set MOCK_RENDER_DIR to render the mocks")
    )
    func renderAll() throws {
        let directory = URL(fileURLWithPath: try #require(Self.outputDirectory))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Optional: MOCK_ONLY=Ledger renders only the mocks whose name contains it.
        let only = ProcessInfo.processInfo.environment["MOCK_ONLY"].flatMap { $0.isEmpty ? nil : $0 }

        for screen in MockCatalog.all where only.map({ screen.id.contains($0) }) ?? true {
            for scheme in [ColorScheme.light, .dark] {
                let name = "\(screen.id)-\(scheme == .dark ? "dark" : "light").png"
                let png = try render(screen, scheme: scheme)
                try png.write(to: directory.appendingPathComponent(name))
            }
        }
    }

    private func render(_ screen: MockScreen, scheme: ColorScheme) throws -> Data {
        let frame = NSRect(origin: .zero, size: screen.size)
        // Borderless and ordered in, but never made key: an offscreen window
        // that the rest of the Mac never notices.
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        // window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))

        let root = screen.make()
            .environment(\.colorScheme, scheme)
            .environment(\.isSnapshotRendering, true)
            .frame(width: screen.size.width, height: screen.size.height)
        let host = NSHostingView(rootView: root)
        host.frame = frame
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        // Lists populate their rows over a pass or two of the run loop.
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        }
        host.layoutSubtreeIfNeeded()

        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
