import Foundation
import PurchaseCore
import SwiftUI
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

private func entry(
    _ path: String,
    to directory: String = "Images",
    rule: String = "builtin.images",
    conflict: ConflictKind? = nil,
    cloud: CloudStatus = .local,
    selected: Bool = true
) -> PlanEntry {
    PlanEntry(
        candidate: FileCandidate(relativePath: path, cloudStatus: cloud),
        ruleID: RuleID(rule),
        destinationDirectory: directory,
        intendedName: URL(filePath: path).lastPathComponent,
        numberedName: conflict == nil ? nil : "2 \(URL(filePath: path).lastPathComponent)",
        conflict: conflict,
        isSelected: selected
    )
}

private func group(_ title: String, _ entries: [PlanEntry], rule: String = "builtin.images") -> PlanGroup {
    PlanGroup(ruleID: RuleID(rule), title: title, entries: entries)
}

private func failure(_ path: String) -> MoveFailure {
    MoveFailure(
        operation: FileOperation(sourceRelativePath: path, destinationRelativePath: "x/\(path)", resolution: .keepBoth),
        reason: "failed"
    )
}

@Suite("PlanDigest — empty, one and many")
struct PlanDigestEdgeTests {
    @Test("An empty plan has nothing to move, keep, look at or list")
    func emptyPlan() {
        let digest = PlanDigest(plan: TidyPlan())

        #expect(digest.movingCount == 0)
        #expect(digest.stayingCount == 0)
        #expect(digest.folderCount == 0)
        #expect(digest.needsALookCount == 0)
        #expect(digest.entriesNeedingALook.isEmpty)
        #expect(digest.candidatesByName.isEmpty)
    }

    @Test("Folders are counted once each, and only where something is going")
    func folderCount() {
        var plan = TidyPlan(groups: [
            group("Images", [entry("a.png"), entry("b.png")]),
            group("PDFs", [entry("c.pdf", to: "PDFs")], rule: "builtin.pdfs"),
            group("Shots", [entry("s1.png", to: "Shots/2026-09"), entry("s2.png", to: "Shots/2026-08")], rule: "custom.shots")
        ])
        #expect(PlanDigest(plan: plan).folderCount == 4)

        plan.setSelected(false, entryID: "c.pdf")
        #expect(PlanDigest(plan: plan).folderCount == 3)
    }

    @Test("A clash settled by skipping still wants a look, and stays")
    func skippedClash() {
        var clash = entry("logo.png", conflict: .existingFile)
        clash.setResolution(.skip)
        let digest = PlanDigest(plan: TidyPlan(groups: [group("Images", [clash])]))

        #expect(digest.fate(of: clash) == .needsALook)
        #expect(digest.movingCount == 0)
        #expect(digest.stayingCount == 1)
    }

    @Test("A file no group took stays")
    func filesWithNoEntryStay() {
        let skipped = FileCandidate(relativePath: "~$Budget.xlsx")
        let digest = PlanDigest(plan: TidyPlan(
            groups: [group("Images", [entry("a.png")])],
            skipped: [SkippedEntry(candidate: skipped, reason: .excluded)]
        ))

        #expect(digest.fate(of: nil) == .stays)
        #expect(digest.stayingCount == 1)
    }

    @Test("Two remarks about one file: the first is the one kept")
    func duplicateRemarks() throws {
        let file = entry("r.pdf", to: "PDFs")
        let first = try #require(CategorySuggestion(relativePath: "r.pdf", category: .receipt))
        let second = try #require(CategorySuggestion(relativePath: "r.pdf", category: .invoice))
        let digest = PlanDigest(plan: TidyPlan(groups: [group("PDFs", [file])]), suggestions: [first, second])

        #expect(digest.suggestion(for: file) == first)
        #expect(digest.attention(for: file) == [.suggestion])
    }

    @Test("Files in subfolders are listed by their own names, accents sorted with their letters")
    func namesNotPaths() {
        let digest = PlanDigest(plan: TidyPlan(
            groups: [group("Images", [entry("b/apple.png"), entry("a/zebra.png")])],
            unsorted: [FileCandidate(relativePath: "Ärger.txt")]
        ))

        #expect(digest.candidatesByName.map(\.name) == ["apple.png", "Ärger.txt", "zebra.png"])
    }

