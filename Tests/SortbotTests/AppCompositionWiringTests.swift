import Foundation
import Testing
import TidyApplication
import TidyDomain
import TidyPersistence
import TidyUI
@testable import Sortbot

private let downloads = "/Users/tester/Downloads"
private let desktop = "/Users/tester/Desktop"
private let archive = "/Users/tester/Archive"
private let report = CompositionHarness.rule("report")

/// A folder watched with no grace period to speak of, so every file in it is
/// ready as soon as it is counted.
private func watched(_ path: String, id: FolderID = FolderID(), destination: DestinationSetting? = nil) -> RememberedFolder {
    CompositionHarness.folder(
        path,
        id: id,
        profile: FolderProfile(
            watchPolicy: WatchPolicy(isEnabled: true, gracePeriodSeconds: 60),
            destination: destination
        )
    )
}

@MainActor
@Suite("AppComposition — the settings file it starts from", .timeLimit(.minutes(1)))
struct AppCompositionLaunchStateTests {
    @Test("A first run starts from the rules the app ships, and reports nothing lost")
    func firstRun() async throws {
        let harness = try CompositionHarness()

        #expect(await harness.composition.damagedSettingsFile() == nil)
        let settings = await harness.composition.makeSettingsViewModel()
        #expect(settings.snapshot.customRules == ShippedRules.all)
        #expect(settings.snapshot.folders.isEmpty)
        #expect(settings.snapshot.loginItem == .off)
    }

    @Test("A settings file that cannot be read is kept aside and named, and only the kinds come back")
    func damagedFileIsKeptAndNamed() async throws {
        let unreadable = Data("{ \"schemaVersion\": 2, \"options\": ".utf8)
        let harness = try CompositionHarness(stateFile: unreadable)

        let kept = try #require(await harness.composition.damagedSettingsFile())
        #expect(kept != harness.stateFileURL)
        #expect(try Data(contentsOf: kept) == unreadable)
        let settings = await harness.composition.makeSettingsViewModel()
        #expect(settings.snapshot.customRules == KindRules.editableRules)
    }

    @Test("An empty settings file is a first run, not a loss")
    func emptyFileIsAFirstRun() async throws {
        let harness = try CompositionHarness(stateFile: Data())

        #expect(await harness.composition.damagedSettingsFile() == nil)
        #expect(await harness.composition.makeSettingsViewModel().snapshot.customRules == ShippedRules.all)
    }

    @Test("A settings file from an older build is taken as it stands, and saved at the current number")
    func olderSchemaIsTakenUp() async throws {
        var older = AppState(customRules: [report], folders: [CompositionHarness.folder(downloads)])
        older.schemaVersion = AppState.currentSchemaVersion - 1
        let harness = try CompositionHarness(state: older)

        #expect(await harness.composition.damagedSettingsFile() == nil)
        let saved = try harness.savedState()
        #expect(saved.schemaVersion == AppState.currentSchemaVersion)
        #expect(saved.customRules == [report])
        #expect(saved.folders.map(\.lastKnownPath) == [downloads])
    }

    /// Starting fresh over it would overwrite the only record of the user's
    /// rules and folders the moment anything was saved.
    @Test("A damaged settings file that cannot be set aside stops the launch, and is left where it is")
    func unpreservableDamageIsRefused() throws {
        let unreadable = Data("not json at all".utf8)
        let harness = try CompositionHarness(stateFile: unreadable, builds: false)
        let manager = FileManager()
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: harness.directory.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: harness.directory.path) }

        #expect(throws: RecordStoreError.damagedFileNotPreserved(harness.stateFileURL)) {
            try harness.build()
        }
        #expect(try Data(contentsOf: harness.stateFileURL) == unreadable)
    }

    /// Opening it anyway would save over fields this build does not know, and
    /// the newer build that wrote them would find them gone.
    @Test("A settings file written by a newer build stops the launch, and is left exactly as it was")
    func newerSchemaIsRefused() throws {
        var future = AppState.firstRun
        future.schemaVersion = AppState.currentSchemaVersion + 1
        let harness = try CompositionHarness(state: future, builds: false)
        let written = try Data(contentsOf: harness.stateFileURL)

        #expect(
            throws: RecordStoreError.unsupportedSchema(
                found: AppState.currentSchemaVersion + 1,
                supported: AppState.currentSchemaVersion
            )
        ) {
            try harness.build()
        }
        #expect(try Data(contentsOf: harness.stateFileURL) == written)
    }
}

