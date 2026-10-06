import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyPersistence

/// A real directory, removed when the test finishes.
private final class Scratch {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyPersistence-Retired-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)

/// A forgotten folder whose tidies are still in History: off every list, but
/// with its grant kept so those tidies can still be undone.
@Suite("AppStateStore — folders forgotten while History still names them")
struct RetiredFolderTests {
    private func remember(
        _ store: AppStateStore,
        _ path: String = "/Users/tester/Downloads",
        identity: String? = "volume:1",
        bookmark: String = "grant",
        at moment: Date = now
    ) async throws -> RememberedFolder {
        try await store.remember(
            url: URL(fileURLWithPath: path),
            bookmark: Data(bookmark.utf8),
            identity: identity,
            now: moment
        )
    }

    @Test("A forgotten folder leaves every list, and keeps its grant for undo")
    func forgettingKeepsTheGrant() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store)
        try await store.updateProfile(for: folder.id) {
            $0.watchPolicy = WatchPolicy(isEnabled: true)
            $0.schedule = TidySchedule(isEnabled: true)
        }

        try await store.forgetFolder(id: folder.id)

        let state = await store.currentState()
        #expect(state.folders.isEmpty)
        #expect(state.chipFolders.isEmpty)
        #expect(state.watchedFolders.isEmpty)
        #expect(state.scheduledFolders.isEmpty)
        #expect(state.rememberedFolderIDs.isEmpty)
        #expect(state.retiredFolders.map(\.id) == [folder.id])
        #expect(state.grantedFolder(id: folder.id)?.lastKnownPath == "/Users/tester/Downloads")
        // Its profile went with it: the watch and the reminder are gone.
        #expect(state.retiredFolders.first?.profile == .empty)
        #expect(await store.bookmark(for: folder.id) == Data("grant".utf8))
    }

    @Test("A forgotten folder's grant is let go once History no longer names it")
    func pruningLetsGo() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let kept = try await remember(store, "/Users/tester/Downloads", identity: "volume:1")
        let dropped = try await remember(store, "/Users/tester/Desktop", identity: "volume:2")
        try await store.forgetFolder(id: kept.id)
        try await store.forgetFolder(id: dropped.id)

        try await store.pruneRetiredFolders(keeping: [kept.id])

        #expect(await store.currentState().retiredFolders.map(\.id) == [kept.id])
        #expect(await store.bookmark(for: dropped.id) == nil)
        #expect(await store.bookmark(for: kept.id) != nil)
    }

    @Test("Clearing History lets every forgotten folder's grant go")
    func pruningWithNothingReferenced() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store)
        try await store.forgetFolder(id: folder.id)

        try await store.pruneRetiredFolders(keeping: [])

        #expect(await store.currentState().retiredFolders.isEmpty)
        #expect(await store.currentState().storedRetiredFolders == nil)
    }

    @Test("Pruning never touches a folder still remembered")
    func pruningLeavesRememberedFoldersAlone() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store)

        try await store.pruneRetiredFolders(keeping: [])

        #expect(await store.currentState().folders.map(\.id) == [folder.id])
        #expect(await store.bookmark(for: folder.id) != nil)
    }

    /// The trap: History offered Undo, the undo said to open the folder again,
    /// and opening it minted an id History had never heard of.
    @Test("A forgotten folder handed over again comes back under the id History knows")
    func reGrantingRevivesTheSameFolder() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store, bookmark: "old")
        try await store.updateProfile(for: folder.id) { $0.watchPolicy = WatchPolicy(isEnabled: true) }
        try await store.forgetFolder(id: folder.id)

        let again = try await remember(store, "/Users/tester/Inbox", identity: "volume:1", bookmark: "new", at: now.addingTimeInterval(60))

        #expect(again.id == folder.id)
        let state = await store.currentState()
        #expect(state.folders.map(\.id) == [folder.id])
        #expect(state.retiredFolders.isEmpty)
        // Where it is now, under the grant just given.
        #expect(again.lastKnownPath == "/Users/tester/Inbox")
        #expect(again.displayName == "Inbox")
        #expect(await store.bookmark(for: folder.id) == Data("new".utf8))
        // And nothing else of what it had: forgetting it was a decision.
        #expect(again.profile == .empty)
    }

    @Test("Without an identity, a forgotten folder is recognised by its path, in any case")
    func reGrantingByPath() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store, "/Users/tester/Downloads", identity: nil)
        try await store.forgetFolder(id: folder.id)

        let again = try await remember(store, "/Users/tester/downloads", identity: nil)

        #expect(again.id == folder.id)
    }

    @Test("Another directory at a forgotten folder's old path is a stranger")
    func anotherDirectoryAtTheSamePathIsNew() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store, "/Users/tester/Downloads", identity: "volume:1")
        try await store.forgetFolder(id: folder.id)

        let stranger = try await remember(store, "/Users/tester/Downloads", identity: "volume:99")

        #expect(stranger.id != folder.id)
        #expect(await store.currentState().retiredFolders.map(\.id) == [folder.id])
    }

    @Test("A forgotten folder's grant follows it when undo resolves it")
    func resolvingARetiredFolderUpdatesIt() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store)
        try await store.forgetFolder(id: folder.id)

        try await store.setBookmark(Data("fresh".utf8), for: folder.id)
        try await store.markAccessLost(id: folder.id)
        #expect(await store.currentState().retiredFolders.first?.hasLostAccess == true)
        try await store.markResolved(id: folder.id, at: "/Users/tester/Renamed")

        let retired = try #require(await store.currentState().retiredFolders.first)
        #expect(retired.hasLostAccess == false)
        #expect(retired.lastKnownPath == "/Users/tester/Renamed")
        #expect(retired.displayName == "Renamed")
        #expect(await store.bookmark(for: folder.id) == Data("fresh".utf8))
        // Still forgotten: resolving it for undo is not remembering it.
        #expect(await store.currentState().folders.isEmpty)
    }

    @Test("Forgetting a folder twice, or one never remembered, keeps nothing twice")
    func forgettingIsIdempotent() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store)

        try await store.forgetFolder(id: folder.id)
        try await store.forgetFolder(id: folder.id)
        try await store.forgetFolder(id: FolderID())

        #expect(await store.currentState().retiredFolders.map(\.id) == [folder.id])
    }

    @Test("Forgotten, brought back and forgotten again, a folder is kept once")
    func forgetReviveForget() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let folder = try await remember(store)
        try await store.forgetFolder(id: folder.id)
        _ = try await remember(store)

        try await store.forgetFolder(id: folder.id)

        #expect(await store.currentState().retiredFolders.map(\.id) == [folder.id])
    }

    @Test("The grants kept for History survive a relaunch")
    func survivesRelaunch() async throws {
        let scratch = try Scratch()
        let folder: RememberedFolder
        do {
            let store = try AppStateStore(directory: scratch.url)
            folder = try await remember(store)
            try await store.forgetFolder(id: folder.id)
        }

        let reopened = try AppStateStore(directory: scratch.url)

        #expect(await reopened.currentState().retiredFolders.map(\.id) == [folder.id])
        #expect(await reopened.bookmark(for: folder.id) == Data("grant".utf8))
    }

    @Test("A state written before forgotten folders were kept reads as having none")
    func olderStateHasNoRetiredFolders() throws {
        let state = try JSONDecoder().decode(
            AppState.self,
            from: Data(#"{"schemaVersion":3,"options":{"includesSubfolders":false,"movesFolders":false,"removesEmptiedFolders":false,"defaultConflictResolution":"keepBoth","datalessPolicy":"skip","destinationPrefix":""},"exclusions":{"ignoredRelativePaths":[],"ignoredNameGlobs":[],"skipsHiddenFiles":true,"skipsSymbolicLinks":true},"customRules":[],"folders":[]}"#.utf8)
        )

        #expect(state.retiredFolders.isEmpty)
    }
}