    @Test("In a folder two rules fill, each file says which rule took it; in a folder one rule fills, none does")
    func whichRuleTookIt() throws {
        let invoices = TidyRule(
            id: RuleID("custom.invoices"), name: "Invoices", destinationSubpath: "Finance", condition: .nameContains("invoice")
        )
        let receipts = TidyRule(
            id: RuleID("custom.receipts"), name: "Receipts", destinationSubpath: "Finance", condition: .nameContains("receipt")
        )
        let files = [FileCandidate(relativePath: "invoice-1.pdf"), FileCandidate(relativePath: "receipt-1.pdf")]

        let shared = try #require(
            TidyPlanner().makePlan(candidates: files, rules: RuleSet(custom: [invoices, receipts], builtIn: []), now: Date(timeIntervalSince1970: 1_800_000_000))
                .groups.first
        )
        #expect(shared.entries.map { ruleHelp($0, in: shared) } == [
            "Taken by the rule “Invoices”", "Taken by the rule “Receipts”"
        ])

        let alone = try #require(
            TidyPlanner().makePlan(candidates: files, rules: RuleSet(custom: [invoices], builtIn: []), now: Date(timeIntervalSince1970: 1_800_000_000))
                .groups.first
        )
        #expect(alone.entries.map { ruleHelp($0, in: alone) } == [""])
    }

    @Test("A file with every reason is listed once, under the first")
    func everyReasonAtOnce() throws {
        let busy = entry("busy.png", conflict: .existingFile, cloud: .dataless, selected: false)
        let remark = try #require(CategorySuggestion(relativePath: "busy.png", category: .receipt))
        // A ticked file beside it: alone, unticking it would switch its group
        // off, which is one decision and not a reason of the file's own.
        let digest = PlanDigest(
            plan: TidyPlan(groups: [group("Images", [busy, entry("ticked.png")])]),
            suggestions: [remark]
        )

        #expect(digest.attention(for: busy) == PlanDigest.Attention.allCases)
        #expect(digest.entriesNeedingALook.map(\.attention) == [.nameClash])
        #expect(digest.needsALookCount == 1)
    }
}

@Suite("TidiedFolder — where things went, when some did not")
struct TidiedFolderEdgeTests {
    @Test("Nothing tidied lists nothing")
    func nothing() {
        #expect(TidiedFolder.list(plan: TidyPlan(), failures: []).isEmpty)
    }

    /// Known by directory, a dated rule's "Screenshots" and a plain rule's
    /// "Screenshots" were one folder, and two dated rules filing at the top
    /// of the folder were both "" — two rows with one identity in a ForEach.
    @Test("Every folder on a receipt is known apart, whatever its directory")
    func identity() {
        let plan = TidyPlan(groups: [
            group("Dated shots", [entry("a.png", to: "Screenshots/2026-09"), entry("b.png", to: "Screenshots/2026-08")], rule: "custom.dated"),
            group("Screenshots", [entry("c.png", to: "Screenshots")], rule: "builtin.screenshots"),
            group("Sweep", [entry("d.txt", to: "2026-01"), entry("e.txt", to: "2026-03")], rule: "custom.sweep"),
            group("Other sweep", [entry("f.txt", to: "2025-01"), entry("g.txt", to: "2025-03")], rule: "custom.other")
        ])

        let folders = TidiedFolder.list(plan: plan, failures: [])
        let every = folders + folders.flatMap(\.subfolders)

        #expect(folders.map(\.directory) == ["Screenshots", "Screenshots", "", ""])
        #expect(Set(every.map(\.id)).count == every.count)
        #expect(folders.map(\.groupID.rawValue) == ["custom.dated", "builtin.screenshots", "custom.sweep", "custom.other"])
        #expect(folders[0].subfolders.map(\.groupID) == [RuleID("custom.dated"), RuleID("custom.dated")])
    }

