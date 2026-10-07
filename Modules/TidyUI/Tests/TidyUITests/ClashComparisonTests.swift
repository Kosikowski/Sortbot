import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

private func entry(
    _ path: String,
    in directory: String = "Images",
    conflict: ConflictKind? = .existingFile,
    clashesWith: PlanEntry.ID? = nil,
    resolution: ConflictResolution = .keepBoth,
    selected: Bool = true,
    replacing: FileFingerprint? = nil,
    candidate: FileCandidate? = nil
) -> PlanEntry {
    PlanEntry(
        candidate: candidate ?? FileCandidate(relativePath: path),
        ruleID: RuleID("images"),
        destinationDirectory: directory,
        intendedName: "photo.png",
        numberedName: conflict == nil ? nil : "photo 2.png",
        conflict: conflict,
        clashesWith: clashesWith,
        resolution: resolution,
        isSelected: selected,
        replacing: replacing
    )
}

/// Two files, compared as if read: what the comparison of a clash says
/// depends on them, not on which clash it is.
private func pair(incoming: FileDetails, other: FileDetails) -> ClashComparison {
    ClashComparison(
        subject: ClashSubject(entryID: "photo.png", kind: .existingFile, other: "Images/photo.png", otherPlace: .destination),
        incoming: incoming,
        other: other,
        wasRead: true
    )
}

private func plan(_ entries: PlanEntry...) -> TidyPlan {
    TidyPlan(groups: [PlanGroup(ruleID: RuleID("images"), title: "Images", entries: entries)])
}

@Suite("Comparing a clash — what the comparison says")
struct ClashComparisonFactsTests {
    private let modified = Date(timeIntervalSince1970: 1_790_000_000)

    private func photo(
        _ name: String = "photo.png",
        size: Int64? = 3_100_000,
        modified: Date? = nil,
        pixels: PixelSize? = PixelSize(width: 4032, height: 3024),
        isFolder: Bool = false,
        isInCloud: Bool = false
    ) -> FileDetails {
        FileDetails(
            name: name,
            kind: "PNG image",
            byteSize: size,
            modifiedAt: modified ?? self.modified,
            pixelSize: pixels,
            isFolder: isFolder,
            isInCloud: isInCloud
        )
    }

    @Test("Only what either file has is a line, in a fixed order")
    func rowsForWhatIsKnown() {
        let facts = ClashComparisonFacts(pair(
            incoming: photo(),
            other: photo(size: 812_000, pixels: PixelSize(width: 1920, height: 1440))
        ))

        #expect(facts.rows.map(\.fact) == [.kind, .size, .modified, .dimensions])
    }

    @Test("What is the same is told apart from what is not")
    func differences() throws {
        let facts = ClashComparisonFacts(pair(
            incoming: photo(),
            other: photo(size: 812_000, pixels: PixelSize(width: 1920, height: 1440))
        ))
        let byFact = Dictionary(uniqueKeysWithValues: facts.rows.map { ($0.fact, $0) })

        #expect(byFact[.kind]?.differs == false)
        #expect(byFact[.modified]?.differs == false)
        #expect(byFact[.size]?.differs == true)
        let dimensions = try #require(byFact[.dimensions])
        #expect(dimensions.differs)
        #expect(dimensions.incoming == "4032 × 3024")
        #expect(dimensions.other == "1920 × 1440")
    }

    @Test("A fact one file has and the other does not is a difference, shown with a gap")
    func oneSidedFact() throws {
        let facts = ClashComparisonFacts(pair(
            incoming: photo(),
            other: photo(pixels: nil)
        ))

        let dimensions = try #require(facts.rows.first { $0.fact == .dimensions })
        #expect(dimensions.other == nil)
        #expect(dimensions.differs)
    }