@Suite("AppState — folders tidies file into are not chips")
struct DestinationChipTests {
    private func folder(_ name: String, usedAt seconds: TimeInterval, destination: DestinationSetting? = nil) -> RememberedFolder {
        RememberedFolder(
            bookmark: Data(),
            lastKnownPath: "/Users/tester/\(name)",
            displayName: name,
            lastUsedAt: Date(timeIntervalSince1970: seconds),
            profile: FolderProfile(destination: destination)
        )
    }

    /// The bug: only the global destination was left out, so picking a
    /// destination for one folder — which stamps it as just used — put that
    /// archive first in the window and in the menu bar.
    @Test("A folder one folder files into is not offered as a folder to tidy")
    func aFoldersOwnDestinationIsNotAChip() {
        let archive = folder("Archive", usedAt: 3)
        let downloads = folder("Downloads", usedAt: 1, destination: .folder(id: archive.id, isDated: false))
        let desktop = folder("Desktop", usedAt: 2)

        let state = AppState(folders: [archive, downloads, desktop])

        #expect(state.chipFolders.map(\.displayName) == ["Desktop", "Downloads"])
        #expect(state.destinationFolderIDs == [archive.id])
        // Still remembered, still listed under Folders.
        #expect(state.folders.contains { $0.id == archive.id })
    }

    @Test("The global destination and each folder's own are all left out")
    func everyDestinationIsLeftOut() {
        let global = folder("Global", usedAt: 5)
        let own = folder("Own", usedAt: 4)
        let downloads = folder("Downloads", usedAt: 1, destination: .folder(id: own.id, isDated: true))

        let state = AppState(folders: [global, own, downloads], destination: .folder(id: global.id, isDated: false))

        #expect(state.chipFolders.map(\.displayName) == ["Downloads"])
        #expect(state.destinationFolderIDs == [global.id, own.id])
    }

    @Test("Filing in place names no folder to leave out")
    func inPlaceLeavesNothingOut() {
        let downloads = folder("Downloads", usedAt: 1, destination: .inPlace)

        let state = AppState(folders: [downloads])

        #expect(state.destinationFolderIDs.isEmpty)
        #expect(state.chipFolders.map(\.displayName) == ["Downloads"])
    }
}
