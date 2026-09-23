import AppKit
import SwiftUI
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Renders the Workbench preview with each part of the sidebar selected, which
/// the whole-window renders cannot reach: they open on the review queue.
///
///     TIDYUI_RENDER_DIR=/some/dir xcrun swift test --package-path Modules/TidyUI \
///         --filter WorkbenchRenderTests
///
/// Runs when `TIDYUI_RENDER_LAYOUT` is unset, empty or `workbench`, and is
/// skipped when `TIDYUI_RENDER_DIR` is unset. Uses the same flat stand-ins as
/// `RenderWindowTests`.
@Suite(.serialized)
@MainActor
struct WorkbenchRenderTests {
    nonisolated static let directory = ProcessInfo.processInfo.environment["TIDYUI_RENDER_DIR"]
    nonisolated static let isEnabled = directory != nil
        && ["", MainWindowLayout.workbench.rawValue].contains(
            ProcessInfo.processInfo.environment["TIDYUI_RENDER_LAYOUT"] ?? ""
        )

    @Test(
        "Render the Workbench preview with each selection",
        .enabled(if: isEnabled, "Set TIDYUI_RENDER_DIR to render the Workbench")
    )
    func renderSelections() async throws {
        let directory = URL(fileURLWithPath: try #require(Self.directory))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        await viewModel.open(url: PreviewSamples.folder.url, origin: .fileImporter)
        while viewModel.isReadingFiles { await Task.yield() }
        let groups = try #require(viewModel.plan?.groups)

        var selections: [(String, WorkbenchSelection)] = [
            ("unsorted", .unsorted),
            ("skipped", .skipped)
        ]
        for group in groups {
            let name = group.title.lowercased().filter(\.isLetter)
            selections.append((name, .group(group.id)))
        }

        for (name, selection) in selections {
            for scheme in [ColorScheme.light, .dark] {
                let appearance = scheme == .dark ? "dark" : "light"
                let file = "workbench-4-preview-\(name)-\(appearance).png"
                try render(viewModel, selection: selection, scheme: scheme)
                    .write(to: directory.appending(path: file))
            }
        }
    }

    private func render(
        _ viewModel: MainViewModel,
        selection: WorkbenchSelection,
        scheme: ColorScheme
    ) throws -> Data {
        let size = MainWindowLayout.workbench.idealSize
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))

        let root = WorkbenchWindowContent(viewModel: viewModel, selection: selection)
            .environment(\.colorScheme, scheme)
            .environment(\.isSnapshotRendering, true)
            .frame(width: size.width, height: size.height)
            .background(Theme.windowBackground)

        let host = NSHostingView(rootView: root)
        host.frame = frame
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        for _ in 0 ..< 6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        }
        host.layoutSubtreeIfNeeded()

        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
