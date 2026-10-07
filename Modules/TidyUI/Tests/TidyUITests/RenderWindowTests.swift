import AppKit
import SwiftUI
import Testing
import TidyApplication
@testable import TidyUI

/// Renders the main window to PNG in every layout and state, light and dark, so
/// a layout can be looked at rather than guessed at.
///
///     TIDYUI_RENDER_DIR=/some/dir xcrun swift test --package-path Modules/TidyUI \
///         --filter RenderWindowTests
///
/// `TIDYUI_RENDER_LAYOUT=ledger` (a `MainWindowLayout` raw value) renders only
/// that layout. `TIDYUI_RENDER_SIZE=780x520` renders every layout at that size
/// instead of the one it was designed at, and adds the size to each file name.
/// Skipped, not failed, when `TIDYUI_RENDER_DIR` is unset.
///
/// Offscreen capture cannot draw Liquid Glass, so the window is rendered with
/// `isSnapshotRendering` on, which swaps the glass for a flat stand-in. Judge
/// layout, hierarchy, spacing and type here; judge glass in the Xcode canvas.
/// The window's title bar and toolbar are not part of the view and are not
/// drawn.
@Suite(.serialized)
@MainActor
struct RenderWindowTests {
    nonisolated static let directory = ProcessInfo.processInfo.environment["TIDYUI_RENDER_DIR"]
    nonisolated static let onlyLayout = ProcessInfo.processInfo.environment["TIDYUI_RENDER_LAYOUT"]
    nonisolated static let size: CGSize? = ProcessInfo.processInfo.environment["TIDYUI_RENDER_SIZE"]
        .flatMap { value in
            let sides = value.split(separator: "x").compactMap { Double($0) }
            return sides.count == 2 ? CGSize(width: sides[0], height: sides[1]) : nil
        }

    @Test(
        "Render the main window in every layout and state",
        .enabled(if: directory != nil, "Set TIDYUI_RENDER_DIR to render the window")
    )
    func renderAll() async throws {
        let directory = URL(fileURLWithPath: try #require(Self.directory))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for layout in MainWindowLayout.allCases
        where Self.onlyLayout.map({ $0.isEmpty || $0 == layout.rawValue }) ?? true {
            for (index, stage) in MainWindowPreview.Stage.allCases.enumerated() {
                let viewModel = await model(in: stage)
                for scheme in [ColorScheme.light, .dark] {
                    let appearance = scheme == .dark ? "dark" : "light"
                    let sized = Self.size.map { "-\(Int($0.width))x\(Int($0.height))" } ?? ""
                    let name = "\(layout.rawValue)\(sized)-\(index + 1)-\(stage)-\(appearance).png"
                    try render(viewModel, layout: layout, scheme: scheme)
                        .write(to: directory.appending(path: name))
                }
            }
        }
    }

    /// Walks a view model into a state with awaits. The previews walk it from a
    /// `.task`, which never runs here: the test holds the main actor.
    private func model(in stage: MainWindowPreview.Stage) async -> MainViewModel {
        let folder = PreviewSamples.folder.url
        switch stage {
        case .drop, .dragging:
            let viewModel = MainViewModel(workflow: PreviewWorkflow())
            await viewModel.refreshRecentFolders()
            if stage == .dragging { viewModel.setDropTargeted(true) }
            return viewModel
        case .scanning:
            let viewModel = MainViewModel(workflow: PreviewWorkflow(stall: .opening))
            Task { await viewModel.open(url: folder, origin: .fileImporter) }
            while case .drop = viewModel.state { await Task.yield() }
            return viewModel
        case .preview:
            let viewModel = MainViewModel(workflow: PreviewWorkflow())
            await viewModel.open(url: folder, origin: .fileImporter)
            while viewModel.isReadingFiles { await Task.yield() }
            return viewModel
        case .tidying:
            let viewModel = MainViewModel(workflow: PreviewWorkflow(stall: .tidying))
            await viewModel.open(url: folder, origin: .fileImporter)
            Task { await viewModel.tidy() }
            while case .preview = viewModel.state { await Task.yield() }
            return viewModel
        case .done, .undone, .partlyUndone:
            let viewModel = MainViewModel(workflow: PreviewWorkflow(undoesPartly: stage == .partlyUndone))
            await viewModel.open(url: folder, origin: .fileImporter)
            await viewModel.tidy()
            if stage != .done { await viewModel.undo() }
            return viewModel
        case .failure:
            let workflow = PreviewWorkflow(failure: TidyError.folderRefused(.systemLocation))
            let viewModel = MainViewModel(workflow: workflow)
            await viewModel.open(url: folder, origin: .fileImporter)
            return viewModel
        }
    }

    private func render(
        _ viewModel: MainViewModel,
        layout: MainWindowLayout,
        scheme: ColorScheme
    ) throws -> Data {
        let size = Self.size ?? layout.idealSize
        let frame = NSRect(origin: .zero, size: size)
        let defaults = UserDefaults(suiteName: "TidyUI.render.\(layout.rawValue)") ?? .standard
        defaults.set(layout.rawValue, forKey: MainWindowLayout.storageKey)

        // Borderless, far off screen, never made key.
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))

        let root = MainWindowView(
            viewModel: viewModel,
            historyViewModel: HistoryViewModel(workflow: PreviewWorkflow())
        )
        .defaultAppStorage(defaults)
        .environment(\.colorScheme, scheme)
        .environment(\.isSnapshotRendering, true)
        .frame(width: size.width, height: size.height)
        .background(Theme.windowBackground)

        let host = NSHostingView(rootView: root)
        host.frame = frame
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        // Lists and tables fill in their rows over a few passes.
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