@MainActor
@Suite("AppComposition — what starting up sets going", .timeLimit(.minutes(1)))
struct AppCompositionStartupTests {
    @Test("The menu bar lists the remembered folders, but not the one tidies file into")
    func menuBarLeavesOutTheDestination() async throws {
        let target = CompositionHarness.folder(archive)
        let source = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(
            state: AppState(
                customRules: [report],
                folders: [target, source],
                destination: .folder(id: target.id, isDated: false)
            )
        )

        harness.composition.startWatching()
        await harness.until { !harness.menuBar.recentFolders.isEmpty }

        #expect(harness.menuBar.recentFolders.map(\.id) == [source.id])
        await harness.composition.stopWatching()
    }

    @Test("A reminder is asked for every folder that wants one, and for no other")
    func remindersFollowTheSchedules() async throws {
        let reminded = CompositionHarness.folder(
            downloads,
            profile: FolderProfile(schedule: TidySchedule(isEnabled: true, cadence: .daily, hour: 9))
        )
        let quiet = CompositionHarness.folder(desktop)
        let harness = try CompositionHarness(state: AppState(folders: [reminded, quiet]))

        harness.composition.startWatching()
        await harness.until { !harness.reminders.scheduled.isEmpty }

        let asked = try #require(harness.reminders.scheduled.last)
        #expect(asked.map(\.folderID) == [reminded.id])
        #expect(asked.first?.folderName == "Downloads")
        #expect(asked.first?.schedule.hour == 9)
        await harness.composition.stopWatching()
    }

    @Test("Only the folders asked for are watched, and the menu bar says what is ready in each")
    func watchingReportsToTheMenuBar() async throws {
        let folder = watched(downloads)
        let harness = try CompositionHarness(
            state: AppState(customRules: [report], folders: [folder, CompositionHarness.folder(desktop)])
        )
        harness.files.put(["report-1.txt", "report-2.txt", "notes.txt"], in: downloads)

        harness.composition.startWatching()
        await harness.until { harness.menuBar.statuses.first?.readyCount == 2 }

        #expect(harness.menuBar.statuses.map(\.id) == [folder.id])
        #expect(harness.menuBar.hasWorkReady)
        #expect(harness.folderChanges.watchedPaths == [downloads])
        await harness.composition.stopWatching()
    }