    @Test("A recording's length and a PDF's pages are lines of their own")
    func durationAndPages() {
        let recording = FileDetails(name: "memo.m4a", duration: 42)
        let longer = FileDetails(name: "memo.m4a", duration: 3723)
        let report = FileDetails(name: "report.pdf", pageCount: 1)
        let longerReport = FileDetails(name: "report.pdf", pageCount: 12)

        let sound = ClashComparisonFacts(pair(incoming: recording, other: longer))
        let pages = ClashComparisonFacts(pair(incoming: report, other: longerReport))

        #expect(sound.rows.map(\.fact) == [.duration])
        #expect(sound.rows.first?.incoming == "0:42")
        #expect(sound.rows.first?.other == "1:02:03")
        #expect(pages.rows.map(\.fact) == [.pages])
    }

    @Test("A folder in the way is called a folder, and has no size")
    func folderInTheWay() throws {
        let facts = ClashComparisonFacts(pair(
            incoming: photo(),
            other: FileDetails(name: "photo.png", isFolder: true)
        ))

        let kind = try #require(facts.rows.first { $0.fact == .kind })
        #expect(kind.other == "Folder")
        let size = try #require(facts.rows.first { $0.fact == .size })
        #expect(size.other == nil)
    }

    @Test("Nothing known about either file makes no lines at all")
    func nothingKnown() {
        let facts = ClashComparisonFacts(pair(
            incoming: FileDetails(name: "photo.png"),
            other: FileDetails(name: "photo.png")
        ))

        #expect(facts.rows.isEmpty)
    }

    /// Reading two files to the end is only worth it where they could turn
    /// out the same; everything else is told without opening either.
    @Test("Only two files here, of one size, could be the same")
    func couldBeIdentical() {
        func could(_ incoming: FileDetails, _ other: FileDetails) -> Bool {
            ClashComparisonFacts.couldBeIdentical(pair(incoming: incoming, other: other))
        }

        #expect(could(photo(), photo()))
        #expect(!could(photo(), photo(size: 3_100_001)))
        #expect(!could(photo(size: nil), photo(size: nil)))
        #expect(!could(photo(), photo(size: nil)))
        #expect(!could(photo(), photo(isFolder: true)))
        #expect(!could(photo(isInCloud: true), photo()))
        #expect(!could(photo(), photo(isInCloud: true)))
    }

    // MARK: Words