    @Test("A folder every file failed to reach is left off")
    func everyFileFailed() {
        let plan = TidyPlan(groups: [
            group("Images", [entry("a.png"), entry("b.png")]),
            group("PDFs", [entry("c.pdf", to: "PDFs")], rule: "builtin.pdfs")
        ])

        let folders = TidiedFolder.list(plan: plan, failures: [failure("a.png"), failure("b.png")])

        #expect(folders == [TidiedFolder(groupID: RuleID("builtin.pdfs"), title: "PDFs", directory: "PDFs", count: 1)])
    }

    @Test("A dated rule left with one period after failures reads as that one folder")
    func datedDownToOne() {
        let plan = TidyPlan(groups: [
            group("Shots", [entry("a.png", to: "Shots/2026-09"), entry("b.png", to: "Shots/2026-08")], rule: "custom.shots")
        ])

        let folders = TidiedFolder.list(plan: plan, failures: [failure("b.png")])

        #expect(folders == [TidiedFolder(groupID: RuleID("custom.shots"), title: "Shots", directory: "Shots/2026-09", count: 1)])
    }

    @Test("Dated folders with no parent in common are listed by their whole paths")
    func datedWithoutACommonParent() {
        let plan = TidyPlan(groups: [
            group("Mixed", [entry("a.png", to: "A/2026"), entry("b.png", to: "B/2026")], rule: "custom.mixed")
        ])

        let folder = TidiedFolder.list(plan: plan, failures: []).first

        #expect(folder?.directory == "")
        #expect(folder?.subfolders.map(\.title) == ["A/2026", "B/2026"])
        #expect(folder?.subfolders.map(\.directory) == ["A/2026", "B/2026"])
    }

    @Test("The receipt's lines name such a rule's folders by their paths, with a folder glyph when the plan is gone")
    func receiptLinesWithoutAPlan() {
        let plan = TidyPlan(groups: [
            group("Mixed", [entry("a.png", to: "A/2026"), entry("b.png", to: "B/2026")], rule: "custom.mixed"),
            group("Loose", [entry("c.txt", to: ""), entry("d.txt", to: "")], rule: "custom.loose")
        ])
        let folders = TidiedFolder.list(plan: plan, failures: [])

        let lines = LedgerReceiptLine.lines(for: folders, plan: nil)

        #expect(lines.map(\.folder) == ["A/2026", "B/2026", "Loose"])
        #expect(lines.map(\.symbol) == ["folder", "folder", "folder"])
        #expect(Set(lines.map(\.id)).count == 3)
    }

    @Test("A group filed at the top of the folder is headed by its title")
    func topLevelGroupHeading() {
        let heading = LedgerGroupDestination.describe(group("Loose", [entry("a.txt", to: "")], rule: "custom.loose"))

        #expect(heading == "Loose")
    }
}

@Suite("Workbench and Before & After — the smaller pieces")
struct LayoutPiecesEdgeTests {
    @Test("A move is named by its file, wherever the file sat")
    func moveName() {
        let plan = TidyPlan(groups: [group("Images", [entry("Camera/IMG 1.png")])])

        #expect(WorkbenchMove.moves(in: plan).map(\.name) == ["IMG 1.png"])
    }

    @Test("A folder's directory reads from the folder filed into, or stands alone")
    func directoryFromTheDestination() {
        #expect(WorkbenchNote.directory("Images", destination: "Sorted") == "Sorted/Images")
        #expect(WorkbenchNote.directory("Images", destination: nil) == "Images")
    }

    @Test("Each section of the queue is known by its reason")
    func queueSectionIdentity() {
        let digest = PlanDigest(plan: TidyPlan(groups: [group("Images", [
            entry("a.png", conflict: .existingFile),
            entry("b.png", selected: false)
        ])]))

        let sections = WorkbenchQueueSection.sections(of: digest)

        #expect(sections.map(\.id) == [.nameClash, .unticked])
    }

