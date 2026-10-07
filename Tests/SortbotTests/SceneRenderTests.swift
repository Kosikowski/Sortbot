import AppKit
import SwiftUI
import Testing
import TidyDomain
import TidyPersistence
import TidyUI
@testable import Sortbot

/// A view hosted in a borderless window far off screen, never made key.
///
/// Its buttons are found by the key-view stand-ins SwiftUI puts in the view
/// tree for each control, since an offscreen hosting view publishes no
/// accessibility tree unless asked to — which only the labels are read for.
@MainActor
private final class Stage {
    let window: NSWindow
    let host: NSView

    init(_ view: some View, size: CGSize) {
        let frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = frame
        window.contentView = host
        window.orderFrontRegardless()
        self.host = host
        settle()
    }

    func settle() {
        for _ in 0 ..< 4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func close() {
        window.orderOut(nil)
    }

    /// Every control, top of the window first, then left to right.
    var controls: [NSView] {
        func all(_ view: NSView) -> [NSView] {
            let own = String(describing: type(of: view)).contains("KeyViewProxy") ? [view] : []
            return own + view.subviews.flatMap(all)
        }
        return all(host).sorted {
            let left = $0.convert($0.bounds, to: nil)
            let right = $1.convert($1.bounds, to: nil)
            return abs(left.midY - right.midY) > 4 ? left.midY > right.midY : left.midX < right.midX
        }
    }

    /// The labels VoiceOver is given, read from the accessibility tree.
    ///
    /// SwiftUI builds that tree only for an app something is reading with,
    /// which is what the attribute set here tells it; put back afterwards so
    /// the other tests run as they would alone.
    var accessibilityLabels: [String] {
        Self.exposeAccessibility(true)
        defer { Self.exposeAccessibility(false) }
        settle()
        var queue: [Any] = [host]
        var labels: [String] = []
        var index = 0
        while index < queue.count, index < 2_000 {
            defer { index += 1 }
            guard let element = queue[index] as? NSObject else { continue }
            labels += ["accessibilityLabel", "accessibilityTitle"]
                .compactMap { Self.ask(element, $0) as? String }
                .filter { !$0.isEmpty }
            queue += (Self.ask(element, "accessibilityChildren") as? [Any]) ?? []
        }
        return labels
    }

    private static func exposeAccessibility(_ isExposed: Bool) {
        _ = NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"),
            with: NSNumber(value: isExposed),
            with: "AXEnhancedUserInterface"
        )
    }

    /// SwiftUI's own elements answer the informal protocol only, so they are
    /// asked by selector rather than cast.
    private static func ask(_ object: NSObject, _ key: String) -> Any? {
        let selector = NSSelectorFromString(key)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    func click(_ control: NSView) throws {
        let frame = control.convert(control.bounds, to: nil)
        let point = NSPoint(x: frame.midX, y: frame.midY)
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
            settle()
        }
    }
}

/// What the menu's buttons asked for.
@MainActor
private final class MenuActions {
    var opened: [FolderID] = []
    var windowOpened = 0
    var quit = 0
}

@MainActor
private func menu(_ model: MenuBarViewModel, _ actions: MenuActions) -> MenuBarContentView {
    MenuBarContentView(
        viewModel: model,
        openMainWindow: { actions.windowOpened += 1 },
        openFolder: { actions.opened.append($0) },
        quit: { actions.quit += 1 }
    )
}

private func recent(_ name: String, lost: Bool = false) -> RecentFolder {
    RecentFolder(id: FolderID(), displayName: name, path: "/Users/tester/\(name)", hasLostAccess: lost)
}

/// The Settings button opens the running app's own settings window, so it is
/// never clicked here; it is always the last control but one.
@MainActor
@Suite("The menu bar's window", .serialized)
struct MenuBarContentViewTests {
    private let size = CGSize(width: 280, height: 320)

    @Test("With nothing to list, the menu offers the window, and Quit quits")
    func emptyMenu() throws {
        let actions = MenuActions()
        let stage = Stage(menu(MenuBarViewModel(), actions), size: size)
        defer { stage.close() }

        let controls = stage.controls
        // Open Sortbot, Settings, Quit.
        try #require(controls.count == 3)

        try stage.click(controls[0])
        #expect(actions.windowOpened == 1)

        try stage.click(controls[2])
        #expect(actions.quit == 1)
        #expect(actions.opened.isEmpty)
    }

