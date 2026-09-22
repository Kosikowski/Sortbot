import Testing
import TidyDomain
@testable import TidyUI

private func status(
    _ name: String,
    ready: Int,
    waiting: Int = 0,
    hasLostAccess: Bool = false
) -> WatchedFolderStatus {
    WatchedFolderStatus(
        id: FolderID(),
        displayName: name,
        readyCount: ready,
        waitingCount: waiting,
        hasLostAccess: hasLostAccess
    )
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
            statuses: [status("Downloads", ready: 4, hasLostAccess: true)]
        )

        #expect(viewModel.isWatching)
        #expect(!viewModel.hasWorkReady)
        #expect(viewModel.badgeSummary == nil)
    }

    @Test("A folder that can no longer be opened says so instead of showing a count")
    func lostAccessIsSaidOutLoud() {
        let lost = status("Downloads", ready: 4, waiting: 2, hasLostAccess: true)

        // Silence, or a stale count, reads as a folder where nothing is
        // happening — the one thing it is not.
        #expect(lost.summary == "Tidy Folders can no longer open this folder")
        #expect(!lost.isReady)
    }

    @Test("A reachable folder still counts alongside one that is not")
    func oneLostFolderDoesNotSilenceTheRest() {
        let viewModel = MenuBarViewModel(statuses: [
            status("Downloads", ready: 4, hasLostAccess: true),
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
}