    @Test("A change in a watched folder is counted again")
    func changeIsRecounted() async throws {
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [watched(downloads)]))
        harness.files.put(["report-1.txt"], in: downloads)
        harness.composition.startWatching()
        await harness.until { harness.menuBar.statuses.first?.readyCount == 1 }

        harness.files.put(["report-1.txt", "report-2.txt"], in: downloads)
        harness.folderChanges.touch(downloads)

        await harness.until { harness.menuBar.statuses.first?.readyCount == 2 }
        await harness.composition.stopWatching()
    }

    /// Counting files for a tidy that can only fail is what watching exists
    /// not to do; and one missing destination must not stop the others.
    @Test("A watched folder whose destination has gone is not watched, and the rest still are")
    func missingDestinationStopsOnlyItsFolder() async throws {
        let stranded = watched(desktop, destination: .folder(id: FolderID(), isDated: false))
        let fine = watched(downloads)
        let harness = try CompositionHarness(
            state: AppState(customRules: [report], folders: [stranded, fine])
        )
        harness.files.put(["report-1.txt"], in: downloads)
        harness.files.put(["report-1.txt"], in: desktop)

        harness.composition.startWatching()
        await harness.until { !harness.menuBar.statuses.isEmpty }

        #expect(harness.menuBar.statuses.map(\.id) == [fine.id])
        #expect(harness.folderChanges.watchedPaths == [downloads])
        await harness.composition.stopWatching()
    }

    @Test("A watched folder found shut is written down, and the menu bar stops offering it")
    func shutFolderIsFlagged() async throws {
        let folder = watched(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.access.shut(folder.id)

        harness.composition.startWatching()
        await harness.until { harness.menuBar.statuses.first?.condition == .accessLost }
        await harness.until { harness.menuBar.recentFolders.first?.hasLostAccess == true }

        #expect(try harness.savedState().folders.first?.hasLostAccess == true)
        #expect(harness.menuBar.folders.first?.offersPreview == false)
        #expect(!harness.menuBar.hasWorkReady)
        await harness.composition.stopWatching()
    }

    @Test("A file the user put back after a tidy is learned for that folder")
    func rescuedFileIsLearned() async throws {
        let folder = watched(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.files.put(["report-1.txt", "report-2.txt"], in: downloads)
        await harness.journal.seed(
            TidyRecord(
                performedAt: Date(timeIntervalSince1970: 1_700_000_000),
                sourceFolderID: folder.id,
                destinationFolderID: folder.id,
                sourceFolderName: "Downloads",
                entries: [
                    TidyRecordEntry(
                        sourceRelativePath: "report-1.txt",
                        destinationRelativePath: "report/report-1.txt",
                        strategy: .move
                    )
                ],
                appVersion: "1.0"
            )
        )

        harness.composition.startWatching()
        await harness.until {
            (try? harness.savedState().folders.first?.profile.watchPolicy.learnedExceptions) == ["report-1.txt"]
        }

        #expect(try harness.savedState().folders.first?.profile.watchPolicy.isEnabled == true)
        await harness.composition.stopWatching()
    }
}

@MainActor
@Suite("AppComposition — a change in Settings reaches everything that reads it", .timeLimit(.minutes(1)))
struct AppCompositionSettingsWiringTests {
    @Test("A rule deleted in Settings stops the watch counting what only it matched")
    func ruleChangeReachesTheWatch() async throws {
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [watched(downloads)]))
        harness.files.put(["report-1.txt"], in: downloads)
        harness.composition.startWatching()
        await harness.until { harness.menuBar.statuses.first?.readyCount == 1 }

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.deleteCustomRule(id: report.id)

        await harness.until { harness.menuBar.statuses.first?.readyCount == 0 }
        #expect(!harness.menuBar.hasWorkReady)
        await harness.composition.stopWatching()
    }

    @Test("Switching watching off in a folder's settings takes it off the menu bar's counts")
    func watchSwitchedOffStopsCounting() async throws {
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [watched(downloads)]))
        harness.files.put(["report-1.txt"], in: downloads)
        harness.composition.startWatching()
        await harness.until { !harness.menuBar.statuses.isEmpty }

        let settings = await harness.composition.makeSettingsViewModel()
        let profile = settings.makeProfileEditor(for: try #require(settings.snapshot.folders.first))
        await profile.load()
        await profile.setWatching(false)

        await harness.until { harness.menuBar.statuses.isEmpty }
        await harness.composition.stopWatching()
    }

    @Test("A reminder switched on in a folder's settings is asked for at once, and forgetting the folder cancels it")
    func reminderFollowsTheSettings() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(folders: [folder]))
        let settings = await harness.composition.makeSettingsViewModel()
        let profile = settings.makeProfileEditor(for: try #require(settings.snapshot.folders.first))
        await profile.load()

        await profile.setScheduleEnabled(true)
        await harness.until { !harness.reminders.scheduled.isEmpty }
        #expect(harness.reminders.scheduled.last?.map(\.folderID) == [folder.id])

        let cancelledBefore = harness.reminders.cancelled
        await settings.forgetFolder(id: folder.id)
        await harness.until { harness.reminders.cancelled > cancelledBefore }
    }

    @Test("A folder forgotten in Settings leaves the menu bar")
    func forgottenFolderLeavesTheMenuBar() async throws {
        let folder = CompositionHarness.folder(downloads)
        let kept = CompositionHarness.folder(desktop)
        let harness = try CompositionHarness(state: AppState(folders: [folder, kept]))
        harness.composition.startWatching()
        await harness.until { harness.menuBar.recentFolders.count == 2 }

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.forgetFolder(id: folder.id)

        await harness.until { harness.menuBar.recentFolders.map(\.id) == [kept.id] }
        await harness.composition.stopWatching()
    }

    /// The folder tidies file into is somewhere files arrive, not somewhere
    /// to offer a tidy of.
    @Test("A folder chosen in Settings as where tidies file drops out of the menu bar's list")
    func destinationLeavesTheMenuBar() async throws {
        let folder = CompositionHarness.folder(downloads)
        let target = CompositionHarness.folder(archive)
        let harness = try CompositionHarness(state: AppState(folders: [folder, target]))
        harness.composition.startWatching()
        await harness.until { harness.menuBar.recentFolders.count == 2 }

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.setDestinationFolder(at: URL(fileURLWithPath: archive))

        await harness.until { harness.menuBar.recentFolders.map(\.id) == [folder.id] }
        #expect(try harness.savedState().destination.folderID == target.id)
        await harness.composition.stopWatching()
    }

    @Test("A rule deleted while its plan is on screen is taken out of the plan")
    func onScreenPlanFollowsTheRules() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.files.put(["report-1.txt"], in: downloads)
        let main = harness.composition.mainViewModel
        await harness.composition.openRecentFolder(id: folder.id)
        #expect(main.plan?.movingCount == 1)

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.deleteCustomRule(id: report.id)

        await harness.until { main.plan?.movingCount == 0 }
        #expect(main.previewedFolderID == folder.id)
    }

    @Test("Forgetting the folder on screen takes the window back to the start")
    func forgettingTheFolderOnScreen() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        let main = harness.composition.mainViewModel
        await harness.composition.openRecentFolder(id: folder.id)
        #expect(main.previewedFolderID == folder.id)

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.forgetFolder(id: folder.id)

        await harness.until {
            if case .drop = main.state { return true }
            return false
        }
        #expect(try harness.savedState().folders.isEmpty)
    }

    @Test("A folder forgotten in Settings leaves the main window's list of folders")
    func forgottenFolderLeavesTheMainWindow() async throws {
        let kept = CompositionHarness.folder(downloads)
        let forgotten = CompositionHarness.folder(archive)
        let harness = try CompositionHarness(state: AppState(folders: [kept, forgotten]))
        let main = harness.composition.mainViewModel
        await main.refreshRecentFolders()
        #expect(Set(main.recentFolders.map(\.id)) == [kept.id, forgotten.id])

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.forgetFolder(id: forgotten.id)

        await harness.until { main.recentFolders.map(\.id) == [kept.id] }
    }

    /// The Workbench lists the folders beside the plan, so the list has to
    /// follow Settings while a plan is up too, not only on the drop screen.
    @Test("A folder forgotten while another folder's plan is on screen leaves the list beside it")
    func forgottenFolderLeavesTheListBesideAPlan() async throws {
        let shown = CompositionHarness.folder(downloads)
        let forgotten = CompositionHarness.folder(archive)
        let harness = try CompositionHarness(
            state: AppState(customRules: [report], folders: [shown, forgotten])
        )
        let main = harness.composition.mainViewModel
        await harness.composition.openRecentFolder(id: shown.id)
        #expect(main.recentFolders.count == 2)

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.forgetFolder(id: forgotten.id)

        await harness.until { main.recentFolders.map(\.id) == [shown.id] }
        #expect(main.previewedFolderID == shown.id)
    }

    @Test("A rule made from files in the plan is offered the folders the list already files into")
    func ruleEditorKnowsTheListsFolders() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(
            state: AppState(
                customRules: [report, CompositionHarness.rule("invoice", into: "Finance/Invoices")],
                folders: [folder]
            )
        )
        harness.files.put(["report-1.txt", "holiday.jpg"], in: downloads)
        let main = harness.composition.mainViewModel
        await harness.composition.openRecentFolder(id: folder.id)

        await main.createRule(from: ["holiday.jpg"])

        let editor = try #require(main.ruleEditor)
        #expect(editor.knownFolders == ["Finance/Invoices", "report"])
        #expect(editor.folderName == "Downloads")
    }

    #if DEBUG
    @Test("Using a free tidy up in Settings › StoreKit is shown in the main window straight away")
    func storeKitPanelReachesTheMainWindow() async throws {
        let harness = try CompositionHarness(scenario: CompositionHarness.nothingBought)
        #expect(harness.composition.storeLaunch.isSimulated)

        await harness.composition.storeKitTesting.useFreeTidy()

        #expect(harness.composition.mainViewModel.access == .free(remaining: TidyAccess.freeTidies - 1))
    }
    #endif
}

