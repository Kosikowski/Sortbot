import Foundation
import Synchronization
import Testing
import TidyApplication
import TidyDomain
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
@testable import TidyFolder

// MARK: Doubles

/// A login item that stands however the test says, and can refuse to change.
private final class LoginItems: LoginItemBackend, Sendable {
    struct Refusal: LocalizedError {
        var errorDescription: String? { "The login item was refused" }
    }

    private let state: Mutex<(status: LoginItemStatus, afterRegister: LoginItemStatus, refuses: Bool)>

    init(_ status: LoginItemStatus = .notRegistered, afterRegister: LoginItemStatus = .enabled, refuses: Bool = false) {
        state = Mutex((status, afterRegister, refuses))
    }

    var currentStatus: LoginItemStatus { state.withLock { $0.status } }

    func register() throws {
        try state.withLock {
            if $0.refuses { throw Refusal() }
            $0.status = $0.afterRegister
        }
    }

    func unregister() throws {
        try state.withLock {
            if $0.refuses { throw Refusal() }
            $0.status = .notRegistered
        }
    }
}

private struct Notifications: ReminderBackend {
    let authorization: ReminderAuthorization

    func currentAuthorization() async -> ReminderAuthorization { authorization }
    func requestAuthorization() async -> ReminderAuthorization { authorization }
    func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        ReminderSchedulingOutcome(scheduled: reminders)
    }
    func cancelAll() async {}
}

/// Mints a blob per path and records where each grant came from.
private final class Mints: BookmarkMaking, Sendable {
    private let minted = Mutex<[(path: String, origin: FolderOrigin)]>([])

    var paths: [String] { minted.withLock { $0.map(\.path) } }
    var origins: [FolderOrigin] { minted.withLock { $0.map(\.origin) } }

    func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data {
        minted.withLock { $0.append((url.path, origin)) }
        return Data(url.path.utf8)
    }

    func setAside(_ url: URL, origin: FolderOrigin) {}
    func identity(of url: URL, origin: FolderOrigin) -> String? { nil }
}

/// Counts what the settings store told the rest of the app.
private final class Told: Sendable {
    private let counts = Mutex((watch: 0, schedules: 0))

    var watch: Int { counts.withLock { $0.watch } }
    var schedules: Int { counts.withLock { $0.schedules } }

    func watchChanged() { counts.withLock { $0.watch += 1 } }
    func schedulesChanged() { counts.withLock { $0.schedules += 1 } }

    /// The watch is told in a task of its own, so it is waited for.
    func waitForWatch(_ count: Int) async {
        while watch < count {
            await Task.yield()
        }
    }
}

/// A settings store over real state in a directory of its own.
private struct Fixture: ~Copyable {
    let directory: URL
    let state: AppStateStore
    let store: AppSettingsStore
    let mints = Mints()
    let told = Told()

    @MainActor
    init(
        _ initial: AppState? = nil,
        loginItems: LoginItems = LoginItems(),
        reminders: ReminderAuthorization = .allowed,
        access: TidyAccess = .unlocked
    ) throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "AppSettingsStoreEditing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager().createDirectory(at: directory, withIntermediateDirectories: true)
        if let initial {
            try JSONDocumentStore<AppState>(
                url: directory.appending(path: "state.json", directoryHint: .notDirectory)
            ).save(initial)
        }
        state = try AppStateStore(directory: directory)
        let told = told
        store = AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: loginItems),
            reminders: ReminderScheduler(backend: Notifications(authorization: reminders)),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy(access),
            bookmarks: mints,
            onSchedulesChanged: { told.schedulesChanged() },
            onWatchedConfigurationChanged: { told.watchChanged() }
        )
    }

    deinit {
        try? FileManager().removeItem(at: directory)
    }

    /// The settings as the next launch would find them.
    func relaunched() async throws -> AppState {
        try await AppStateStore(directory: directory).currentState()
    }
}

private let downloadsPath = "/Users/tester/Downloads"
private let archivePath = "/Users/tester/Archive"

