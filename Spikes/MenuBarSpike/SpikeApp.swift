// Day-1 architecture spike (throwaway — see docs/05-technical-foundations.md §3).
//
// Answers three runtime questions that documentation cannot settle and whose
// failure would force a scene-architecture change in TidyFolder:
//   1. Does .accessory <-> .regular switching work alongside a live MenuBarExtra,
//      and does the main menu populate after the switch?
//   2. Does openWindow, called while the app is .accessory, both open AND front
//      the window — or is NSApp.activate() required?
//   3. What does SMAppService.mainApp.register()/.status actually do for a build
//      outside /Applications?
//
// The app runs the probes unattended, writes a JSON report, and terminates.
// A watchdog guarantees a report even if a probe stalls.

import AppKit
import ServiceManagement
import SwiftUI

@main
struct MenuBarSpikeApp: App {
    @NSApplicationDelegateAdaptor(SpikeAppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        // App-level capture: proves whether openWindow is obtainable without any
        // view having appeared, which is the real app's situation at launch.
        let _ = ProbeCoordinator.shared.captureOpenWindow(openWindow)

        MenuBarExtra("TidyFolder Spike", systemImage: "folder") {
            VStack(alignment: .leading) {
                Text("Spike panel")
                Button("No-op") {}
            }
            .padding()
        }
        .menuBarExtraStyle(.window)

        // Mirrors the real app's main window: must NOT appear at launch.
        WindowGroup(id: "main") {
            Text("TidyFolder main window stand-in")
                .frame(width: 420, height: 260)
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // Exists so a view can hand the openWindow action to the coordinator;
        // the real app gets it from the MenuBarExtra panel the same way.
        Window("Spike Probe Runner", id: "probe") {
            ProbeRunnerView()
        }
        .restorationBehavior(.disabled)
    }
}

struct ProbeStep: Codable {
    var name: String
    var notes: [String: String]
    var windows: [String]
}

struct ProbeReport: Codable {
    var bundlePath: String
    var completed: Bool
    var steps: [ProbeStep]
}

@MainActor
final class ProbeCoordinator {
    static let shared = ProbeCoordinator()

    private var steps: [ProbeStep] = []
    private var openWindow: OpenWindowAction?
    private var finished = false

    func captureOpenWindow(_ action: OpenWindowAction) {
        guard openWindow == nil else { return }
        openWindow = action
    }

    func run() async {
        record("01-at-launch-before-activation")

        // The probe window's content only instantiates once something is on
        // screen; activating is what lets us capture the openWindow action.
        NSApp.activate()
        await settle()
        record("02-after-launch-activation")

        let captured = await waitForOpenWindowCapture()

        NSApp.setActivationPolicy(.accessory)
        await settle()
        record("03-forced-accessory", extra: ["openWindowCaptured": String(captured)])

        if let openWindow {
            openWindow(id: "main")
            await settle()
            record("04-openWindow-while-accessory")

            NSApp.activate()
            await settle()
            record("05-after-NSApp-activate")

            spawnedWindow()?.makeKeyAndOrderFront(nil)
            await settle()
            record("06-after-makeKeyAndOrderFront")

            // The candidate recipe for the real app: raise the policy first, then
            // activate, then front the window.
            NSApp.setActivationPolicy(.regular)
            await settle()
            NSApp.activate()
            spawnedWindow()?.makeKeyAndOrderFront(nil)
            await settle()
            record("07-regular-then-activate-then-front")
        } else {
            record("04-SKIPPED-openWindow-not-captured")
        }

        NSApp.setActivationPolicy(.accessory)
        await settle()
        record("08-back-to-accessory")

        steps.append(loginItemProbe())

        finish(completed: true)
    }

    func startWatchdog() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(45))
            guard !finished else { return }
            record("99-watchdog-timeout")
            finish(completed: false)
        }
    }

    private func waitForOpenWindowCapture() async -> Bool {
        for _ in 0 ..< 20 {
            if openWindow != nil { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return openWindow != nil
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(700))
    }

    private func spawnedWindow() -> NSWindow? {
        NSApp.windows.first { ($0.identifier?.rawValue ?? "").hasPrefix("main-AppWindow") }
    }

    private func record(_ name: String, extra: [String: String] = [:]) {
        let mainWindow = spawnedWindow()
        var notes: [String: String] = [
            "activationPolicy": String(describing: NSApp.activationPolicy()),
            "appIsActive": String(NSApp.isActive),
            "mainMenuItemCount": String(NSApp.mainMenu?.items.count ?? -1),
            "mainMenuTitles": (NSApp.mainMenu?.items.map(\.title) ?? []).joined(separator: "|"),
            "mainWindowExists": String(mainWindow != nil),
            "mainWindowVisible": String(mainWindow?.isVisible ?? false),
            "mainWindowIsKey": String(mainWindow?.isKeyWindow ?? false),
            "windowCount": String(NSApp.windows.count),
        ]
        notes.merge(extra) { _, new in new }
        steps.append(ProbeStep(name: name, notes: notes, windows: windowSummaries()))
    }

    private func windowSummaries() -> [String] {
        NSApp.windows.map { window in
            let identifier = window.identifier?.rawValue ?? "nil"
            return "title='\(window.title)' id='\(identifier)' class=\(type(of: window)) "
                + "visible=\(window.isVisible) key=\(window.isKeyWindow)"
        }
    }

    private func loginItemProbe() -> ProbeStep {
        var notes: [String: String] = [:]
        let service = SMAppService.mainApp

        notes["statusBefore"] = String(describing: service.status)
        notes["bundleInApplications"] = String(Bundle.main.bundlePath.hasPrefix("/Applications"))

        do {
            try service.register()
            notes["registerResult"] = "succeeded"
            notes["statusAfterRegister"] = String(describing: service.status)

            // Immediately undo: a throwaway bundle must not linger in Login Items.
            do {
                try service.unregister()
                notes["unregisterResult"] = "succeeded"
            } catch {
                notes["unregisterResult"] = "FAILED: \(error)"
            }
            notes["statusAfterUnregister"] = String(describing: service.status)
        } catch {
            notes["registerResult"] = "threw"
            notes["registerErrorDetail"] = String(describing: error)
            notes["statusAfterFailedRegister"] = String(describing: service.status)
        }

        return ProbeStep(name: "09-SMAppService", notes: notes, windows: [])
    }

    private func finish(completed: Bool) {
        guard !finished else { return }
        finished = true

        let report = ProbeReport(
            bundlePath: Bundle.main.bundlePath,
            completed: completed,
            steps: steps
        )
        let path = ProcessInfo.processInfo.environment["SPIKE_OUTPUT"]
            ?? NSTemporaryDirectory().appending("spike-report.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }
}

final class SpikeAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            ProbeCoordinator.shared.startWatchdog()
            Task { await ProbeCoordinator.shared.run() }
        }
    }
}

struct ProbeRunnerView: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("Running probes…")
            .frame(width: 320, height: 100)
            .onAppear { ProbeCoordinator.shared.captureOpenWindow(openWindow) }
    }
}