@MainActor
@Suite("AppComposition — opening folders", .timeLimit(.minutes(1)))
struct AppCompositionOpeningTests {
    @Test("Every granted folder can be named, past the five chips and including the destination")
    func everyGrantIsNamed() async throws {
        let target = CompositionHarness.folder(archive)
        let others = (1...6).map {
            CompositionHarness.folder("/Users/tester/Folder \($0)", usedAt: Date(timeIntervalSince1970: Double($0)))
        }
        let harness = try CompositionHarness(
            state: AppState(folders: [target] + others, destination: .folder(id: target.id, isDated: true))
        )

        let named = await harness.composition.rememberedFolders()

        #expect(Set(named.map(\.id)) == Set(([target] + others).map(\.id)))
    }

    @Test("A remembered folder opens to its preview; one the app does not know opens nothing")
    func openingByID() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        let main = harness.composition.mainViewModel

        await harness.composition.openRecentFolder(id: FolderID())
        guard case .drop = main.state else {
            Issue.record("A folder the app does not know should leave the window where it was")
            return
        }

        await harness.composition.openRecentFolder(id: folder.id)
        #expect(main.previewedFolderID == folder.id)
    }

    /// A second shortcut, or a chip clicked, while the first folder is still
    /// being read: the first read is dropped for the second, and the first
    /// shortcut used to fail saying its folder had lost its access.
    @Test("A folder whose read something opened since overtook is not said to have failed")
    func overtakenOpenIsNoFailure() async throws {
        let first = CompositionHarness.folder(downloads)
        let second = CompositionHarness.folder(archive)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [first, second]))
        let main = harness.composition.mainViewModel
        harness.files.holdScans(of: downloads)

        let opening = Task { await harness.composition.openRecentFolder(id: first.id) }
        await harness.until { harness.files.isHoldingAScan }
        let overtaking = await harness.composition.openRecentFolder(id: second.id)
        harness.files.releaseScans(of: downloads)

        #expect(overtaking == nil)
        #expect(await opening.value == nil)
        #expect(main.previewedFolderID == second.id)
    }

    @Test("A folder opened while a tidy is moving files says so, in the window's words")
    func openWhileTidying() async throws {
        let shown = CompositionHarness.folder(downloads)
        let other = CompositionHarness.folder(archive)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [shown, other]))
        harness.files.put(["report-1.txt"], in: downloads)
        let main = harness.composition.mainViewModel
        await harness.composition.openRecentFolder(id: shown.id)
        await harness.mover.hold()
        let tidying = Task { await main.tidy() }
        await harness.until { await harness.mover.isHoldingAMove }

        let reason = await harness.composition.openRecentFolder(id: other.id)

        #expect(reason != nil)
        #expect(reason == main.notice)
        await harness.mover.release()
        await tidying.value
    }

    @Test("Folders from the Finder are granted as the Finder's, and the first of them is previewed")
    func finderOpen() async throws {
        let harness = try CompositionHarness()
        let main = harness.composition.mainViewModel

        harness.composition.openFolders(
            [URL(fileURLWithPath: downloads), URL(fileURLWithPath: desktop)],
            origin: .finder
        )
        await harness.until { main.previewedFolderID != nil }

        #expect(harness.bookmarks.minted == [.init(path: downloads, origin: .finder)])
        #expect(harness.bookmarks.setAside == [.init(path: desktop, origin: .finder)])
        #expect(try harness.savedState().folders.map(\.lastKnownPath) == [downloads])
    }

    @Test("A folder opened in the window is listed in the menu bar at once")
    func openedFolderReachesTheMenuBar() async throws {
        let harness = try CompositionHarness()

        harness.composition.openFolders([URL(fileURLWithPath: downloads)], origin: .drop)

        await harness.until { harness.menuBar.recentFolders.map(\.path) == [downloads] }
        #expect(harness.bookmarks.minted == [.init(path: downloads, origin: .drop)])
    }

    @Test("Clearing the history empties the journal the root was given")
    func clearingHistory() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(folders: [folder]))
        await harness.journal.seed(
            TidyRecord(
                performedAt: Date(timeIntervalSince1970: 1_700_000_000),
                sourceFolderID: folder.id,
                destinationFolderID: folder.id,
                sourceFolderName: "Downloads",
                entries: [
                    TidyRecordEntry(sourceRelativePath: "a.txt", destinationRelativePath: "Text/a.txt", strategy: .move)
                ],
                appVersion: "1.0"
            )
        )
        let history = harness.composition.historyViewModel
        await history.load()
        #expect(history.entries.count == 1)

        await history.clearHistory()

        #expect(await harness.journal.allRecords().isEmpty)
        #expect(history.entries.isEmpty)
    }
}