private func folder(_ path: String, usedAt seconds: Double = 0, profile: FolderProfile = .empty, lost: Bool = false) -> RememberedFolder {
    RememberedFolder(
        bookmark: Data(path.utf8),
        lastKnownPath: path,
        displayName: URL(fileURLWithPath: path).lastPathComponent,
        lastUsedAt: Date(timeIntervalSince1970: seconds),
        hasLostAccess: lost,
        profile: profile
    )
}

private func rule(_ id: String, into subpath: String? = nil, enabled: Bool = true) -> TidyRule {
    TidyRule(
        id: RuleID(id),
        name: id,
        destinationSubpath: subpath ?? id,
        condition: .nameContains(id),
        isEnabled: enabled
    )
}

// MARK: Tests

@Suite("AppSettingsStore — what the settings window is shown", .timeLimit(.minutes(1)))
struct AppSettingsSnapshotTests {
    @Test("Folders are listed most recently used first, each with what it does differently")
    func foldersAreSummarised() async throws {
        let busy = folder(
            downloadsPath,
            usedAt: 200,
            profile: FolderProfile(
                customRules: [rule("a"), rule("b")],
                ruleOverrides: [RuleOverride(ruleID: KindRules.pdfs.id, isEnabled: false, destinationSubpath: nil)],
                watchPolicy: WatchPolicy(isEnabled: true),
                schedule: TidySchedule(isEnabled: true)
            ),
            lost: true
        )
        let plain = folder(archivePath, usedAt: 100)
        let fixture = try await Fixture(AppState(customRules: ShippedRules.all, folders: [plain, busy]))

        let snapshot = await fixture.store.snapshot()

        #expect(snapshot.folders.map(\.id) == [busy.id, plain.id])
        let summary = try #require(snapshot.folders.first)
        #expect(summary.path == downloadsPath)
        #expect(summary.hasLostAccess)
        #expect(summary.ownRuleCount == 2)
        #expect(summary.ownRuleOverrideCount == 1)
        #expect(summary.watchPolicy.isEnabled)
        #expect(summary.schedule.isEnabled)
        #expect(snapshot.folders.last?.usesGlobalRulesOnly == true)
    }

    @Test("The folder tidies file into is named by its path, and one the app has lost is named not at all")
    func destinationIsResolved() async throws {
        let target = folder(archivePath)
        let fixture = try await Fixture(AppState(folders: [target], destination: .folder(id: target.id, isDated: true)))

        let snapshot = await fixture.store.snapshot()
        #expect(snapshot.destination == .folder(id: target.id, isDated: true))
        #expect(snapshot.destinationFolder?.path == archivePath)
        #expect(snapshot.destinationFolder?.id == target.id)

        let missing = FolderID()
        try await fixture.state.update { $0.destination = .folder(id: missing, isDated: false) }
        let stale = await fixture.store.snapshot()
        #expect(stale.destination.folderID == missing)
        #expect(stale.destinationFolder == nil)
    }

    @Test("The login item is the system's answer, with what to do when it waits on the user", arguments: [
        (LoginItemStatus.enabled, true, false),
        (.notRegistered, false, false),
        (.requiresApproval, false, true),
        (.notFound, false, true),
    ])
    func loginItemIsAsked(status: LoginItemStatus, isOn: Bool, hasRemediation: Bool) async throws {
        let fixture = try await Fixture(loginItems: LoginItems(status))

        let loginItem = await fixture.store.snapshot().loginItem

        #expect(loginItem.isOn == isOn)
        #expect((loginItem.remediation != nil) == hasRemediation)
    }

    @Test("Whether a tidy may run is the gate's answer, passed on as it stands")
    func tidyAccessIsTheGates() async throws {
        let fixture = try await Fixture(access: .free(remaining: 2))
        #expect(await fixture.store.tidyAccess() == .free(remaining: 2))
    }
}

