import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// What a person reads about a watched folder: in the menu bar, and beside a
/// file the plan leaves alone because the folder is watched.
@MainActor
@Suite("Watching — what is said about it")
struct WatchWordingTests {
    private func row(_ condition: WatchStatus.Condition, ready: Int = 3, waiting: Int = 2) -> WatchedFolderStatus {
        WatchedFolderStatus(id: FolderID(), displayName: "Downloads", readyCount: ready, waitingCount: waiting, condition: condition)
    }

    // MARK: The menu bar

    @Test(
        "A folder that cannot be read says why, in words asking something different of the reader",
        arguments: [
            (WatchStatus.Condition.accessLost, "Sortbot can no longer open this folder"),
            (.outOfReach, "Waiting for its disk to be connected"),
            (.refused(.inTrash), "This folder is in the Trash"),
            (.refused(.libraryFolder), "Sortbot can't sort this folder where it is now"),
            (.destinationUnavailable, "Sortbot can't reach the folder it files into")
        ]
    )
    func unreadableFoldersSayWhy(condition: WatchStatus.Condition, summary: String) {
        let status = row(condition)

        #expect(status.summary == summary)
        #expect(!status.isReady)
    }

    @Test("A readable folder counts what is ready and what is still settling")
    func readableFoldersCount() {
        #expect(row(.readable).summary == "3 ready, 2 still settling")
        #expect(row(.readable).isReady)
    }

    @Test("A folder out of reach offers no preview and adds nothing to the badge")
    func outOfReachOffersNothing() {
        let away = row(.outOfReach, ready: 9)
        let here = row(.readable, ready: 2, waiting: 0)
        let viewModel = MenuBarViewModel(statuses: [away, here])

        #expect(viewModel.folders.first { $0.id == away.id }?.offersPreview == false)
        #expect(viewModel.badgeSummary == "2 files ready in Downloads")
    }

    @Test("A watched folder that is not among the recent ones is listed lost only when its grant is")
    func watchedOnlyRowsCarryLossOnlyWhenLost() {
        let viewModel = MenuBarViewModel(statuses: [row(.outOfReach), row(.accessLost)])

        #expect(viewModel.folders.map(\.hasLostAccess) == [false, true])
    }

    // MARK: Beside a file the plan leaves alone

    private let candidate = FileCandidate(relativePath: "report.pdf")

    private var london: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    @Test("A settling file says when it will be offered, in the reader's own time")
    func settlingSaysWhen() {
        let settles = Date(timeIntervalSince1970: 1_800_000_000)
        let skipped = SkippedEntry(candidate: candidate, reason: .settling, settlesAt: settles)
        let when = settles.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened, locale: london.locale!, calendar: london, timeZone: london.timeZone)
        )

        let explanation = SkipWording.explanation(for: skipped, calendar: london)

        #expect(explanation.contains(when))
        #expect(explanation.hasPrefix("New here"))
        // And where to change it, since "later" is a setting.
        #expect(explanation.contains("Settings › Folders"))
    }

    @Test("A settling file whose arrival is unknown says it stays while the folder is watched")
    func settlingWithoutAMoment() {
        let skipped = SkippedEntry(candidate: candidate, reason: .settling)

        #expect(SkipWording.explanation(for: skipped).contains("for as long as the folder is watched"))
    }

    @Test("A file moved back says how to have it tidied again")
    func movedBackSaysHowToUndo() {
        let skipped = SkippedEntry(candidate: candidate, reason: .movedBack)

        #expect(SkipWording.explanation(for: skipped).contains("Settings › Folders"))
    }

    /// The first Forget in Settings › Folders forgets the whole folder, and
    /// "Forget it in Settings › Folders" sent people to it. The one meant is
    /// in the folder's Rules… sheet, beside the file, under the files moved
    /// back: each step is named as the screen labels it, in both languages,
    /// so a label renamed is a hint that fails here rather than one that
    /// quietly points nowhere.
    @Test("A file moved back names each step to its Forget as the screen labels it", arguments: ["en", "pl"])
    func movedBackNamesTheWay(language: String) throws {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:))
        )
        func label(_ key: String) -> String {
            bundle.localizedString(forKey: key, value: nil, table: nil)
        }
        // The English is the key.
        let key = SkipWording.explanation(for: SkippedEntry(candidate: candidate, reason: .movedBack))
        let hint = label(key)

        #expect(hint != key || language == "en", "no \(language) translation")
        for step in ["Folders", "Rules…", "Files you moved back", "Forget"] {
            #expect(hint.contains(label(step)), "\(language) hint does not name \(label(step))")
        }
        // Rules… comes before the Forget it leads to.
        let rules = try #require(hint.range(of: label("Rules…")))
        let forget = try #require(hint.range(of: label("Forget"), options: .backwards))
        #expect(rules.upperBound <= forget.lowerBound)
    }

    @Test("Every reason has a phrase, a title and an explanation longer than either", arguments: SkipReason.allCases)
    func everyReasonIsWorded(reason: SkipReason) {
        let skipped = SkippedEntry(candidate: candidate, reason: reason, settlesAt: Date(timeIntervalSince1970: 0))

        #expect(!SkipWording.phrase(reason).isEmpty)
        #expect(!SkipWording.title(reason).isEmpty)
        #expect(SkipWording.title(reason).lowercased() == SkipWording.phrase(reason).lowercased())
        #expect(SkipWording.explanation(for: skipped).count > SkipWording.title(reason).count)
    }

    @Test("The Trash is named when a folder is refused for being in it")
    func trashRefusalIsWorded() {
        #expect(FailureMessage.text(for: TidyError.folderRefused(.inTrash)).contains("Trash"))
    }

    /// The folder being tidied is fine; it is the one filed into that needs
    /// seeing to, and the message must not read as though it were the other.
    /// Every reason, and each its own: the home folder chosen as the
    /// destination in Settings used to read "can't tidy your home folder",
    /// which answered a question nobody had asked.
    @Test("A refused destination is said as the folder filed into", arguments: [
        ProtectedLocationReason.inTrash, .libraryFolder, .homeRoot, .volumeRoot, .systemLocation, .insideAPackage,
        .otherUsers, .hiddenFolder, .timeMachineBackup, .readOnlyVolume
    ])
    func destinationRefusalNamesTheDestination(reason: ProtectedLocationReason) {
        let message = FailureMessage.text(for: TidyError.destinationRefused(reason))

        #expect(message.contains("file into") || message.contains("files into"), "\(message)")
        #expect(!message.contains("sort your") && !message.contains("can't sort"), "\(message)")
        #expect(message != FailureMessage.text(for: TidyError.folderRefused(reason)))
    }
}
