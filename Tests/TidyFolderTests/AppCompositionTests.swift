import Foundation
import Testing
@testable import TidyFolder

/// The app target holds only wiring; the behaviour it wires is covered by each
/// module's own suite. This asserts the wiring itself stands up.
@MainActor
@Suite("AppComposition")
struct AppCompositionTests {
    @Test("The composition root builds every service and starts in the drop state")
    func compositionSucceeds() throws {
        // Built against a directory of its own. Pointed at the real one, this
        // "unit" test read and wrote the state and journal of whoever ran it —
        // and a test that can fail because of yesterday's app is not a test of
        // the wiring.
        let directory = URL(
            fileURLWithPath: NSTemporaryDirectory(),
            isDirectory: true
        ).appending(path: "AppCompositionTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager().removeItem(at: directory) }

        let composition = try AppComposition(directory: directory)

        guard case .drop = composition.mainViewModel.state else {
            Issue.record("A freshly launched app should start in the drop state")
            return
        }
    }
}