@Suite("AppSettingsStore — every setting outlives the launch", .timeLimit(.minutes(1)))
struct AppSettingsPersistenceTests {
    @Test("Everything changed in Settings is what the next launch reads")
    func roundTrip() async throws {
        let downloads = folder(downloadsPath)
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b")], folders: [downloads]))
        let store = fixture.store
        var options = TidyOptions.standard
        options.includesSubfolders = true
        options.defaultConflictResolution = .skip
        let exclusions = ExclusionPolicy(ignoredNameGlobs: ["*.tmp"], pinnedTag: "Keep", skipsHiddenFiles: false)
        let watch = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600)
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: 2), hour: 8, minute: 30)

        try await store.setOptions(options)
        try await store.setExclusions(exclusions)
        try await store.addCustomRule(rule("c"), at: .first)
        try await store.setCustomRuleOrder([RuleID("b"), RuleID("c"), RuleID("a")])
        try await store.setCustomRuleEnabled(false, id: RuleID("a"))
        try await store.updateCustomRule(rule("b", into: "Bee"))
        try await store.setDestinationFolder(at: URL(fileURLWithPath: archivePath))
        try await store.setDestinationIsDated(true)
        try await store.setWatchPolicy(watch, for: downloads.id)
        try await store.setSchedule(schedule, for: downloads.id)
        try await store.setFolderDestination(.inPlace, for: downloads.id)
        try await store.addFolderRule(rule("own"), to: downloads.id, at: .last)
        try await store.setFolderRuleSetting(
            RuleSetting(id: RuleID("c"), name: "c", isEnabled: true, destinationSubpath: "Sea"),
            for: downloads.id
        )

        let saved = try await fixture.relaunched()
        #expect(saved.options == options)
        #expect(saved.exclusions == exclusions)
        #expect(saved.customRules.map(\.id.rawValue) == ["b", "c", "a"])
        #expect(saved.customRules.map(\.isEnabled) == [true, true, false])
        #expect(saved.customRules.first?.destinationSubpath == "Bee")
        let archive = try #require(saved.folders.first { $0.lastKnownPath == archivePath })
        #expect(saved.destination == .folder(id: archive.id, isDated: true))
        let profile = try #require(saved.folders.first { $0.id == downloads.id }?.profile)
        #expect(profile.watchPolicy == watch)
        #expect(profile.schedule == schedule)
        #expect(profile.destination == .inPlace)
        #expect(profile.customRules.map(\.id.rawValue) == ["own"])
        #expect(profile.ruleOverrides == [RuleOverride(ruleID: RuleID("c"), isEnabled: true, destinationSubpath: "Sea")])
    }

    /// The settings window queues its writes, but Shortcuts, the menu bar and
    /// the rule editor each write too; the actor has to lose none of them.
    @Test("Writes made at once all land")
    func concurrentWrites() async throws {
        let fixture = try await Fixture(AppState(customRules: KindRules.editableRules))
        let store = fixture.store
        let kinds = KindRules.editableRules.map(\.id)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in kinds {
                group.addTask { try await store.setCustomRuleEnabled(false, id: id) }
            }
            try await group.waitForAll()
        }

        let saved = try await fixture.relaunched()
        #expect(saved.customRules.map(\.id) == kinds)
        #expect(saved.customRules.allSatisfy { !$0.isEnabled })
    }

    @Test("A change that cannot be saved is reported, leaves the settings as they were, and tells the watch nothing")
    func unsavableWrite() async throws {
        let fixture = try await Fixture()
        let before = await fixture.state.currentState().options
        // A file where the settings folder was: nothing can be written there.
        try FileManager().removeItem(at: fixture.directory)
        try Data().write(to: fixture.directory)

        var options = TidyOptions.standard
        options.movesFolders.toggle()
        let store = fixture.store
        await #expect(throws: (any Error).self) {
            try await store.setOptions(options)
        }

        #expect(await fixture.state.currentState().options == before)
        #expect(fixture.told.watch == 0)
    }
}

@Suite("AppSettingsStore — editing the main list", .timeLimit(.minutes(1)))
struct AppSettingsRuleListTests {
    @Test("An edited rule keeps its place in the list")
    func editKeepsPlace() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b"), rule("c")]))

        try await fixture.store.updateCustomRule(rule("b", into: "Elsewhere"))