@MainActor
@Suite("AppComposition — quitting", .timeLimit(.minutes(1)))
struct AppCompositionQuitTests {
    @Test("With nothing on the move, quitting finishes at once and every watch stops")
    func idleQuit() async throws {
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [watched(downloads)]))
        harness.composition.startWatching()
        await harness.until { !harness.menuBar.statuses.isEmpty }

        #expect(await !harness.composition.isWorkInFlight)
        await harness.composition.finishWorkBeforeQuitting()

        await harness.until { harness.menuBar.statuses.isEmpty }
    }

    /// Files are moved before the journal records them; a quit that landed
    /// between the two would leave them moved with nothing saying from where.
    @Test("Quitting mid-tidy waits until the tidy has been written down")
    func quitWaitsForTheTidy() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.files.put(["report-1.txt"], in: downloads)
        let main = harness.composition.mainViewModel
        await harness.composition.openRecentFolder(id: folder.id)
        await harness.mover.hold()

        let tidying = Task { await main.tidy() }
        await harness.until { await harness.mover.isHoldingAMove }
        #expect(await harness.composition.isWorkInFlight)

        let quitting = Task { await harness.composition.finishWorkBeforeQuitting() }
        for _ in 0 ..< 50 { await Task.yield() }
        #expect(await harness.journal.allRecords().isEmpty)

        await harness.mover.release()
        await quitting.value
        #expect(await harness.journal.allRecords().count == 1)
        #expect(await !harness.composition.isWorkInFlight)
        await tidying.value
    }
}

