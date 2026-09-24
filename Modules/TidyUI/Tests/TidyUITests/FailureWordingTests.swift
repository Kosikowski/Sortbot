import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// A store that refuses every write with one chosen error, so a test can see
/// exactly what each screen says about it.
private final class RefusingStore: SettingsStoring, @unchecked Sendable {
    let error: any Error
    private let lock = NSLock()
    private var kept: SettingsSnapshot

    init(error: any Error, snapshot: SettingsSnapshot = Sample.snapshot) {
        self.error = error
        self.kept = snapshot
    }

    func snapshot() async -> SettingsSnapshot { lock.withLock { kept } }
    func setOptions(_ options: TidyOptions) async throws { throw error }
    func setExclusions(_ exclusions: ExclusionPolicy) async throws { throw error }
    func setCategory(_ setting: CategorySetting) async throws { throw error }
    func setCategoryOrder(_ ids: [RuleID]) async throws { throw error }
    func addCustomRule(_ rule: TidyRule) async throws { throw error }
    func setCustomRuleOrder(_ ids: [RuleID]) async throws { throw error }
    func deleteCustomRule(id: RuleID) async throws { throw error }
    func updateCustomRule(_ rule: TidyRule) async throws { throw error }
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws { throw error }
    func forgetFolder(id: FolderID) async throws { throw error }
    func folderRules(for id: FolderID) async -> [TidyRule] { [] }
    func addFolderRule(_ rule: TidyRule, to id: FolderID) async throws { throw error }
    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws { throw error }
    func folderCategories(for id: FolderID) async -> [FolderCategorySetting] { [] }
    func setFolderCategory(_ setting: CategorySetting, for id: FolderID) async throws {
        throw error
    }
    func clearFolderCategory(_ ruleID: RuleID, for id: FolderID) async throws { throw error }
    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws { throw error }
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws { throw error }
    func reminderHint() async -> String? { nil }
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { throw error }

    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws { throw error }
    func resetRulesToShipped() async throws { throw error }
    func setDestinationInPlace() async throws { throw error }
    func setDestinationFolder(at url: URL) async throws { throw error }
    func setDestinationIsDated(_ isDated: Bool) async throws { throw error }

    // MARK: Where one folder files
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
}

/// Reads succeed and writes fail, so the history list can be populated before
/// the operation under test refuses.
private final class RefusingWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    let error: any Error
    var historyError: (any Error)?
    var records: [TidyRecord] = []

    init(error: any Error) {
        self.error = error
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview { throw error }
    func openRecentFolder(id: FolderID) async throws -> FolderPreview { throw error }
    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt { throw error }
    func undo(recordID: UUID) async throws -> UndoReceipt { throw error }
    func canSuggestCategories() async -> Bool { true }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] { [] }
    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview { throw error }
    func recentFolders() async -> [RecentFolder] { [] }
    func history() async throws -> [TidyRecord] {
        if let historyError { throw historyError }
        return records
    }
    func unfinishedTidies() async throws -> [TidyIntent] {
        if let historyError { throw historyError }
        return []
    }
    var lostHistory = false
    func historyWasLost() async -> Bool { lostHistory }
    func clearHistory() async throws { throw error }

    func showInFinder(folderID: FolderID) async -> Bool { false }
    func neverMove(relativePath: String) async throws { throw error }
    func tidyAccess() async -> TidyAccess { .unlocked }
}

private enum Sample {
    static let snapshot = SettingsSnapshot(
        options: .standard,
        exclusions: .standard,
        categories: [
            CategorySetting(
                id: RuleID("builtin.images"),
                name: "Images",
                isEnabled: true,
                destinationSubpath: "Images"
            )
        ],
        customRules: [],
        folders: [],
        loginItem: .off
    )

    static let folder = FolderSummary(
        id: FolderID(),
        displayName: "Downloads",
        path: "/Users/tester/Downloads",
        hasLostAccess: false
    )

    static let record = TidyRecord(
        performedAt: Date(timeIntervalSince1970: 1_800_000_000),
        sourceFolderID: FolderID(),
        destinationFolderID: FolderID(),
        sourceFolderName: "Downloads",
        entries: [
            TidyRecordEntry(
                sourceRelativePath: "a.png",
                destinationRelativePath: "Images/a.png",
                strategy: .move
            )
        ],
        appVersion: "1.0"
    )

    /// A condition the app can foresee, and the words it is owed.
    static let lostAccess = FolderAccessError.accessLost(FolderID())
}

/// Every screen that reports a failure shares one curated vocabulary. Before
/// this, seven of them handed the user `localizedDescription`, which for a Swift
/// error is "The operation couldn't be completed. (Module.SomeError error 1.)" —
/// true, unreadable, and different on every screen.
private func expectCurated(_ message: String?, framedBy frame: String) {
    guard let message else {
        Issue.record("expected a message, got none")
        return
    }
    #expect(message.contains(frame), "frame missing from \(message)")
    #expect(message.contains("lost access"), "curated reason missing from \(message)")
    #expect(message.contains("Open it again"), "remedy missing from \(message)")
    #expect(!message.contains("FolderAccessError"), "type name leaked in \(message)")
    #expect(!message.contains("Error error"), "developer text in \(message)")
}