    private func typed(_ name: String, _ identifier: String, conformingTo supertypes: Set<String>) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(
                relativePath: name,
                type: FileTypeDescriptor(identifier: identifier, conformsTo: supertypes)
            ),
            ruleID: RuleID("custom.mixed"),
            destinationDirectory: "Mixed",
            intendedName: name
        )
    }

    @Test("A folder of mixed files is drawn as what most of them are, and a tie as the first seen")
    func symbolByMajority() {
        let png = { (name: String) in self.typed(name, "public.png", conformingTo: ["public.image"]) }
        let pdf = { (name: String) in self.typed(name, "com.adobe.pdf", conformingTo: ["public.data"]) }

        let mostlyPictures = group("Mixed", [pdf("a.pdf"), png("b.png"), png("c.png")], rule: "custom.mixed")
        #expect(GroupSymbol.symbol(for: mostlyPictures) == "photo")

        let tiedPDFFirst = group("Mixed", [pdf("a.pdf"), png("b.png")], rule: "custom.mixed")
        #expect(GroupSymbol.symbol(for: tiedPDFFirst) == "doc.richtext")

        let tiedPictureFirst = group("Mixed", [png("b.png"), pdf("a.pdf")], rule: "custom.mixed")
        #expect(GroupSymbol.symbol(for: tiedPictureFirst) == "photo")
    }

    @Test("A field still being read is blank tiles, counted as none of the kinds")
    func readingField() {
        let field = BeforeAfterTileField.reading(placeholders: 12)

        #expect(field.tiles.count == 12)
        #expect(Set(field.tiles.map(\.id)).count == 12)
        #expect(field.tiles.allSatisfy { $0.look == .placeholder && !$0.isFlagged })
        #expect(field.filledCount + field.outlinedCount + field.ghostCount + field.flaggedCount == 0)
        #expect(BeforeAfterTileField.reading(placeholders: 0).tiles.isEmpty)
    }

    @Test(
        "Tiles change size exactly where the folder stops fitting",
        arguments: [(240, 18.0, true), (241, 11.0, false), (800, 11.0, false), (801, 7.0, false), (0, 18.0, true)]
    )
    func metricsBoundaries(count: Int, size: Double, glyph: Bool) {
        let metrics = BeforeAfterTileMetrics(count: count)

        #expect(metrics.size == CGFloat(size))
        #expect(metrics.showsGlyph == glyph)
    }

    @Test("A pane narrower than one tile still has one column, and one tile is one row high")
    func narrowPane() {
        let metrics = BeforeAfterTileMetrics(count: 1)

        #expect(metrics.columns(in: 0) == 1)
        #expect(metrics.columns(in: 5) == 1)
        #expect(metrics.contentHeight(for: 1, in: 0) == metrics.size)
        #expect(metrics.contentHeight(for: 3, in: 0) == 3 * metrics.size + 2 * metrics.spacing)
    }

    @Test("A row that fills the pane exactly takes no second row")
    func exactRow() {
        let metrics = BeforeAfterTileMetrics(count: 10)
        let width = 10 * metrics.size + 9 * metrics.spacing

        #expect(metrics.columns(in: width) == 10)
        #expect(metrics.contentHeight(for: 10, in: width) == metrics.size)
        #expect(metrics.contentHeight(for: 11, in: width) == 2 * metrics.size + metrics.spacing)
    }
}