@Suite("The version the app records in each tidy")
struct AppVersionTests {
    @Test("A bundle that states no version records version 0 rather than nothing")
    func missingVersion() throws {
        let empty = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "NoVersion-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager().createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager().removeItem(at: empty) }

        let bundle = try #require(Bundle(url: empty))

        #expect(bundle.appVersion == "0")
    }

    /// XcodeGen writes a literal unless the plist names the build setting, and
    /// a record carrying "$(MARKETING_VERSION)" says nothing about who wrote it.
    @Test("The app's own bundle records its marketing version, as numbers")
    func appVersion() {
        let parts = Bundle.main.appVersion.split(separator: ".")
        #expect(parts.count >= 2)
        #expect(parts.allSatisfy { Int($0) != nil })
    }
}


@MainActor
@Suite("AppComposition — folders coming back, reminders going away", .timeLimit(.minutes(1)))
struct AppCompositionRecoveryTests {
    /// The bug: re-granting refreshed only the menu bar's list. A watch that
    /// stopped when the folder was lost stayed stopped until the next launch,
    /// and the menu bar said it could not open the folder just opened.
    @Test("A watched folder granted again is watched again, and the menu bar stops calling it lost")
    func reGrantRestartsTheWatch() async throws {
        let folder = watched(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.files.put(["report-1.txt"], in: downloads)
        harness.access.shut(folder.id)
        harness.composition.startWatching()
        await harness.until { harness.menuBar.statuses.first?.condition == .accessLost }

        harness.access.reopen(folder.id)
        harness.composition.openFolders([URL(fileURLWithPath: downloads)], origin: .drop)

        await harness.until { harness.menuBar.statuses.first?.condition == .readable }
        await harness.until { harness.menuBar.hasWorkReady }
        await harness.until { harness.folderChanges.watchedPaths.contains(downloads) }
        await harness.composition.stopWatching()
    }

    @Test("Waking, a disk mounting or the clock changing has every watched folder looked at again")
    func systemChangesReapplyWatching() async throws {
        let folder = watched(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.access.shut(folder.id)
        harness.composition.startWatching()
        await harness.until { harness.menuBar.statuses.first?.condition == .accessLost }

        harness.access.reopen(folder.id)
        harness.files.put(["report-1.txt"], in: downloads)
        await harness.composition.systemDidChange()

        await harness.until { harness.menuBar.hasWorkReady }
        await harness.composition.stopWatching()
    }

    @Test("A disk mounting reads again only when a watched folder could not be read")
    func mountReadsOnlyWhatItCouldBringBack() async throws {
        let folder = watched(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.files.put(["report-1.txt"], in: downloads)
        harness.composition.startWatching()
        await harness.until { harness.menuBar.hasWorkReady }
        let readsBefore = harness.files.scanCount

        await harness.composition.volumeDidMount()
        #expect(harness.files.scanCount == readsBefore)

        harness.access.shut(folder.id)
        await harness.composition.systemDidChange()
        await harness.until { harness.menuBar.statuses.first?.condition == .accessLost }
        harness.access.reopen(folder.id)

        await harness.composition.volumeDidMount()
        await harness.until { harness.menuBar.statuses.first?.condition == .readable }
        await harness.composition.stopWatching()
    }

    /// Spec 03 §4.8: quitting stops everything. A reminder is the system's to
    /// deliver, so one left registered went on arriving after Quit.
    @Test("Quitting takes away the reminders still to come")
    func quittingWithdrawsReminders() async throws {
        var folder = CompositionHarness.folder(downloads)
        folder.profile.schedule = TidySchedule(isEnabled: true)
        let harness = try CompositionHarness(state: AppState(folders: [folder]))
        await harness.composition.applyReminders()
        #expect(harness.reminders.scheduled.last?.map(\.folderID) == [folder.id])

        await harness.composition.finishWorkBeforeQuitting()

        #expect(harness.reminders.withdrawn == 1)
        // And nothing put back on the way out.
        await harness.composition.applyReminders()
        #expect(harness.reminders.scheduled.count == 1)
    }

    @Test("At launch, a forgotten folder's grant is kept while History names it, and let go once it does not")
    func launchPrunesRetiredGrants() async throws {
        let named = CompositionHarness.folder(downloads)
        let unnamed = CompositionHarness.folder(desktop)
        var state = AppState()
        state.retiredFolders = [named, unnamed]
        let harness = try CompositionHarness(state: state)
        await harness.journal.seed(
            TidyRecord(
                performedAt: Date(timeIntervalSince1970: 1_700_000_000),
                sourceFolderID: named.id,
                destinationFolderID: named.id,
                sourceFolderName: "Downloads",
                entries: [TidyRecordEntry(sourceRelativePath: "a.txt", destinationRelativePath: "Text/a.txt", strategy: .move)],
                appVersion: "1.0"
            )
        )

        harness.composition.startWatching()

        await harness.until { (try? harness.savedState().retiredFolders.map(\.id)) == [named.id] }
        await harness.composition.stopWatching()
    }

    /// The trap the forgotten folder's kept grant closes: History offered Undo
    /// and the undo could never be made to work again.
    @Test("A tidy of a folder forgotten in Settings can still be undone from History")
    func undoAfterForgetting() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(customRules: [report], folders: [folder]))
        harness.files.put(["report-1.txt"], in: downloads)
        let main = harness.composition.mainViewModel
        await harness.composition.openRecentFolder(id: folder.id)
        await main.tidy()
        let record = try #require(await harness.journal.allRecords().first)

        let settings = await harness.composition.makeSettingsViewModel()
        await settings.forgetFolder(id: folder.id)
        #expect(try harness.savedState().folders.isEmpty)

        let history = harness.composition.historyViewModel
        await history.load()
        await history.undo(id: record.id)

        #expect(await harness.mover.performed.count == 2)
        #expect(await harness.journal.allRecords().first?.undoState == .fullyUndone)
    }

    /// The bug: the write that switched the reminder on waited on the
    /// permission prompt, so every later edit of the folder queued behind it —
    /// shown as made, not saved, and lost if the app was quit first.
    @Test("A reminder edited while macOS is still asking permission is saved straight away")
    func editsDuringThePromptAreSaved() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(folders: [folder]))
        harness.reminders.holdPrompt()
        let settings = await harness.composition.makeSettingsViewModel()
        let profile = settings.makeProfileEditor(for: try #require(settings.snapshot.folders.first))
        await profile.load()

        let switchingOn = Task { await profile.setScheduleEnabled(true) }
        await harness.until { harness.reminders.isPromptShown }
        let moving = Task { await profile.setScheduleTime(hour: 9, minute: 0) }

        await harness.until { (try? harness.savedState().folders.first?.profile.schedule.hour) == 9 }
        #expect(harness.reminders.scheduled.isEmpty)

        harness.reminders.answerPrompt()
        await switchingOn.value
        await moving.value

        await harness.until { harness.reminders.scheduled.last?.first?.schedule.hour == 9 }
        #expect(profile.reminderHint == nil)
    }

