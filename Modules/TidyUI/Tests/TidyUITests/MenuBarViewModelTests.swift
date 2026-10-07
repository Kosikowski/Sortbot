import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

private func status(
    _ name: String,
    ready: Int,
    waiting: Int = 0,
    condition: WatchStatus.Condition = .readable
) -> WatchedFolderStatus {
    WatchedFolderStatus(
        id: FolderID(),
        displayName: name,
        readyCount: ready,
        waitingCount: waiting,
        condition: condition
    )
}

private func recent(_ name: String, hasLostAccess: Bool = false) -> RecentFolder {
    RecentFolder(id: FolderID(), displayName: name, path: "/Users/tester/\(name)", hasLostAccess: hasLostAccess)
}

@MainActor
@Suite("MenuBarViewModel")
struct MenuBarViewModelTests {
    @Test("With nothing watched the menu bar says nothing")
    func idle() {
        let viewModel = MenuBarViewModel()

        #expect(!viewModel.isWatching)
        #expect(!viewModel.hasWorkReady)
        #expect(viewModel.badgeSummary == nil)
    }

    @Test("A watched folder with nothing ready does not badge the icon")
    func watchingButNothingReady() {
        let viewModel = MenuBarViewModel(statuses: [status("Downloads", ready: 0, waiting: 3)])

        #expect(viewModel.isWatching)
        // Files still inside their grace period are not something to nag about.
        #expect(!viewModel.hasWorkReady)
        #expect(viewModel.badgeSummary == nil)
    }

    @Test("A folder that can no longer be opened badges nothing, whatever it last counted")
    func lostAccessDoesNotBadge() {
        // The counts are the last ones that were true, not a claim about the
        // folder now: badging them would put a number on the icon that nobody
        // can stand behind, over a preview that could only fail.
        let viewModel = MenuBarViewModel(
            statuses: [status("Downloads", ready: 4, condition: .accessLost)]
        )

        #expect(viewModel.isWatching)
        #expect(!viewModel.hasWorkReady)
        #expect(viewModel.badgeSummary == nil)
    }

    @Test("A folder that can no longer be opened says so instead of showing a count")
    func lostAccessIsSaidOutLoud() {
        let lost = status("Downloads", ready: 4, waiting: 2, condition: .accessLost)

        // Silence, or a stale count, reads as a folder where nothing is
        // happening — the one thing it is not.
        #expect(lost.summary == "Sortbot can no longer open this folder")
        #expect(!lost.isReady)
    }

    @Test("A reachable folder still counts alongside one that is not")
    func oneLostFolderDoesNotSilenceTheRest() {
        let viewModel = MenuBarViewModel(statuses: [
            status("Downloads", ready: 4, condition: .accessLost),
            status("Desktop", ready: 3)
        ])

        #expect(viewModel.hasWorkReady)
        #expect(viewModel.badgeSummary == "3 files ready in Desktop")
    }

    @Test("Files past their grace period badge the icon and name the folder")
    func readyFilesBadge() {
        let viewModel = MenuBarViewModel(statuses: [status("Downloads", ready: 4)])

        #expect(viewModel.hasWorkReady)
        #expect(viewModel.badgeSummary == "4 files ready in Downloads")
    }

    @Test("One ready file is described in the singular")
    func singularBadge() {
        let viewModel = MenuBarViewModel(statuses: [status("Desktop", ready: 1)])

        #expect(viewModel.badgeSummary == "1 file ready in Desktop")
    }

    @Test("Several folders are summed rather than listed")
    func multipleFoldersBadge() {
        let viewModel = MenuBarViewModel(statuses: [
            status("Downloads", ready: 4),
            status("Desktop", ready: 2),
            status("Inbox", ready: 0, waiting: 9)
        ])

        #expect(viewModel.badgeSummary == "6 files ready across 2 folders")
    }

    @Test(
        "Each row says what is ready and what is still settling",
        arguments: [
            (0, 0, "Nothing waiting"),
            (0, 1, "1 file still settling"),
            (0, 5, "5 files still settling"),
            (1, 0, "1 file ready"),
            (3, 0, "3 files ready"),
            (1, 1, "1 ready, 1 still settling"),
            (2, 7, "2 ready, 7 still settling")
        ]
    )
    func rowSummaries(ready: Int, waiting: Int, expected: String) {
        #expect(status("Downloads", ready: ready, waiting: waiting).summary == expected)
    }

    @Test("Updating replaces what the menu bar shows")
    func update() {
        let viewModel = MenuBarViewModel(statuses: [status("Downloads", ready: 4)])

        viewModel.update([status("Desktop", ready: 0, waiting: 1)])

        #expect(viewModel.statuses.map(\.displayName) == ["Desktop"])
        #expect(!viewModel.hasWorkReady)
    }

    // MARK: The folders it lists

    @Test("The last three folders are listed, whether or not they are watched")
    func lastThreeRecentFolders() {
        let viewModel = MenuBarViewModel(
            recentFolders: ["Projects", "Downloads", "Desktop", "Screenshots"].map { recent($0) }
        )

        #expect(viewModel.folders.map(\.displayName) == ["Projects", "Downloads", "Desktop"])
        // Never counted, so a fresh look is always worth offering.
        #expect(viewModel.folders.allSatisfy { $0.offersPreview && $0.summary == nil })
    }

    @Test("A recent folder that is watched carries what watching says about it")
    func recentAndWatched() {
        let downloads = recent("Downloads")
        let watched = WatchedFolderStatus(id: downloads.id, displayName: "Downloads", readyCount: 0, waitingCount: 2)
        let viewModel = MenuBarViewModel(statuses: [watched], recentFolders: [downloads])

        #expect(viewModel.folders.count == 1)
        #expect(viewModel.folders.first?.summary == "2 files still settling")
        // Watching says nothing is ready, and the row says so by offering nothing.
        #expect(viewModel.folders.first?.offersPreview == false)
    }

    @Test("A watched folder outside the last three is still listed, after them")
    func watchedBeyondTheRecentOnes() {
        let viewModel = MenuBarViewModel(
            statuses: [status("Archive", ready: 12)],
            recentFolders: ["Projects", "Downloads", "Desktop"].map { recent($0) }
        )

        // The icon is badged for Archive; the menu cannot leave it out.
        #expect(viewModel.folders.map(\.displayName) == ["Projects", "Downloads", "Desktop", "Archive"])
        #expect(viewModel.folders.last?.offersPreview == true)
    }

    @Test("A recent folder that can no longer be opened says so and offers nothing")
    func lostRecentFolder() {
        let viewModel = MenuBarViewModel(recentFolders: [recent("Backup", hasLostAccess: true)])

        #expect(viewModel.folders.first?.summary == "Sortbot can no longer open this folder")
        #expect(viewModel.folders.first?.offersPreview == false)
    }

    @Test("A folder added since is listed at the next update")
    func updatingRecentFolders() {
        let viewModel = MenuBarViewModel(recentFolders: [recent("Downloads")])

        viewModel.updateRecentFolders([recent("Invoices"), recent("Downloads")])

        #expect(viewModel.folders.map(\.displayName) == ["Invoices", "Downloads"])
    }
}