@MainActor
@Suite("History — two lists woven into one, newest first")
struct HistoryMergeEdgeTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func recorded(_ name: String, hoursAgo: Double) -> HistoryEntry {
        let folder = FolderID()
        return HistoryEntry(record: TidyRecord(
            performedAt: Self.start.addingTimeInterval(-hoursAgo * 3_600),
            sourceFolderID: folder,
            destinationFolderID: folder,
            sourceFolderName: name,
            entries: [],
            appVersion: "1.0"
        ))
    }

    private func interrupted(_ name: String, hoursAgo: Double) -> HistoryEntry {
        let folder = FolderID()
        return HistoryEntry(intent: TidyIntent(
            startedAt: Self.start.addingTimeInterval(-hoursAgo * 3_600),
            sourceFolderID: folder,
            destinationFolderID: folder,
            sourceFolderName: name,
            plannedMoves: [],
            appVersion: "1.0"
        ))
    }

    @Test("An interrupted tidy newer than every record comes first")
    func newestInterruptionFirst() {
        let merged = HistoryViewModel.merged(
            records: [recorded("r1", hoursAgo: 2)],
            unfinished: [interrupted("u1", hoursAgo: 1)]
        )

        #expect(merged.map(\.folderName) == ["u1", "r1"])
    }

    @Test("The two lists interleave by time, each keeping its own order")
    func interleaves() {
        let merged = HistoryViewModel.merged(
            records: [recorded("r10", hoursAgo: 1), recorded("r5", hoursAgo: 5), recorded("r1", hoursAgo: 9)],
            unfinished: [interrupted("u3", hoursAgo: 3), interrupted("u7", hoursAgo: 7)]
        )

        #expect(merged.map(\.folderName) == ["r10", "u3", "r5", "u7", "r1"])
    }

    @Test("Either list alone comes back as it was")
    func oneSideEmpty() {
        let records = [recorded("a", hoursAgo: 1), recorded("b", hoursAgo: 2)]
        let unfinished = [interrupted("c", hoursAgo: 1), interrupted("d", hoursAgo: 2)]

        #expect(HistoryViewModel.merged(records: records, unfinished: []) == records)
        #expect(HistoryViewModel.merged(records: [], unfinished: unfinished) == unfinished)
        #expect(HistoryViewModel.merged(records: [], unfinished: []).isEmpty)
    }
}

@MainActor
@Suite("MenuBar — a watched folder, as watching reports it")
struct MenuBarEdgeTests {
    @Test("Everything watching reports is carried into the row, lost access included")
    func fromWatchStatus() {
        let id = FolderID()
        let reported = WatchStatus(
            folderID: id,
            displayName: "Downloads",
            readyCount: 4,
            waitingCount: 2,
            checkedAt: Date(timeIntervalSince1970: 0),
            condition: .accessLost
        )

        let row = WatchedFolderStatus(watch: reported)

        #expect(row.id == id)
        #expect(row.displayName == "Downloads")
        #expect(row.readyCount == 4)
        #expect(row.waitingCount == 2)
        #expect(row.condition == .accessLost)
        #expect(row.isReady == reported.isReady)
    }

    @Test("One ready and one settling are each said in the singular")
    func onesInTheRow() {
        let row = WatchedFolderStatus(id: FolderID(), displayName: "D", readyCount: 1, waitingCount: 1)

        #expect(row.summary == "1 ready, 1 still settling")
    }

    @Test("A recent folder watching reports twice is listed once, as the first report says")
    func reportedTwice() {
        let downloads = RecentFolder(id: FolderID(), displayName: "Downloads", path: "/Users/tester/Downloads", hasLostAccess: false)
        let viewModel = MenuBarViewModel(
            statuses: [
                WatchedFolderStatus(id: downloads.id, displayName: "Downloads", readyCount: 3, waitingCount: 0),
                WatchedFolderStatus(id: downloads.id, displayName: "Downloads", readyCount: 0, waitingCount: 8)
            ],
            recentFolders: [downloads]
        )

        #expect(viewModel.folders.count == 1)
        #expect(viewModel.folders.first?.summary == "3 files ready")
    }

    @Test("Folders that cannot be opened are left out of the total, and out of the folder count")
    func lostFoldersLeftOutOfTheBadge() {
        let viewModel = MenuBarViewModel(statuses: [
            WatchedFolderStatus(id: FolderID(), displayName: "A", readyCount: 5, waitingCount: 0),
            WatchedFolderStatus(id: FolderID(), displayName: "B", readyCount: 9, waitingCount: 0, condition: .accessLost),
            WatchedFolderStatus(id: FolderID(), displayName: "C", readyCount: 1, waitingCount: 0)
        ])

        #expect(viewModel.badgeSummary == "6 files ready across 2 folders")
    }
}