@MainActor
@Suite("Every screen curates what it says about a failure")
struct FailureWordingTests {
    // MARK: The rule editor

    @Test("A rule that cannot be saved says so in words, not in error codes")
    func ruleEditorSaveFailure() async {
        let editor = RuleEditorViewModel(store: RefusingStore(error: Sample.lostAccess))
        editor.destination = "Finance"

        let saved = await editor.save()

        #expect(!saved)
        expectCurated(editor.validationMessage, framedBy: "The rule could not be saved")
    }

    // MARK: The folder profile

    private func profile(_ error: any Error) -> FolderProfileViewModel {
        FolderProfileViewModel(folder: Sample.folder, store: RefusingStore(error: error))
    }

    @Test("A reminder that cannot be set explains itself and rolls back")
    func scheduleFailure() async {
        let viewModel = profile(Sample.lostAccess)

        await viewModel.setScheduleEnabled(true)

        expectCurated(viewModel.message, framedBy: "The reminder could not be changed")
        #expect(!viewModel.schedule.isEnabled)
    }

    @Test("Watching that cannot be turned on explains itself and rolls back")
    func watchFailure() async {
        let viewModel = profile(Sample.lostAccess)

        await viewModel.setWatching(true)

        expectCurated(viewModel.message, framedBy: "Watching could not be changed")
        #expect(!viewModel.watchPolicy.isEnabled)
    }

    @Test("An archive sweep that cannot be added explains itself")
    func archiveSweepFailure() async {
        let viewModel = profile(Sample.lostAccess)

        await viewModel.setArchiveSweep(true)

        expectCurated(viewModel.message, framedBy: "The archive sweep could not be changed")
    }

    @Test("A folder rule that cannot be deleted explains itself")
    func deleteRuleFailure() async {
        let viewModel = profile(Sample.lostAccess)

        await viewModel.deleteRule(RuleID("custom.anything"))

        expectCurated(viewModel.message, framedBy: "The rule could not be deleted")
    }

    // MARK: Settings

    private func settings(_ error: any Error) -> SettingsViewModel {
        SettingsViewModel(store: RefusingStore(error: error), snapshot: Sample.snapshot)
    }

    @Test("A setting that cannot be written explains itself")
    func settingsWriteFailure() async {
        let viewModel = settings(Sample.lostAccess)

        await viewModel.setIncludesSubfolders(true)

        expectCurated(viewModel.warning, framedBy: "That change could not be saved")
    }

    @Test("A login item that cannot be changed explains itself")
    func loginItemFailure() async {
        let viewModel = settings(Sample.lostAccess)

        await viewModel.setLaunchAtLogin(true)

        expectCurated(viewModel.warning, framedBy: "Could not change the login item")
    }

    /// The switch that comes back off after being asked to go on says so in the
    /// reader's language, rather than in a string literal left in English.
    @Test("A login item macOS quietly refused is reported in the catalog's words")
    func loginItemNotApplied() async {
        let store = PermissiveStore(achieved: LoginItemState(isOn: false))
        let viewModel = SettingsViewModel(store: store, snapshot: Sample.snapshot)

        await viewModel.setLaunchAtLogin(true)

        #expect(viewModel.warning == localised("macOS did not apply that change."))
    }

    // MARK: History

    @Test("A history that cannot be read explains itself")
    func historyLoadFailure() async {
        let workflow = RefusingWorkflow(error: Sample.lostAccess)
        workflow.historyError = Sample.lostAccess
        let viewModel = HistoryViewModel(workflow: workflow)

        await viewModel.load()

        expectCurated(viewModel.message, framedBy: "The history could not be read")
    }

    @Test("An undo that fails explains itself")
    func undoFailure() async {
        let workflow = RefusingWorkflow(error: Sample.lostAccess)
        workflow.records = [Sample.record]
        let viewModel = HistoryViewModel(workflow: workflow)
        await viewModel.load()

        await viewModel.undo(id: Sample.record.id)

        expectCurated(viewModel.message, framedBy: "That tidy could not be undone")
    }

    @Test("A history that cannot be cleared explains itself")
    func clearHistoryFailure() async {
        let workflow = RefusingWorkflow(error: Sample.lostAccess)
        workflow.records = [Sample.record]
        let viewModel = HistoryViewModel(workflow: workflow)
        await viewModel.load()

        await viewModel.clearHistory()

        expectCurated(viewModel.message, framedBy: "The history could not be cleared")
    }

    // MARK: The curation itself

    @Test("A grant that will not resolve reads the same as one that was revoked")
    func unresolvedGrantSharesTheWording() {
        let unresolved = FailureMessage.text(for: FolderAccessFailure.unresolved(FolderID()))

        #expect(unresolved == FailureMessage.text(for: Sample.lostAccess))
        #expect(!unresolved.contains("FolderAccessFailure"))
    }

