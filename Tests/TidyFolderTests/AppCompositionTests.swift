import Testing
@testable import TidyFolder

/// The app target holds only wiring; the behaviour it wires is covered by each
/// module's own suite. This asserts the wiring itself stands up.
@MainActor
@Suite("AppComposition")
struct AppCompositionTests {
    @Test("The composition root builds every service and starts in the drop state")
    func compositionSucceeds() throws {
        let composition = try AppComposition()

        guard case .drop = composition.mainViewModel.state else {
            Issue.record("A freshly launched app should start in the drop state")
            return
        }
    }
}