@Suite("The unlock — every outcome worded, or deliberately not")
struct UnlockWordingEdgeTests {
    private static let bought = OwnedProduct(
        id: TidyProducts.unlock,
        originalPurchaseDate: Date(timeIntervalSince1970: 1_800_000_000)
    )
    private static let span = (Date(timeIntervalSince1970: 1_800_000_000), Date(timeIntervalSince1970: 1_800_086_400))

    /// A purchase waiting for approval is said from the store's pending
    /// approvals, for as long as it waits, not from its answer as well.
    @Test("Only a purchase that does not count is said")
    func completions() {
        #expect(UnlockWording.notice(for: .notCounted(Self.bought))?.contains("doesn’t unlock") == true)

        let silent: [PurchaseCompletion] = [
            .pending,
            .cancelled,
            .owned(Self.bought),
            .trialRunning(TrialPeriod(startedAt: Self.span.0, endsAt: Self.span.1)),
            .trialUsed(TrialPeriod(startedAt: Self.span.0, endsAt: Self.span.1)),
            .planChangeScheduled(to: ProductID("other"), at: nil),
            .nonRenewing(NonRenewingPeriod(startedAt: Self.span.0, endsAt: Self.span.1))
        ]
        for completion in silent {
            #expect(UnlockWording.notice(for: completion) == nil, "\(completion)")
        }
    }

    @Test(
        "Every store failure is worded, and failures alike read alike",
        arguments: [
            ([PurchaseError.productUnavailable, .notAvailableInStorefront, .unsupported], "The unlock isn’t available at the moment."),
            ([.purchaseNotAllowed], "Purchases are switched off on this Mac."),
            ([.network], "The App Store couldn’t be reached. Try again in a moment."),
            ([.alreadyInProgress], "A purchase is already under way."),
            ([.revoked], "The App Store has taken this purchase back, so nothing is unlocked."),
            (
                [.system, .invalidConfirmation, .offerRefused(.notEligible), .offerNotSigned, .unknown(typeName: "SKError")],
                "Something went wrong with the App Store. Try again."
            )
        ]
    )
    func failures(errors: [PurchaseError], sentence: String) {
        for error in errors {
            #expect(UnlockWording.sentence(for: error) == sentence, "\(error)")
        }
    }

    @Test("An error the store package does not know never shows its type name")
    func unknownErrorIsNotNamed() {
        #expect(!UnlockWording.sentence(for: .unknown(typeName: "StoreKitError")).contains("StoreKitError"))
    }

    @Test("A tidy refused at the last gate says what unlocks it, and what stays free")
    func lastGate() {
        let message = FailureMessage.text(for: TidyAccessError.unlockRequired)

        #expect(message == "Unlock Sortbot to sort more folders. Previews, undo and history stay free.")
    }
}

@MainActor
@Suite("Small values the windows read")
struct SmallValuesEdgeTests {
    @Test("A folder differs from the rest when it leaves a rule out or is swept, and only then")
    func ruleUseDiffers() {
        #expect(!RuleUse(applied: 5, listed: 5).differs)
        #expect(!RuleUse.everyRule.differs)
        #expect(RuleUse(applied: 4, listed: 5).differs)
        #expect(RuleUse(applied: 0, listed: 5).differs)
        #expect(RuleUse(applied: 5, listed: 5, sweeps: true).differs)
    }

    @Test("Rules switched off count for no folder, and narrowed ones only for theirs")
    func ruleUseCounting() {
        let here = FolderID()
        let elsewhere = FolderID()
        let rule = { (name: String, enabled: Bool, scope: RuleScope) in
            TidyRule(
                id: RuleID(name), name: name, destinationSubpath: name,
                condition: .isPackage, isEnabled: enabled, scope: scope
            )
        }
        let list = [
            rule("everywhere", true, .allFolders),
            rule("here", true, .folders([here])),
            rule("elsewhere", true, .folders([elsewhere])),
            rule("nowhere", true, .folders([])),
            rule("off here", false, .folders([here]))
        ]

        #expect(RuleUse.counting(list: list, folder: here, sweeps: false) == RuleUse(applied: 2, listed: 4))
        #expect(RuleUse.counting(list: list, folder: elsewhere, sweeps: true) == RuleUse(applied: 2, listed: 4, sweeps: true))
        #expect(RuleUse.counting(list: [], folder: here, sweeps: false) == RuleUse(applied: 0, listed: 0))
    }