    @Test("The heading names the file and the folder, and says which clash it is")
    func headings() {
        #expect(ClashComparisonFacts.heading(for: entry("new/photo.png"), root: "Downloads")
            == "“photo.png” is already in “Images”")
        #expect(ClashComparisonFacts.heading(for: entry("b/photo.png", conflict: .planCollision), root: "Downloads")
            == "Two files want “photo.png” in “Images”")
    }

    @Test("The folder is the one the file lands in: its last part, or the root for a rename in place")
    func folderNames() {
        #expect(ClashComparisonFacts.folderName(of: entry("photo.png", in: "Media/Images"), root: "Downloads") == "Images")
        #expect(ClashComparisonFacts.folderName(of: entry("photo.png", in: ""), root: "Archive") == "Archive")
    }

    /// Unticked or skipped, the other file holds the name it was planned
    /// with, and stays put: "Also moving here" would say it moves.
    @Test("The other file is named for what it is to the one moving: there, coming too, or staying put")
    func otherTitles() {
        let collision = entry("b/photo.png", conflict: .planCollision, clashesWith: "a/photo.png")
        let moving = entry("a/photo.png", conflict: nil)
        let unticked = entry("a/photo.png", conflict: nil, selected: false)
        let skipped = entry("a/photo.png", conflict: nil, resolution: .skip)

        #expect(ClashComparisonFacts.otherTitle(for: entry("photo.png"), partner: nil) == "Already there")
        #expect(ClashComparisonFacts.otherTitle(for: collision, partner: moving) == "Also moving here")
        #expect(ClashComparisonFacts.otherTitle(for: collision, partner: unticked) == "Staying where it is")
        #expect(ClashComparisonFacts.otherTitle(for: collision, partner: skipped) == "Staying where it is")
        #expect(ClashComparisonFacts.otherTitle(for: collision, partner: nil) == "Also moving here")
    }

    @Test("Another file of the plan comes from its folder, or stays in it")
    func originLines() {
        #expect(ClashComparisonFacts.originLine(of: "Trips/photo.png", in: "Downloads", moves: true) == "from Trips")
        #expect(ClashComparisonFacts.originLine(of: "Trips/photo.png", in: "Downloads", moves: false) == "in Trips")
        #expect(ClashComparisonFacts.originLine(of: "photo.png", in: "Downloads", moves: false) == "in Downloads")
    }

    // MARK: Differences the rounding would hide

    /// "3.1 MB" both: drawn as the same, a person could replace the newer
    /// file believing the two were one.
    @Test("Sizes a few bytes apart differ, and are written to the byte so it shows")
    func sizesApartByBytes() throws {
        let facts = ClashComparisonFacts(pair(
            incoming: photo(size: 3_100_000),
            other: photo(size: 3_100_400)
        ))

        let size = try #require(facts.rows.first { $0.fact == .size })
        #expect(size.differs)
        let incoming = try #require(size.incoming)
        let other = try #require(size.other)
        #expect(incoming != other)
        #expect(incoming.filter(\.isNumber) == "3100000")
        #expect(other.filter(\.isNumber) == "3100400")
    }

    @Test("Sizes that are the same stay written as the Finder writes them")
    func sameSizeRounded() throws {
        let facts = ClashComparisonFacts(pair(incoming: photo(size: 3_100_000), other: photo(size: 3_100_000)))

        let size = try #require(facts.rows.first { $0.fact == .size })
        #expect(!size.differs)
        #expect(size.incoming == FileSizeText.string(3_100_000))
    }

    @Test("Times seconds apart differ, and show their seconds; a fraction of a second apart they are one time")
    func timesApartBySeconds() throws {
        // The sample time is 20 seconds into its minute: 20 more stays in it.
        let later = modified.addingTimeInterval(20)
        let moments = ClashComparisonFacts(pair(incoming: photo(), other: photo(modified: later)))
        let instant = ClashComparisonFacts(pair(incoming: photo(), other: photo(modified: modified.addingTimeInterval(0.4))))

        let apart = try #require(moments.rows.first { $0.fact == .modified })
        #expect(apart.differs)
        #expect(apart.incoming != apart.other)
        #expect(apart.incoming == modified.formatted(date: .abbreviated, time: .standard))
        let same = try #require(instant.rows.first { $0.fact == .modified })
        #expect(!same.differs)
        #expect(same.incoming == modified.formatted(date: .abbreviated, time: .shortened))
    }

    @Test("Lengths a fraction of a second apart differ, and show their tenths")
    func lengthsApartByTenths() throws {
        let facts = ClashComparisonFacts(pair(
            incoming: FileDetails(name: "memo.m4a", duration: 75.2),
            other: FileDetails(name: "memo.m4a", duration: 75.4)
        ))

        let length = try #require(facts.rows.first)
        #expect(length.differs)
        #expect(length.incoming != length.other)
        #expect(length.incoming?.hasPrefix("1:15") == true)
    }

    @Test("Another file of the plan is said to be in its folder, or the tidied one at the top")
    func origins() {
        #expect(ClashComparisonFacts.origin(of: "Trips/Rome/photo.png", in: "Downloads") == "Trips/Rome")
        #expect(ClashComparisonFacts.origin(of: "photo.png", in: "Downloads") == "Downloads")
    }

    @Test("Replace is offered against a file already there, and never against another moving")
    func resolutions() {
        #expect(ClashComparisonFacts.resolutions(for: entry("photo.png")) == [.keepBoth, .skip, .replace])
        #expect(ClashComparisonFacts.resolutions(for: entry("photo.png", conflict: .planCollision)) == [.keepBoth, .skip])
        #expect(ConflictResolution.allCases.map(ClashComparisonFacts.name(of:)) == ["Keep Both", "Skip", "Replace"])
    }

    @Test("Pixels are written width by height, as Get Info writes them")
    func dimensions() {
        #expect(ClashComparisonFacts.dimensions(PixelSize(width: 1, height: 1)) == "1 × 1")
        #expect(ClashComparisonFacts.dimensions(PixelSize(width: 12000, height: 9000)) == "12000 × 9000")
    }

    @Test("Lengths are minutes and seconds, with hours once there are any")
    func durations() {
        #expect(ClashComparisonFacts.duration(5) == "0:05")
        #expect(ClashComparisonFacts.duration(75) == "1:15")
        #expect(ClashComparisonFacts.duration(3600) == "1:00:00")
    }
}