        let list = await fixture.state.currentState().customRules
        #expect(list.map(\.id.rawValue) == ["a", "b", "c"])
        #expect(list[1].destinationSubpath == "Elsewhere")
    }

    /// Deleted from another window while the editor was open: saving the
    /// editor must not resurrect what the user has just thrown away.
    @Test("Saving a rule deleted since the editor opened does not bring it back")
    func editOfDeletedRule() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a")]))
        try await fixture.store.deleteCustomRule(id: RuleID("a"))

        try await fixture.store.updateCustomRule(rule("a", into: "Back"))

        #expect(await fixture.state.currentState().customRules.isEmpty)
    }

    @Test("Switching a rule the list no longer has changes nothing")
    func switchingAMissingRule() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a")]))

        try await fixture.store.setCustomRuleEnabled(false, id: RuleID("gone"))

        #expect(await fixture.state.currentState().customRules == [rule("a")])
    }

    @Test("Deleting a rule takes every folder's change to it along, and leaves their other changes")
    func deleteForgetsFolderChanges() async throws {
        let profile = FolderProfile(ruleOverrides: [
            RuleOverride(ruleID: RuleID("a"), isEnabled: false, destinationSubpath: nil),
            RuleOverride(ruleID: RuleID("b"), isEnabled: true, destinationSubpath: "B2"),
        ])
        let downloads = folder(downloadsPath, profile: profile)
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b")], folders: [downloads]))

        try await fixture.store.deleteCustomRule(id: RuleID("a"))

        #expect(await fixture.state.profile(for: downloads.id).ruleOverrides.map(\.ruleID) == [RuleID("b")])
    }

    @Test("Restoring the shipped list keeps a folder's changes to shipped rules and drops the rest")
    func restoreKeepsChangesToShippedRules() async throws {
        let profile = FolderProfile(ruleOverrides: [
            RuleOverride(ruleID: KindRules.pdfs.id, isEnabled: false, destinationSubpath: nil),
            RuleOverride(ruleID: RuleID("mine"), isEnabled: false, destinationSubpath: nil),
        ])
        let downloads = folder(downloadsPath, profile: profile)
        let fixture = try await Fixture(AppState(customRules: [rule("mine")] + ShippedRules.all, folders: [downloads]))

        try await fixture.store.resetRulesToShipped()

        #expect(await fixture.state.profile(for: downloads.id).ruleOverrides.map(\.ruleID) == [KindRules.pdfs.id])
    }

    @Test("An order that names a rule twice, or a rule not in the list, still keeps every rule exactly once")
    func untidyOrder() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b"), rule("c")]))

        try await fixture.store.setCustomRuleOrder([RuleID("b"), RuleID("a"), RuleID("b"), RuleID("gone")])

        #expect(await fixture.state.currentState().customRules.map(\.id.rawValue) == ["b", "a", "c"])
    }

    @Test("Rules added since the order was read keep their own order, after it")
    func rulesAddedSinceKeepTheirOrder() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b"), rule("c"), rule("d")]))

        try await fixture.store.setCustomRuleOrder([RuleID("d")])

        #expect(await fixture.state.currentState().customRules.map(\.id.rawValue) == ["d", "a", "b", "c"])
    }

    @Test("An empty order leaves the list as it was")
    func emptyOrder() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b")]))

        try await fixture.store.setCustomRuleOrder([])

        #expect(await fixture.state.currentState().customRules.map(\.id.rawValue) == ["a", "b"])
    }

    @Test("Every change to the list tells the watch to count again")
    func listChangesReachTheWatch() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a")]))
        let store = fixture.store

        try await store.addCustomRule(rule("b"), at: .last)
        try await store.updateCustomRule(rule("b", into: "B"))
        try await store.setCustomRuleEnabled(false, id: RuleID("a"))
        try await store.setCustomRuleOrder([RuleID("b")])
        try await store.deleteCustomRule(id: RuleID("b"))
        try await store.resetRulesToShipped()

        await fixture.told.waitForWatch(6)
    }
}

@Suite("AppSettingsStore — where tidies file", .timeLimit(.minutes(1)))
struct AppSettingsDestinationTests {
    @Test("Filing in place has no dated folder to switch on")
    func inPlaceHasNoWrapper() async throws {
        let fixture = try await Fixture()

        try await fixture.store.setDestinationIsDated(true)

        #expect(await fixture.state.currentState().destination == .inPlace)
    }