    @Test("A preview carries the rule use it was made with")
    func previewCarriesRuleUse() {
        let preview = FolderPreview(
            folder: FolderReference(id: FolderID(), url: URL(filePath: "/D")),
            plan: TidyPlan(),
            ruleUse: RuleUse(applied: 2, listed: 3)
        )

        #expect(preview.ruleUse == RuleUse(applied: 2, listed: 3))
    }

    @Test("A rule's reach reads as every folder, the folders by name, or no folder")
    func scopeWording() {
        let downloads = FolderSummary(id: FolderID(), displayName: "Downloads", path: "/D", hasLostAccess: false)
        let desktop = FolderSummary(id: FolderID(), displayName: "Desktop", path: "/E", hasLostAccess: false)
        let folders = [downloads, desktop]

        #expect(ScopeWording.short(.allFolders, among: folders) == "Every folder")
        #expect(ScopeWording.short(.folders([]), among: folders) == "No folder")
        #expect(ScopeWording.short(.folders([desktop.id]), among: folders) == "Desktop")
        // In the order the app lists its folders, not the order of the set.
        #expect(ScopeWording.folderNames(in: .folders([desktop.id, downloads.id]), among: folders) == ["Downloads", "Desktop"])
        // A folder the app no longer knows has no name to give.
        #expect(ScopeWording.short(.folders([FolderID()]), among: folders) == "No folder")
        #expect(ScopeWording.folderNames(in: .allFolders, among: folders).isEmpty)
    }

    @Test("The main list asked for opens Rules, and leaves any pending rule alone")
    func goToRules() {
        let navigator = SettingsNavigator()
        navigator.go(to: .rule(RuleID("custom.a"), folder: nil))
        navigator.tab = .general

        navigator.go(to: .rules)

        #expect(navigator.tab == .rules)
        #expect(navigator.takePendingRule()?.id == RuleID("custom.a"))
    }

    @Test("A folder asked for forgets a rule handed over for another folder")
    func folderDropsAStaleRule() {
        let navigator = SettingsNavigator()
        navigator.handOver(RuleID("custom.a"), to: FolderID())
        let other = FolderID()

        navigator.go(to: .folder(other))

        #expect(navigator.takePendingFolder() == other)
        #expect(navigator.takePendingFolderRule() == nil)
    }
}

@MainActor
@Suite("The window's layout, as it is kept")
struct MainWindowLayoutEdgeTests {
    @Test("Every layout has a name, a symbol and an id of its own")
    func distinct() {
        let layouts = MainWindowLayout.allCases

        #expect(Set(layouts.map(\.title)).count == layouts.count)
        #expect(Set(layouts.map(\.systemImage)).count == layouts.count)
        #expect(layouts.allSatisfy { $0.id == $0.rawValue })
        #expect(MainWindowLayout.default == .ledger)
    }

    /// A build that dropped a layout, or a value written by hand, must not
    /// leave the window with no layout at all.
    @Test("A kept value no layout answers to falls back to the default", arguments: ["carousel", "Ledger", ""])
    func unknownKeptValue(kept: String) throws {
        let suite = "TidyUI.edge.layout.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(kept, forKey: MainWindowLayout.storageKey)

        let layout = AppStorage(wrappedValue: MainWindowLayout.default, MainWindowLayout.storageKey, store: defaults)

        #expect(MainWindowLayout(rawValue: kept) == nil)
        #expect(layout.wrappedValue == .ledger)
    }

    @Test("A kept layout is read back as itself", arguments: MainWindowLayout.allCases)
    func knownKeptValue(layout: MainWindowLayout) throws {
        let suite = "TidyUI.edge.layout.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(layout.rawValue, forKey: MainWindowLayout.storageKey)

        let kept = AppStorage(wrappedValue: MainWindowLayout.default, MainWindowLayout.storageKey, store: defaults)

        #expect(kept.wrappedValue == layout)
    }
}