@Suite("Comparing a clash — its words in both languages")
struct ClashComparisonWordingTests {
    private func format(_ key: String, _ language: String, _ arguments: any CVarArg...) throws -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: template, locale: Locale(identifier: language), arguments: arguments)
    }

    @Test("Pages agree with their number in Polish, and in English")
    func pages() throws {
        #expect(try format("%lld pages", "en", 1) == "1 page")
        #expect(try format("%lld pages", "en", 12) == "12 pages")
        #expect(try format("%lld pages", "pl", 1) == "1 strona")
        #expect(try format("%lld pages", "pl", 2) == "2 strony")
        #expect(try format("%lld pages", "pl", 5) == "5 stron")
        #expect(try format("%lld pages", "pl", 22) == "22 strony")
        #expect(try format("%lld pages", "pl", 25) == "25 stron")
    }

    @Test("The headings put the name and the folder where each language wants them", arguments: ["en", "pl"])
    func headings(language: String) throws {
        let taken = try format("“%@” is already in “%@”", language, "photo.png", "Images")
        let wanted = try format("Two files want “%@” in “%@”", language, "photo.png", "Images")

        for heading in [taken, wanted] {
            #expect(heading.contains("photo.png"), "\(heading)")
            #expect(heading.contains("Images"), "\(heading)")
            #expect(heading.firstRange(of: "photo.png")?.lowerBound ?? heading.endIndex
                < heading.firstRange(of: "Images")?.lowerBound ?? heading.startIndex, "\(heading)")
        }
    }
}