    @Test("A folder out of reach is not worded as a lost grant", arguments: [
        FolderAccessError.unreachable(FolderID()) as any Error,
        FolderGrantError.unreachable
    ])
    func unreachableIsNotLost(error: any Error) {
        let message = FailureMessage.text(for: error)

        // Sent to re-open the folder, the user would re-grant something that
        // needs nothing but its disk connected again.
        #expect(message != FailureMessage.text(for: Sample.lostAccess))
        #expect(message.contains("connect"))
        #expect(!message.contains("Error error"))
    }

    @Test("A folder that could not be kept is explained, not spelled in Swift")
    func notKeptIsWorded() {
        let message = FailureMessage.text(for: FolderGrantError.notKept)

        #expect(message.contains("choosing it again"))
        #expect(!message.contains("FolderGrantError"))
    }

    @Test("Every refusal reason is named rather than numbered", arguments: [
        ProtectedLocationReason.homeRoot,
        .volumeRoot,
        .systemLocation,
        .libraryFolder,
        .insideAPackage
    ])
    func refusalsAreNamed(reason: ProtectedLocationReason) {
        let message = FailureMessage.text(for: TidyError.folderRefused(reason))

        #expect(!message.isEmpty)
        #expect(!message.contains("TidyError"))
        #expect(!message.contains("Error error"))
    }

    @Test("A missing record is explained rather than blamed on the file system")
    func missingRecordIsExplained() {
        let message = FailureMessage.text(for: TidyError.recordNotFound(UUID()))

        #expect(message.contains("no longer in the history"))
        #expect(!message.contains("TidyError"))
    }

    @Test("An undo that cannot reach both folders is explained, not spelled in Swift")
    func undoFolderUnavailableIsWorded() {
        let message = FailureMessage.text(for: TidyError.undoFolderUnavailable(FolderID()))

        #expect(message.contains("folders"))
        // The regression: this case had no wording at all, so the receipt
        // screen showed "(TidyApplication.TidyError error 2.)" in every
        // language the moment a destination folder was configured.
        #expect(!message.contains("TidyError"))
        #expect(!message.contains("error 2"))
    }

    @Test("Records written by a newer build are explained rather than reported as a code")
    func unsupportedSchemaIsWorded() {
        let message = FailureMessage.text(
            for: RecordStoreError.unsupportedSchema(found: 3, supported: 2)
        )

        #expect(message.contains("newer version"))
        #expect(!message.contains("RecordStoreError"))
    }

    @Test("A damaged record file names itself, so the user can go and find it")
    func damagedFileNotPreservedIsWorded() {
        let message = FailureMessage.text(
            for: RecordStoreError.damagedFileNotPreserved(
                URL(filePath: "/Users/tester/Library/state.json")
            )
        )

        #expect(message.contains("state.json"))
        #expect(!message.contains("RecordStoreError"))
        // The path is not repeated in full: the file name is what a person
        // searches for, and the rest is sandbox container noise.
        #expect(!message.contains("/Users/tester"))
    }

    /// Nothing the app cannot foresee is dressed up as if it could: the system's
    /// own words are shown, still inside the frame that says what was refused.
    @Test("An unforeseen failure still says what was being attempted")
    func unforeseenFailureIsStillFramed() async {
        struct Unforeseen: Error, LocalizedError {
            var errorDescription: String? { "The disk went away." }
        }
        let viewModel = settings(Unforeseen())

        await viewModel.setIncludesSubfolders(true)

        #expect(viewModel.warning?.contains("That change could not be saved") == true)
        #expect(viewModel.warning?.contains("The disk went away.") == true)
    }
}

/// Applies whatever it is told to, so the "macOS disagreed" branch can be
/// reached without a failure.
private final class PermissiveStore: SettingsStoring, @unchecked Sendable {
    let achieved: LoginItemState

    init(achieved: LoginItemState) {
        self.achieved = achieved
    }

    func snapshot() async -> SettingsSnapshot { Sample.snapshot }
    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    func setCategory(_ setting: CategorySetting) async throws {}
    func setCategoryOrder(_ ids: [RuleID]) async throws {}
    func addCustomRule(_ rule: TidyRule) async throws {}
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}
    func deleteCustomRule(id: RuleID) async throws {}
    func updateCustomRule(_ rule: TidyRule) async throws {}
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func folderRules(for id: FolderID) async -> [TidyRule] { [] }
    func addFolderRule(_ rule: TidyRule, to id: FolderID) async throws {}
    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {}
    func folderCategories(for id: FolderID) async -> [FolderCategorySetting] { [] }
    func setFolderCategory(_ setting: CategorySetting, for id: FolderID) async throws {}
    func clearFolderCategory(_ ruleID: RuleID, for id: FolderID) async throws {}
    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {}
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {}
    func reminderHint() async -> String? { nil }
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { achieved }

    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}
    func resetRulesToShipped() async throws {}
    func setDestinationInPlace() async throws {}
    func setDestinationFolder(at url: URL) async throws {}
    func setDestinationIsDated(_ isDated: Bool) async throws {}

    // MARK: Where one folder files
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
}

extension RefusingStore {
    func tidyAccess() async -> TidyAccess { .unlocked }
}

extension PermissiveStore {
    func tidyAccess() async -> TidyAccess { .unlocked }
}
