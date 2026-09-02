import Foundation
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

    @Test("An identifier that is not one at all is refused")
    func malformedIdentifierIsRefused() async {
        let opened = await IntentBridge.shared.openFolder(id: "not-a-uuid")

        #expect(!opened)
    }

    @Test("A well-formed identifier for a folder the app does not know is refused")
    func unknownFolderIsRefused() async throws {
        // A real composition, against a directory of its own, so the check this
        // test is named for is actually reached: with no app registered — or a
        // malformed id — the refusal happens two guards earlier and says nothing
        // about whether an unknown folder is let through.
        let directory = URL(
            fileURLWithPath: NSTemporaryDirectory(),
            isDirectory: true
        ).appending(path: "IntentTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager().removeItem(at: directory) }

        // Held for the length of the test: the bridge keeps it weakly, so
        // letting it go would put us back to the "no app registered" path.
        let composition = try AppComposition(directory: directory)
        IntentBridge.shared.register(composition)

        let opened = await IntentBridge.shared.openFolder(id: UUID().uuidString)

        #expect(!opened)
        #expect(await composition.rememberedFolders().isEmpty)
    }

    @Test("The error explains how to restore access")
    func errorExplainsRecovery() {
        let error = TidyFolderIntentError.folderNoLongerAvailable("Downloads")
        let message = String(localized: error.localizedStringResource)

        #expect(message.contains("Downloads"))
        #expect(message.contains("restore access"))
    }
}