    @Test("A folder picked in Settings is granted as an open panel's, and the dated choice survives a change of folder")
    func pickingKeepsTheDatedChoice() async throws {
        let fixture = try await Fixture()
        try await fixture.store.setDestinationFolder(at: URL(fileURLWithPath: downloadsPath))
        try await fixture.store.setDestinationIsDated(true)

        try await fixture.store.setDestinationFolder(at: URL(fileURLWithPath: archivePath))

        let current = await fixture.state.currentState()
        let archive = try #require(current.folders.first { $0.lastKnownPath == archivePath })
        #expect(current.destination == .folder(id: archive.id, isDated: true))
        #expect(fixture.mints.paths == [downloadsPath, archivePath])
        #expect(fixture.mints.origins == [.fileImporter, .fileImporter])
    }

    @Test("Filing in place again forgets the folder as a destination, not as a folder")
    func backToInPlace() async throws {
        let fixture = try await Fixture()
        try await fixture.store.setDestinationFolder(at: URL(fileURLWithPath: archivePath))

        try await fixture.store.setDestinationInPlace()

        let current = await fixture.state.currentState()
        #expect(current.destination == .inPlace)
        #expect(current.folders.map(\.lastKnownPath) == [archivePath])
    }

    @Test("A folder macOS needs left alone is refused as a destination before anything is granted", arguments: [
        ("/Users/tester", ProtectedLocationReason.homeRoot),
        ("/Users/tester/Library/Mail", .libraryFolder),
        ("/System/Applications", .systemLocation),
        ("/", .volumeRoot),
        ("/Volumes/Backup", .volumeRoot),
        ("/Users/tester/Pictures/Photos Library.photoslibrary", .insideAPackage),
    ])
    func protectedDestinationIsRefused(path: String, reason: ProtectedLocationReason) async throws {
        let downloads = folder(downloadsPath)
        let fixture = try await Fixture(AppState(folders: [downloads]))
        let url = URL(fileURLWithPath: path)
        let store = fixture.store

        await #expect(throws: TidyError.folderRefused(reason)) {
            try await store.setDestinationFolder(at: url)
        }
        await #expect(throws: TidyError.folderRefused(reason)) {
            try await store.setFolderDestinationFolder(at: url, for: downloads.id)
        }

        #expect(fixture.mints.paths.isEmpty)
        let current = await fixture.state.currentState()
        #expect(current.destination == .inPlace)
        #expect(current.folders.map(\.id) == [downloads.id])
    }

    @Test("A folder with no answer of its own follows the global one; a folder the app does not know does too")
    func folderDestinationDefaults() async throws {
        let downloads = folder(downloadsPath)
        let fixture = try await Fixture(AppState(folders: [downloads]))

        #expect(await fixture.store.folderDestination(for: downloads.id) == .followingGlobal)
        #expect(await fixture.store.folderDestination(for: FolderID()) == .followingGlobal)
    }

    @Test("A folder's own destination is named by path, until the folder it names is lost")
    func folderDestinationIsResolved() async throws {
        let downloads = folder(downloadsPath)
        let fixture = try await Fixture(AppState(folders: [downloads]))

        try await fixture.store.setFolderDestination(.inPlace, for: downloads.id)
        #expect(await fixture.store.folderDestination(for: downloads.id) == FolderDestination(setting: .inPlace))

        try await fixture.store.setFolderDestinationFolder(at: URL(fileURLWithPath: archivePath), for: downloads.id)
        let chosen = await fixture.store.folderDestination(for: downloads.id)
        #expect(chosen.folderPath == archivePath)
        #expect(chosen.setting?.isDated == false)

        let missing = FolderID()
        try await fixture.store.setFolderDestination(.folder(id: missing, isDated: false), for: downloads.id)
        let lost = await fixture.store.folderDestination(for: downloads.id)
        #expect(lost.setting?.folderID == missing)
        #expect(lost.folderPath == nil)

        try await fixture.store.setFolderDestination(nil, for: downloads.id)
        #expect(await fixture.store.folderDestination(for: downloads.id).followsGlobal)
    }

    @Test("A folder's own dated choice survives picking another folder for it")
    func folderDatedChoiceSurvives() async throws {
        let downloads = folder(downloadsPath, profile: FolderProfile(destination: .folder(id: FolderID(), isDated: true)))
        let fixture = try await Fixture(AppState(folders: [downloads]))

        try await fixture.store.setFolderDestinationFolder(at: URL(fileURLWithPath: archivePath), for: downloads.id)

        #expect(await fixture.store.folderDestination(for: downloads.id).setting?.isDated == true)
    }

    @Test("Forgetting the folder tidies file into puts filing back in place, and a folder's own back to following")
    func forgettingTheDestination() async throws {
        let archive = folder(archivePath)
        let downloads = folder(downloadsPath, profile: FolderProfile(destination: .folder(id: archive.id, isDated: false)))
        let fixture = try await Fixture(
            AppState(folders: [archive, downloads], destination: .folder(id: archive.id, isDated: true))
        )

        try await fixture.store.forgetFolder(id: archive.id)

        let current = await fixture.state.currentState()
        #expect(current.destination == .inPlace)
        #expect(current.folders.map(\.id) == [downloads.id])
        #expect(await fixture.store.folderDestination(for: downloads.id).followsGlobal)
        #expect(fixture.told.schedules == 1)
        await fixture.told.waitForWatch(1)
    }
}