    @Test("Forgetting a folder History never names gives its permission up at once")
    func forgettingAnUntidiedFolderLetsItsGrantGo() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(folders: [folder]))
        let settings = await harness.composition.makeSettingsViewModel()

        await settings.forgetFolder(id: folder.id)

        #expect(try harness.savedState().retiredFolders.isEmpty)
        #expect(try harness.savedState().folders.isEmpty)
    }

    @Test("Forgetting a folder History names keeps its permission for undo")
    func forgettingATidiedFolderKeepsItsGrant() async throws {
        let folder = CompositionHarness.folder(downloads)
        let harness = try CompositionHarness(state: AppState(folders: [folder]))
        await harness.journal.seed(
            TidyRecord(
                performedAt: Date(timeIntervalSince1970: 1_700_000_000),
                sourceFolderID: folder.id,
                destinationFolderID: folder.id,
                sourceFolderName: "Downloads",
                entries: [TidyRecordEntry(sourceRelativePath: "a.txt", destinationRelativePath: "Text/a.txt", strategy: .move)],
                appVersion: "1.0"
            )
        )
        let settings = await harness.composition.makeSettingsViewModel()

        await settings.forgetFolder(id: folder.id)

        #expect(try harness.savedState().retiredFolders.map(\.id) == [folder.id])

        let history = harness.composition.historyViewModel
        await history.load()
        await history.clearHistory()
        #expect(try harness.savedState().retiredFolders.isEmpty)
    }
}
