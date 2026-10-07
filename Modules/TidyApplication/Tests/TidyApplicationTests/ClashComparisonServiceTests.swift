import Foundation
import Testing
import TidyDomain
@testable import TidyApplication

/// Opens every grant asked for, at a root of its own, and notes each call.
private final class GrantRecorder: FolderAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [[FolderID]] = []
    private var _openCount = 0
    var roots: [FolderID: URL] = [:]
    var fails = false

    var calls: [[FolderID]] { lock.withLock { _calls } }
    var isBalanced: Bool { lock.withLock { _openCount == 0 } }

    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        lock.withLock {
            _calls.append(folders.map(\.id))
            _openCount += 1
        }
        defer { lock.withLock { _openCount -= 1 } }
        if fails { throw CocoaError(.fileReadNoPermission) }
        var urls: [FolderID: URL] = [:]
        for folder in folders {
            urls[folder.id] = roots[folder.id] ?? folder.url
        }
        return try await perform(urls)
    }
}

/// Describes whatever it is asked about by its URL, and notes what it read.
private final class ScriptedInspector: FileInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var _described: [URL] = []
    private var _compared: [(URL, URL)] = []
    private var _sides: [Int] = []
    var missing: Set<URL> = []
    var sameContents: Bool? = true
    /// Run while a file is being read: for closing the comparison then.
    var whileReading: (@Sendable () async -> Void)?

    var described: [URL] { lock.withLock { _described } }
    var compared: [(URL, URL)] { lock.withLock { _compared } }
    var sides: [Int] { lock.withLock { _sides } }

    func details(of url: URL, thumbnailSide: Int) async -> FileDetails? {
        lock.withLock {
            _described.append(url)
            _sides.append(thumbnailSide)
        }
        await whileReading?()
        guard !missing.contains(url) else { return nil }
        return FileDetails(name: url.lastPathComponent, kind: "PNG image", byteSize: 7)
    }

    func hasSameContents(_ first: URL, _ second: URL) async -> Bool? {
        lock.withLock { _compared.append((first, second)) }
        return sameContents
    }
}

@Suite("Comparing the two files of a name clash")
struct ClashComparisonServiceTests {
    private let source = FolderReference(id: FolderID(), url: URL(filePath: "/remembered/Downloads"))
    private let elsewhere = FolderReference(id: FolderID(), url: URL(filePath: "/remembered/Archive"))
    private let sourceRoot = URL(filePath: "/granted/Downloads")
    private let elsewhereRoot = URL(filePath: "/granted/Archive")

    private func entry(
        _ path: String,
        conflict: ConflictKind? = nil,
        clashesWith: PlanEntry.ID? = nil,
        replacing: FileFingerprint? = nil,
        candidate: FileCandidate? = nil
    ) -> PlanEntry {
        PlanEntry(
            candidate: candidate ?? FileCandidate(relativePath: path),
            ruleID: RuleID("images"),
            destinationDirectory: "Images",
            intendedName: "photo.png",
            numberedName: conflict == nil ? nil : "photo 2.png",
            conflict: conflict,
            clashesWith: clashesWith,
            replacing: replacing
        )
    }

    private func plan(_ entries: PlanEntry...) -> TidyPlan {
        TidyPlan(groups: [PlanGroup(ruleID: RuleID("images"), title: "Images", entries: entries)])
    }

    private func service(_ access: GrantRecorder, _ inspector: ScriptedInspector) -> ClashComparisonService {
        access.roots = [source.id: sourceRoot, elsewhere.id: elsewhereRoot]
        return ClashComparisonService(access: access, inspector: inspector)
    }

    @Test("A file already there is read where the plan files, through the one grant")
    func existingFileInPlace() async throws {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let clash = entry("new/photo.png", conflict: .existingFile)

        let comparison = try #require(
            await service(access, inspector).comparison(of: clash, in: plan(clash), source: source, destination: nil)
        )

