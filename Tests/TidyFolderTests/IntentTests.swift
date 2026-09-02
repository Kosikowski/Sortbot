import Testing
import TidyDomain
@testable import TidyFolder

@MainActor
@Suite("Shortcuts intent")
struct IntentTests {
    @Test("The intent previews rather than tidying unattended")
    func intentOpensAppForApproval() {
        // The value of the automation is that it still stops for approval:
        // a shortcut decides when to tidy, the person decides whether to.
        #expect(TidyFolderIntent.openAppWhenRun)
    }

    @Test("An unknown folder is refused instead of silently doing nothing")
    func unknownFolderIsRefused() async {
        let opened = await IntentBridge.shared.openFolder(id: "not-a-uuid")

        #expect(!opened)
    }

    @Test("The error explains how to restore access")
    func errorExplainsRecovery() {
        let error = TidyFolderIntentError.folderNoLongerAvailable("Downloads")
        let message = String(localized: error.localizedStringResource)

        #expect(message.contains("Downloads"))
        #expect(message.contains("restore access"))
    }
}