@Suite("AppSettingsStore — one folder's own settings", .timeLimit(.minutes(1)))
struct AppSettingsFolderProfileTests {
    @Test("The list as a folder the app does not know sees it is the list as it stands")
    func unknownFolderSeesTheList() async throws {
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b", enabled: false)]))

        let settings = await fixture.store.folderRuleSettings(for: FolderID())

        #expect(settings.map(\.id.rawValue) == ["a", "b"])
        #expect(settings.map(\.setting.isEnabled) == [true, false])
        #expect(settings.allSatisfy { !$0.isOverridden })
    }

    @Test("A folder's change to a rule is shown applied, and marked as the folder's")
    func overrideIsShown() async throws {
        let downloads = folder(downloadsPath, profile: FolderProfile(ruleOverrides: [
            RuleOverride(ruleID: RuleID("b"), isEnabled: true, destinationSubpath: "Elsewhere")
        ]))
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b")], folders: [downloads]))

        let settings = await fixture.store.folderRuleSettings(for: downloads.id)

        #expect(settings.map(\.isOverridden) == [false, true])
        #expect(settings[1].setting.destinationSubpath == "Elsewhere")
        #expect(settings[1].rule?.destinationSubpath == "Elsewhere")
        #expect(settings[0].setting.destinationSubpath == "a")
    }