        #expect(access.calls == [[source.id]])
        #expect(access.isBalanced)
        #expect(Set(inspector.described) == [
            sourceRoot.appending(path: "new/photo.png"),
            sourceRoot.appending(path: "Images/photo.png")
        ])
        #expect(inspector.sides == [ClashComparisonService.thumbnailSide, ClashComparisonService.thumbnailSide])
        #expect(comparison.otherSource == nil)
        #expect(comparison.wasRead)
        #expect(comparison.subject == ClashSubject(
            entryID: "new/photo.png",
            kind: .existingFile,
            other: "Images/photo.png",
            otherPlace: .destination
        ))
    }

    /// The URLs come from the grants, never the remembered paths: a folder
    /// renamed since it was remembered is still the folder granted.
    @Test("Filing elsewhere, both grants open in one call and the other file is read there")
    func existingFileElsewhere() async throws {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let clash = entry("photo.png", conflict: .existingFile)

        _ = await service(access, inspector).comparison(
            of: clash,
            in: plan(clash),
            source: source,
            destination: elsewhere
        )

        #expect(access.calls == [[source.id, elsewhere.id]])
        #expect(Set(inspector.described) == [
            sourceRoot.appending(path: "photo.png"),
            elsewhereRoot.appending(path: "Images/photo.png")
        ])
    }

    /// Both files are in the folder being tidied: a destination on a drive
    /// since unplugged must not stand in the way of reading them.
    @Test("Two files moving to one name are both read in the folder being tidied, through its grant alone")
    func planCollision() async throws {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let first = entry("a/photo.png")
        let second = entry("b/photo.png", conflict: .planCollision, clashesWith: "a/photo.png")

        let comparison = try #require(
            await service(access, inspector).comparison(
                of: second,
                in: plan(first, second),
                source: source,
                destination: elsewhere
            )
        )

        #expect(access.calls == [[source.id]])
        #expect(Set(inspector.described) == [
            sourceRoot.appending(path: "b/photo.png"),
            sourceRoot.appending(path: "a/photo.png")
        ])
        #expect(comparison.otherSource == "a/photo.png")
    }

    @Test("The grants asked for are the ones the two files are in", arguments: [
        (ConflictKind.existingFile, true, 2),
        (.existingFile, false, 1),
        (.planCollision, true, 1),
        (.planCollision, false, 1)
    ])
    func grantsNeeded(kind: ConflictKind, filesElsewhere: Bool, count: Int) {
        let subject = ClashSubject(
            entryID: "photo.png",
            kind: kind,
            other: "other.png",
            otherPlace: kind == .existingFile ? .destination : .source
        )

        let folders = ClashComparisonService.folders(
            for: subject,
            source: source,
            destination: filesElsewhere ? elsewhere : nil
        )

        #expect(folders.count == count)
        #expect(folders.first == source)
        #expect(ClashComparisonService.folders(for: subject, source: source, destination: source) == [source])
    }

    @Test("A clash's subject names the other file and where it is, and an entry with no clash has none")
    func subjects() {
        let first = entry("a/photo.png")
        let second = entry("b/photo.png", conflict: .planCollision, clashesWith: "a/photo.png")
        let lost = entry("c/photo.png", conflict: .planCollision, clashesWith: "gone.png")
        let plan = plan(first, second, lost)

        #expect(ClashComparisonService.subject(of: second, in: plan) == ClashSubject(
            entryID: "b/photo.png", kind: .planCollision, other: "a/photo.png", otherPlace: .source
        ))
        #expect(ClashComparisonService.subject(of: first, in: plan) == nil)
        #expect(ClashComparisonService.subject(of: lost, in: plan) == nil)
    }

    @Test("A file with no clash opens no grant and reads nothing")
    func noClash() async {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let plain = entry("photo.png")
        let service = service(access, inspector)

        #expect(await service.comparison(of: plain, in: plan(plain), source: source, destination: nil) == nil)
        #expect(await service.sameContents(of: plain, in: plan(plain), source: source, destination: nil) == nil)
        #expect(access.calls.isEmpty)
        #expect(inspector.described.isEmpty)
    }

    /// The file already there was deleted after the plan was made: the one
    /// moving was still read, and is shown as read.
    @Test("A file gone keeps what the plan knows of it, and the other is shown as read")
    func oneSideGone() async throws {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let clash = entry(
            "photo.png",
            conflict: .existingFile,
            replacing: FileFingerprint(size: 812_000, modifiedAt: .now)
        )
        let service = service(access, inspector)
        inspector.missing = [sourceRoot.appending(path: "Images/photo.png")]

        let comparison = try #require(
            await service.comparison(of: clash, in: plan(clash), source: source, destination: nil)
        )

        #expect(comparison.incoming.kind == "PNG image")
        #expect(comparison.other.kind == nil)
        #expect(comparison.other.byteSize == 812_000)
        #expect(!comparison.wasRead)
    }

    @Test("Both files gone, or a grant that will not open, leaves only what the plan knows")
    func unreadable() async {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let clash = entry("photo.png", conflict: .existingFile)
        let service = service(access, inspector)
        inspector.missing = [sourceRoot.appending(path: "Images/photo.png"), sourceRoot.appending(path: "photo.png")]

        #expect(await service.comparison(of: clash, in: plan(clash), source: source, destination: nil) == nil)

        access.fails = true
        #expect(await service.comparison(of: clash, in: plan(clash), source: source, destination: nil) == nil)
        #expect(await service.sameContents(of: clash, in: plan(clash), source: source, destination: nil) == nil)
        #expect(access.isBalanced)
    }

    @Test("Whether the two hold the same bytes is the inspector's answer, about the two files")
    func sameContents() async {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let clash = entry("photo.png", conflict: .existingFile)
        let service = service(access, inspector)

        #expect(await service.sameContents(of: clash, in: plan(clash), source: source, destination: nil) == true)
        inspector.sameContents = false
        #expect(await service.sameContents(of: clash, in: plan(clash), source: source, destination: nil) == false)
        inspector.sameContents = nil
        #expect(await service.sameContents(of: clash, in: plan(clash), source: source, destination: nil) == nil)

        #expect(inspector.compared.map(\.0) == Array(repeating: sourceRoot.appending(path: "photo.png"), count: 3))
        #expect(inspector.compared.map(\.1) == Array(repeating: sourceRoot.appending(path: "Images/photo.png"), count: 3))
    }

    // MARK: Closing the comparison

    @Test("A comparison closed before it begins opens no grant and reads nothing")
    func closedBeforeReading() async {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let clash = entry("photo.png", conflict: .existingFile)
        let service = service(access, inspector)
        let plan = plan(clash)
        let source = source

        let results = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return (
                await service.comparison(of: clash, in: plan, source: source, destination: nil),
                await service.sameContents(of: clash, in: plan, source: source, destination: nil)
            )
        }.value

        #expect(results.0 == nil)
        #expect(results.1 == nil)
        #expect(access.calls.isEmpty)
        #expect(inspector.described.isEmpty)
        #expect(inspector.compared.isEmpty)
    }

    /// What came back for one file of two, or for both while the person had
    /// already gone, is not the comparison: nothing is handed back, and the
    /// grants are closed all the same.
    @Test("A comparison closed in the middle of the read hands nothing back, and closes its grants")
    func closedWhileReading() async {
        let access = GrantRecorder()
        let inspector = ScriptedInspector()
        let clash = entry("photo.png", conflict: .existingFile)
        let service = service(access, inspector)
        let plan = plan(clash)
        let source = source
        // The popover's task, closed while a file is being read: each file
        // is read in a task of its own, which closing the popover cancels
        // through the one asking.
        let asking = AskingTask()
        inspector.whileReading = { await asking.cancel() }

        let task = Task {
            await service.comparison(of: clash, in: plan, source: source, destination: nil)
        }
        await asking.set(task)
        let comparison = await task.value

        #expect(comparison == nil)
        #expect(inspector.described.count == 2)
        #expect(access.calls.count == 1)
        #expect(access.isBalanced)
    }

    // MARK: What the plan knows

    @Test("Before anything is read: the moving file as scanned, the one there as fingerprinted")
    func plannedExistingFile() throws {
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let scanned = FileCandidate(
            relativePath: "photo.png",
            byteSize: 3_100_000,
            modifiedAt: modified,
            cloudStatus: .dataless,
            pixelSize: PixelSize(width: 4032, height: 3024)
        )
        let there = FileFingerprint(size: 812_000, modifiedAt: modified.addingTimeInterval(-86_400))
        let clash = entry("photo.png", conflict: .existingFile, replacing: there, candidate: scanned)

        let planned = try #require(ClashComparisonService.planned(clash, in: plan(clash)))

        #expect(planned.incoming.name == "photo.png")
        #expect(planned.incoming.byteSize == 3_100_000)
        #expect(planned.incoming.pixelSize == PixelSize(width: 4032, height: 3024))
        #expect(planned.incoming.isInCloud)
        #expect(planned.other.name == "photo.png")
        #expect(planned.other.byteSize == 812_000)
        #expect(planned.other.modifiedAt == there.modifiedAt)
        #expect(!planned.other.isFolder)
        #expect(planned.otherSource == nil)
        #expect(!planned.wasRead)
    }

    /// The inventory fingerprints anything with no file size as -1: a folder,
    /// and a package such as a Pages document alike. Which it is only reading
    /// it can tell, so the plan calls it neither.
    @Test("Something with no file size in the way has no size, and is not called a folder")
    func plannedSizeless() throws {
        let clash = entry(
            "photo.png",
            conflict: .existingFile,
            replacing: FileFingerprint(size: -1, modifiedAt: .now)
        )

        let planned = try #require(ClashComparisonService.planned(clash, in: plan(clash)))

        #expect(!planned.other.isFolder)
        #expect(planned.other.byteSize == nil)
    }

    @Test("Two moving: the other is the file the scan saw, named where it is now")
    func plannedCollision() throws {
        let first = entry("a/photo.png", candidate: FileCandidate(relativePath: "a/photo.png", byteSize: 99))
        let second = entry("b/photo.png", conflict: .planCollision, clashesWith: "a/photo.png")

        let planned = try #require(ClashComparisonService.planned(second, in: plan(first, second)))

        #expect(planned.other.byteSize == 99)
        #expect(planned.otherSource == "a/photo.png")
        #expect(ClashComparisonService.planned(first, in: plan(first, second)) == nil)
    }
}

/// The task a comparison is asked in, for a test to close it from inside the
/// read — once it is known, which a read starting at once may beat.
private actor AskingTask {
    private var task: Task<ClashComparison?, Never>?

    func set(_ task: Task<ClashComparison?, Never>) {
        self.task = task
    }

    func cancel() async {
        while task == nil { await Task.yield() }
        task?.cancel()
    }
}
