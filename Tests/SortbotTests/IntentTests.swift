import AppIntents
import Foundation
import Synchronization
import Testing
import TidyDomain
import TidyPersistence
import TidyUI
@testable import Sortbot

/// Counts the requests to bring the main window forward.
private final class WindowRequests: Sendable {
    private let requests = Mutex(0)
    var total: Int { requests.withLock { $0 } }
    func count() { requests.withLock { $0 += 1 } }
}

/// Serialised: the bridge is one object shared by the whole process, and a
/// test that registered its app while another was asking would answer for the
/// wrong one.
@MainActor
@Suite("Shortcuts intent", .serialized, .timeLimit(.minutes(1)))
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

        #expect(opened == .unknown)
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

        #expect(opened == .unknown)
        #expect(await composition.rememberedFolders().isEmpty)
    }

    @Test("The error explains how to restore access")
    func errorExplainsRecovery() {
        let error = TidyFolderIntentError.folderNoLongerAvailable("Downloads")
        let message = String(localized: error.localizedStringResource)

        #expect(message.contains("Downloads"))
        #expect(message.contains("restore access"))
    }

    private static let downloads = "/Users/tester/Downloads"

    /// An app with folders in it, registered with the bridge for as long as the
    /// harness is held.
    private func registeredApp(
        _ folders: [RememberedFolder],
        freeTidiesUsed: Int = 0,
        scenario: String = CompositionHarness.unlocked
    ) throws -> CompositionHarness {
        var state = AppState(customRules: [CompositionHarness.rule("report")], folders: folders)
        state.storedFreeTidies = (0 ..< freeTidiesUsed).map { _ in UUID() }
        let harness = try CompositionHarness(state: state, scenario: scenario)
        IntentBridge.shared.register(harness.composition)
        return harness
    }

    @Test("Shortcuts is offered every folder the app holds, by id, name and path")
    func suggestedFolders() async throws {
        let downloads = CompositionHarness.folder(Self.downloads, usedAt: Date(timeIntervalSince1970: 2))
        let archive = CompositionHarness.folder("/Users/tester/Archive", usedAt: Date(timeIntervalSince1970: 1))
        let harness = try registeredApp([archive, downloads])

        let offered = try await RememberedFolderQuery().suggestedEntities()

        #expect(offered.map(\.id) == [downloads.id.rawValue.uuidString, archive.id.rawValue.uuidString])
        #expect(offered.map(\.name) == ["Downloads", "Archive"])
        #expect(offered.map(\.path) == [Self.downloads, "/Users/tester/Archive"])
        withExtendedLifetime(harness) {}
    }

    @Test("A shortcut naming folders finds those it names, and nothing for one the app has forgotten")
    func entitiesByIdentifier() async throws {
        let downloads = CompositionHarness.folder(Self.downloads)
        let archive = CompositionHarness.folder("/Users/tester/Archive")
        let harness = try registeredApp([downloads, archive])

        let found = try await RememberedFolderQuery().entities(
            for: [archive.id.rawValue.uuidString, UUID().uuidString]
        )

        #expect(found.map(\.name) == ["Archive"])
        withExtendedLifetime(harness) {}
    }

    @Test("A folder is shown to Shortcuts by its name, with its path beneath")
    func displayRepresentation() {
        let entity = RememberedFolderEntity(id: UUID().uuidString, name: "Downloads", path: Self.downloads)

        #expect(String(localized: entity.displayRepresentation.title) == "Downloads")
        #expect(entity.displayRepresentation.subtitle.map { String(localized: $0) } == Self.downloads)
    }

    @Test("Running the shortcut on a remembered folder brings the window forward on that folder's plan")
    func performOpensThePreview() async throws {
        let downloads = CompositionHarness.folder(Self.downloads)
        let harness = try registeredApp([downloads])
        harness.files.put(["report-1.txt"], in: Self.downloads)
        let intent = TidyFolderIntent()
        intent.folder = RememberedFolderEntity(id: downloads.id.rawValue.uuidString, name: "Downloads", path: Self.downloads)
        let windowAsked = WindowRequests()
        let observer = NotificationCenter.default.addObserver(
            forName: .sortbotShowMainWindow, object: nil, queue: nil
        ) { _ in windowAsked.count() }
        defer { NotificationCenter.default.removeObserver(observer) }

        _ = try await intent.perform()

        #expect(harness.composition.mainViewModel.previewedFolderID == downloads.id)
        #expect(harness.composition.mainViewModel.plan?.movingCount == 1)
        #expect(windowAsked.total == 1)
        #expect(await harness.mover.performed.isEmpty)
    }

    /// The shortcut decides when to look, never whether to move: with the free
    /// tidies gone the plan still shows, and the unlock is asked for at Tidy.
    @Test("With every free tidy used, a shortcut still shows the plan and moves nothing")
    func lockedAppStillPreviews() async throws {
        let downloads = CompositionHarness.folder(Self.downloads)
        let harness = try registeredApp(
            [downloads],
            freeTidiesUsed: TidyAccess.freeTidies,
            scenario: CompositionHarness.nothingBought
        )
        harness.files.put(["report-1.txt"], in: Self.downloads)

        #expect(await IntentBridge.shared.openFolder(id: downloads.id.rawValue.uuidString) == .shown)

        let main = harness.composition.mainViewModel
        #expect(main.previewedFolderID == downloads.id)
        await main.refreshAccess()
        #expect(main.access == .exhausted)
        #expect(await harness.mover.performed.isEmpty)
    }

    @Test("Running the shortcut on a folder the app has since forgotten says how to get it back")
    func performOnAForgottenFolder() async throws {
        let harness = try registeredApp([CompositionHarness.folder(Self.downloads)])
        let intent = TidyFolderIntent()
        intent.folder = RememberedFolderEntity(id: UUID().uuidString, name: "Old Projects", path: "/Users/tester/Old Projects")

        do {
            _ = try await intent.perform()
            Issue.record("A folder the app no longer holds should not open")
        } catch let error as TidyFolderIntentError {
            #expect(String(localized: error.localizedStringResource).contains("Old Projects"))
        }
        guard case .drop = harness.composition.mainViewModel.state else {
            Issue.record("Nothing should have opened")
            return
        }
    }

    @Test("A folder named by its identifier in lower case is still the folder")
    func lowerCaseIdentifier() async throws {
        let downloads = CompositionHarness.folder(Self.downloads)
        let harness = try registeredApp([downloads])

        #expect(await IntentBridge.shared.openFolder(id: downloads.id.rawValue.uuidString.lowercased()) == .shown)
        #expect(harness.composition.mainViewModel.previewedFolderID == downloads.id)
    }

    /// The window shows why the folder could not be read; the shortcut used
    /// to end as a success over it.
    @Test("A folder that could not be shown fails the shortcut with the window's own reason")
    func notShownFailsTheShortcut() async throws {
        let downloads = CompositionHarness.folder(Self.downloads)
        let harness = try registeredApp([downloads])
        harness.access.shut(downloads.id)

        let opened = await IntentBridge.shared.openFolder(id: downloads.id.rawValue.uuidString)

        guard case let .notShown(reason) = opened else {
            Issue.record("Expected the folder not to be shown, got \(opened)")
            return
        }
        #expect(!reason.isEmpty)
        #expect(harness.composition.mainViewModel.previewedFolderID == nil)
    }

    @Test("The error for a folder not shown names it and says why")
    func notShownErrorWording() {
        let error = TidyFolderIntentError.notOpened("Downloads", "That folder could not be read.")
        let message = String(localized: error.localizedStringResource)

        #expect(message.contains("Downloads"))
        #expect(message.contains("That folder could not be read."))
    }

    @Test("Shortcuts is given the one action, the tidy that stops for approval")
    func oneShortcut() {
        #expect(TidyFolderShortcuts.appShortcuts.count == 1)
    }
}