    @Test("Each folder's Preview opens that folder, and the window is offered besides")
    func previewOpensTheFolder() throws {
        let downloads = recent("Downloads")
        let desktop = WatchedFolderStatus(id: FolderID(), displayName: "Desktop", readyCount: 3, waitingCount: 1)
        let actions = MenuActions()
        let stage = Stage(menu(MenuBarViewModel(statuses: [desktop], recentFolders: [downloads]), actions), size: size)
        defer { stage.close() }

        let controls = stage.controls
        // A Preview per folder, then Open Sortbot, Settings, Quit.
        try #require(controls.count == 5)

        try stage.click(controls[1])
        try stage.click(controls[0])
        #expect(actions.opened == [desktop.id, downloads.id])
        #expect(actions.windowOpened == 0)

        try stage.click(controls[2])
        #expect(actions.windowOpened == 1)
    }

    /// VoiceOver reads a button out of its row, and "Preview…, Preview…" said
    /// nothing about which folder each would open.
    @Test("Each folder's Preview names the folder it opens, for VoiceOver")
    func previewNamesItsFolder() throws {
        let downloads = recent("Downloads")
        let desktop = WatchedFolderStatus(id: FolderID(), displayName: "Desktop", readyCount: 3, waitingCount: 1)
        let stage = Stage(
            menu(MenuBarViewModel(statuses: [desktop], recentFolders: [downloads]), MenuActions()),
            size: size
        )
        defer { stage.close() }

        let labels = stage.accessibilityLabels
        #expect(labels.contains("Preview “Desktop”…"))
        #expect(labels.contains("Preview “Downloads”…"))
        #expect(!labels.contains("Preview…"))
    }

    /// The case that left the window unreachable: every row quiet or shut,
    /// no Dock icon, and nothing in the popover that opened the window.
    @Test("A folder that could only fail, or has nothing ready, offers no Preview, and the window is still offered")
    func nothingToPreview() throws {
        let lost = recent("Downloads", lost: true)
        let quiet = WatchedFolderStatus(id: FolderID(), displayName: "Desktop", readyCount: 0, waitingCount: 2)
        let actions = MenuActions()
        let stage = Stage(menu(MenuBarViewModel(statuses: [quiet], recentFolders: [lost]), actions), size: size)
        defer { stage.close() }

        let controls = stage.controls
        // Open Sortbot, Settings and Quit: two folders listed, neither with a Preview.
        try #require(controls.count == 3)

        try stage.click(controls[0])
        #expect(actions.windowOpened == 1)
        #expect(actions.opened.isEmpty)
    }
}

@MainActor
private final class RootRequests {
    var count = 0
}

@MainActor
@Suite("The settings window's host", .serialized, .timeLimit(.minutes(1)))
struct SettingsHostViewTests {
    /// The root may not exist yet when Settings is first opened from the
    /// menu bar; the window waits for it rather than failing.
    @Test("Settings wait for the root, ask for it once, and open on its settings")
    func waitsForTheRoot() async throws {
        let harness = try CompositionHarness(
            state: AppState(customRules: ShippedRules.all, folders: [CompositionHarness.folder("/Users/tester/Downloads")]),
            scenario: CompositionHarness.nothingBought
        )
        let requests = RootRequests()
        let composition = harness.composition!
        let stage = Stage(
            SettingsHostView(composition: {
                requests.count += 1
                return composition
            }),
            size: CGSize(width: 640, height: 540)
        )
        defer { stage.close() }
        let loadingControls = stage.controls.count

        await settle(stage) { requests.count == 1 && stage.controls.count > loadingControls }

        stage.settle()
        #expect(requests.count == 1)
    }

    #if DEBUG
    @Test("Settings › StoreKit reads the free tidies and the store's answer as soon as it opens")
    func storeKitTabRefreshes() async throws {
        var state = AppState(customRules: ShippedRules.all)
        state.storedFreeTidies = [UUID(), UUID()]
        let harness = try CompositionHarness(state: state, scenario: CompositionHarness.nothingBought)
        let composition = harness.composition!
        composition.settingsNavigator.tab = .testing
        let stage = Stage(
            SettingsHostView(composition: { composition }),
            size: CGSize(width: 640, height: 540)
        )
        defer { stage.close() }

        await settle(stage) { composition.storeKitTesting.access != nil }

        #expect(composition.storeKitTesting.freeTidiesUsed == 2)
        #expect(composition.storeKitTesting.access == .free(remaining: TidyAccess.freeTidies - 2))
    }
    #endif

    /// Lets the view's tasks run between layout passes until `condition`.
    private func settle(_ stage: Stage, until condition: () -> Bool) async {
        while !condition() {
            stage.settle()
            await Task.yield()
        }
    }
}