/// Answers a comparison with what it is told to, notes what it was asked,
/// and can do something in the middle of answering.
final class ClashWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    let lock = NSLock()
    var preview: FolderPreview
    var comparison: ClashComparison?
    var same: Bool?
    /// Run while a question is being answered, before the answer is given.
    var whileAnswering: (@MainActor () async -> Void)?
    private var _asked: [(entry: PlanEntry.ID, folder: FolderID, destination: FolderID?)] = []

    var asked: [(entry: PlanEntry.ID, folder: FolderID, destination: FolderID?)] { lock.withLock { _asked } }

    init(preview: FolderPreview) {
        self.preview = preview
    }

    func clashComparison(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> ClashComparison? {
        lock.withLock { _asked.append((entry.id, folder.id, filing.destination?.id)) }
        await whileAnswering?()
        return comparison
    }

    func clashHasSameContents(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> Bool? {
        lock.withLock { _asked.append((entry.id, folder.id, filing.destination?.id)) }
        await whileAnswering?()
        return same
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview { preview }
    func openRecentFolder(id: FolderID) async throws -> FolderPreview { preview }
    func execute(plan: TidyPlan, folder: FolderReference, filing: PreviewedFiling) async throws -> TidyReceipt {
        TidyReceipt(recordID: UUID(), movedCount: 0, folderCount: 0, failures: [], duration: 0)
    }
    func undo(recordID: UUID) async throws -> UndoReceipt {
        UndoReceipt(recordID: recordID, restoredCount: 0, failures: [], state: .fullyUndone)
    }
    func canSuggestCategories() async -> Bool { false }
    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] { [] }
    func reopenFolder(id: FolderID, acceptingSuggestions accepted: [String: String]) async throws -> FolderPreview {
        preview
    }
    func recentFolders() async -> [RecentFolder] { [] }
    func history() async throws -> [TidyRecord] { [] }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    func historyWasLost() async -> Bool { false }
    func clearHistory() async throws {}
    func showInFinder(folderID: FolderID) async -> Bool { true }
    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { .unlocked }
}

@Suite("Comparing a clash — what the window asks for")
@MainActor
struct ClashComparisonViewModelTests {
    private let downloads = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Downloads"))
    private let archive = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Archive"))
    private let desktop = FolderReference(id: FolderID(), url: URL(filePath: "/Users/tester/Desktop"))

    private let clash = entry(
        "new/photo.png",
        replacing: FileFingerprint(size: 812_000, modifiedAt: Date(timeIntervalSince1970: 1_700_000_000))
    )
    private let plain = entry("plain.png", conflict: nil)

    private func opened(filingInto destination: FolderReference? = nil) async -> (MainViewModel, ClashWorkflow) {
        let workflow = ClashWorkflow(preview: FolderPreview(
            folder: downloads,
            plan: plan(clash, plain),
            filing: PreviewedFiling(destination: destination, options: .standard)
        ))
        let viewModel = MainViewModel(workflow: workflow)
        await viewModel.open(url: downloads.url, origin: .fileImporter)
        return (viewModel, workflow)
    }

    @Test("What the plan knows is there at once, for a clash and only a clash")
    func planned() async throws {
        let (viewModel, _) = await opened()

        let planned = try #require(viewModel.plannedComparison(forEntry: clash.id))
        #expect(planned.other.byteSize == 812_000)
        #expect(viewModel.plannedComparison(forEntry: plain.id) == nil)
        #expect(viewModel.plannedComparison(forEntry: "nowhere.png") == nil)
        #expect(MainViewModel(workflow: PreviewWorkflow()).plannedComparison(forEntry: clash.id) == nil)
    }

    /// The file in the way is where this plan would file, so the question
    /// carries the filing the plan was previewed with.
    @Test("The files are asked about with the folder and the filing of the plan on screen")
    func asksWithThePreviewedFiling() async throws {
        let (viewModel, workflow) = await opened(filingInto: archive)
        workflow.comparison = pair(
            incoming: FileDetails(name: "photo.png", byteSize: 1),
            other: FileDetails(name: "Photo.png", byteSize: 2)
        )
        workflow.same = false

        let comparison = try #require(await viewModel.comparison(forEntry: clash.id))
        let same = await viewModel.sameContents(forEntry: clash.id)

        #expect(comparison.other.name == "Photo.png")
        #expect(same == false)
        #expect(workflow.asked.map(\.entry) == [clash.id, clash.id])
        #expect(workflow.asked.map(\.folder) == [downloads.id, downloads.id])
        #expect(workflow.asked.map(\.destination) == [archive.id, archive.id])
    }

    @Test("Nothing is asked with no plan on screen, or for a file the plan does not hold")
    func asksNothingWithoutAPlan() async {
        let idle = ClashWorkflow(preview: FolderPreview(folder: downloads, plan: plan(clash)))
        let notOpen = MainViewModel(workflow: idle)

        #expect(await notOpen.comparison(forEntry: clash.id) == nil)
        #expect(await notOpen.sameContents(forEntry: clash.id) == nil)
        #expect(idle.asked.isEmpty)

        let (viewModel, workflow) = await opened()
        #expect(await viewModel.comparison(forEntry: "nowhere.png") == nil)
        #expect(await viewModel.sameContents(forEntry: "nowhere.png") == nil)
        #expect(workflow.asked.isEmpty)
    }

    /// An answer about the last folder's files must not be shown over the
    /// next folder's plan, which it says nothing about.
    @Test("An answer that arrives after another folder opened is dropped")
    func lateAnswerIsDropped() async {
        let (viewModel, workflow) = await opened()
        workflow.comparison = pair(
            incoming: FileDetails(name: "photo.png"),
            other: FileDetails(name: "photo.png")
        )
        workflow.same = true
        let downloadsPreview = workflow.preview
        let openDesktop: @MainActor () async -> Void = { [desktop] in
            workflow.preview = FolderPreview(folder: desktop, plan: plan(clash))
            await viewModel.open(url: desktop.url, origin: .finder)
        }

        workflow.whileAnswering = openDesktop
        #expect(await viewModel.comparison(forEntry: clash.id) == nil)
        #expect(viewModel.previewedFolderID == desktop.id)

        // Back to Downloads, and the same again for the check of the bytes.
        workflow.whileAnswering = nil
        workflow.preview = downloadsPreview
        await viewModel.open(url: downloads.url, origin: .finder)
        workflow.whileAnswering = openDesktop
        #expect(await viewModel.sameContents(forEntry: clash.id) == nil)
        #expect(viewModel.previewedFolderID == desktop.id)
    }

    @Test("An answer about the folder still on screen is kept, though it was opened again meanwhile")
    func answerForTheSameFolderIsKept() async {
        let (viewModel, workflow) = await opened()
        workflow.same = true
        workflow.whileAnswering = { [downloads] in
            await viewModel.open(url: downloads.url, origin: .finder)
        }

        #expect(await viewModel.sameContents(forEntry: clash.id) == true)
    }

    /// The same folder, planned again under an open comparison — a setting
    /// changed, a suggestion taken up — with the file now clashing with
    /// another file of the plan rather than the one already there.
    @Test("An answer about a clash a re-plan has since changed is dropped")
    func answerForAChangedClashIsDropped() async {
        let (viewModel, workflow) = await opened()
        workflow.comparison = pair(incoming: FileDetails(name: "photo.png"), other: FileDetails(name: "photo.png"))
        workflow.same = true
        let holder = entry("earlier/photo.png", conflict: nil)
        let changed = entry("new/photo.png", conflict: .planCollision, clashesWith: holder.id)
        workflow.whileAnswering = { [downloads] in
            workflow.preview = FolderPreview(folder: downloads, plan: plan(holder, changed))
            await viewModel.open(url: downloads.url, origin: .finder)
        }

        #expect(await viewModel.comparison(forEntry: clash.id) == nil)
        #expect(viewModel.clashSubject(forEntry: clash.id)?.kind == .planCollision)

        // And back, while the bytes are being compared.
        workflow.whileAnswering = { [downloads, clash, plain] in
            workflow.preview = FolderPreview(folder: downloads, plan: plan(clash, plain))
            await viewModel.open(url: downloads.url, origin: .finder)
        }
        #expect(await viewModel.sameContents(forEntry: clash.id) == nil)
        #expect(viewModel.clashSubject(forEntry: clash.id)?.kind == .existingFile)
    }

    @Test("An answer is dropped when the plan now files somewhere else")
    func answerForAnotherFilingIsDropped() async {
        let (viewModel, workflow) = await opened()
        workflow.comparison = pair(incoming: FileDetails(name: "photo.png"), other: FileDetails(name: "photo.png"))
        workflow.whileAnswering = { [downloads, archive, clash, plain] in
            workflow.preview = FolderPreview(
                folder: downloads,
                plan: plan(clash, plain),
                filing: PreviewedFiling(destination: archive, options: .standard)
            )
            await viewModel.open(url: downloads.url, origin: .finder)
        }

        #expect(await viewModel.comparison(forEntry: clash.id) == nil)
    }

    @Test("A clash's subject is read off the plan on screen, and an ordinary file has none")
    func subjects() async {
        let (viewModel, _) = await opened()

        #expect(viewModel.clashSubject(forEntry: clash.id) == ClashSubject(
            entryID: clash.id,
            kind: .existingFile,
            other: "Images/photo.png",
            otherPlace: .destination
        ))
        #expect(viewModel.clashSubject(forEntry: plain.id) == nil)
        #expect(viewModel.clashSubject(forEntry: "nowhere.png") == nil)
    }

    @Test("A workflow that reads nothing leaves the plan's own account")
    func defaultsReadNothing() async {
        let (viewModel, _) = await opened()
        let preview = PreviewWorkflow()

        #expect(await preview.clashComparison(
            of: clash, in: plan(clash), folder: downloads, filing: PreviewedFiling(destination: nil, options: .standard)
        ) == nil)
        #expect(await preview.clashHasSameContents(
            of: clash, in: plan(clash), folder: downloads, filing: PreviewedFiling(destination: nil, options: .standard)
        ) == nil)
        #expect(viewModel.plannedComparison(forEntry: clash.id) != nil)
    }
}