    @Test("Filing a rule elsewhere stores only the folder it files into; changing it again replaces that")
    func destinationOverride() async throws {
        let downloads = folder(downloadsPath)
        let fixture = try await Fixture(AppState(customRules: [rule("a")], folders: [downloads]))

        try await fixture.store.setFolderRuleSetting(
            RuleSetting(id: RuleID("a"), name: "a", isEnabled: true, destinationSubpath: "First"),
            for: downloads.id
        )
        try await fixture.store.setFolderRuleSetting(
            RuleSetting(id: RuleID("a"), name: "a", isEnabled: true, destinationSubpath: "Second"),
            for: downloads.id
        )

        #expect(
            await fixture.state.profile(for: downloads.id).ruleOverrides
                == [RuleOverride(ruleID: RuleID("a"), isEnabled: true, destinationSubpath: "Second")]
        )
    }

    @Test("Setting a rule back to what the list says removes the folder's change")
    func backToTheList() async throws {
        let downloads = folder(downloadsPath, profile: FolderProfile(ruleOverrides: [
            RuleOverride(ruleID: RuleID("a"), isEnabled: false, destinationSubpath: "Elsewhere")
        ]))
        let fixture = try await Fixture(AppState(customRules: [rule("a")], folders: [downloads]))

        try await fixture.store.setFolderRuleSetting(
            RuleSetting(id: RuleID("a"), name: "a", isEnabled: true, destinationSubpath: "a"),
            for: downloads.id
        )

        #expect(await fixture.state.profile(for: downloads.id).ruleOverrides.isEmpty)
    }

    @Test("Clearing one rule's change leaves the folder's other changes")
    func clearOne() async throws {
        let downloads = folder(downloadsPath, profile: FolderProfile(ruleOverrides: [
            RuleOverride(ruleID: RuleID("a"), isEnabled: false, destinationSubpath: nil),
            RuleOverride(ruleID: RuleID("b"), isEnabled: false, destinationSubpath: nil),
        ]))
        let fixture = try await Fixture(AppState(customRules: [rule("a"), rule("b")], folders: [downloads]))

        try await fixture.store.clearFolderRuleSetting(RuleID("a"), for: downloads.id)

        #expect(await fixture.state.profile(for: downloads.id).ruleOverrides.map(\.ruleID) == [RuleID("b")])
    }

    @Test("A folder's own rule is edited in place, deleted on request, and never brought back by a late save")
    func ownRules() async throws {
        let downloads = folder(downloadsPath, profile: FolderProfile(customRules: [rule("a"), rule("b")]))
        let fixture = try await Fixture(AppState(folders: [downloads]))
        let store = fixture.store

        try await store.updateFolderRule(rule("a", into: "Changed"), in: downloads.id)
        #expect(await store.folderRules(for: downloads.id).map(\.destinationSubpath) == ["Changed", "b"])

        try await store.deleteFolderRule(RuleID("a"), from: downloads.id)
        try await store.updateFolderRule(rule("a", into: "Late"), in: downloads.id)

        #expect(await store.folderRules(for: downloads.id).map(\.id.rawValue) == ["b"])
    }

    @Test("A folder's own rules added since the order was read keep their place after it")
    func ownRuleOrder() async throws {
        let downloads = folder(downloadsPath, profile: FolderProfile(customRules: [rule("a"), rule("b"), rule("c")]))
        let fixture = try await Fixture(AppState(folders: [downloads]))

        try await fixture.store.setFolderRuleOrder([RuleID("c"), RuleID("c"), RuleID("gone")], for: downloads.id)

        #expect(await fixture.store.folderRules(for: downloads.id).map(\.id.rawValue) == ["c", "a", "b"])
    }

    @Test("Watching a folder is stored and counted again; a reminder is stored and scheduled")
    func watchAndReminder() async throws {
        let downloads = folder(downloadsPath)
        let fixture = try await Fixture(AppState(folders: [downloads]))
        let watch = WatchPolicy(isEnabled: true, gracePeriodSeconds: 6 * 3_600)
        let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 7)

        try await fixture.store.setWatchPolicy(watch, for: downloads.id)
        try await fixture.store.setSchedule(schedule, for: downloads.id)

        let profile = await fixture.state.profile(for: downloads.id)
        #expect(profile.watchPolicy == watch)
        #expect(profile.schedule == schedule)
        #expect(fixture.told.schedules == 1)
        await fixture.told.waitForWatch(1)
    }
}

@Suite("AppSettingsStore — what only the system knows", .timeLimit(.minutes(1)))
struct AppSettingsSystemTests {
    @Test("Switching the login item on reports what macOS did, and back off again")
    func loginItemRoundTrip() async throws {
        let fixture = try await Fixture()

        #expect(try await fixture.store.setLaunchAtLogin(true) == LoginItemState(isOn: true))
        #expect(try await fixture.store.setLaunchAtLogin(false) == LoginItemState(isOn: false))
    }

    @Test("A login item waiting on the user's approval reports off, with what to do")
    func loginItemNeedsApproval() async throws {
        let fixture = try await Fixture(loginItems: LoginItems(afterRegister: .requiresApproval))

        let state = try await fixture.store.setLaunchAtLogin(true)

        #expect(!state.isOn)
        #expect(state.remediation == LoginItemStatus.requiresApproval.remediation)
    }

    @Test("A login item macOS refuses reports off, and the next look says why")
    func loginItemRefused() async throws {
        let fixture = try await Fixture(loginItems: LoginItems(refuses: true))

        let state = try await fixture.store.setLaunchAtLogin(true)
        #expect(!state.isOn)

        #expect(await fixture.store.snapshot().loginItem.remediation == "The login item was refused")
    }

    @Test("The reminder hint says what stands in the way of a reminder, and nothing when nothing does", arguments: [
        (ReminderAuthorization.denied, ReminderAuthorization.denied.remediation),
        (.notDetermined, ReminderAuthorization.notDetermined.prePrompt),
        (.allowed, nil),
    ])
    func reminderHint(authorization: ReminderAuthorization, hint: String?) async throws {
        let fixture = try await Fixture(reminders: authorization)

        #expect(await fixture.store.reminderHint() == hint)
    }
}
