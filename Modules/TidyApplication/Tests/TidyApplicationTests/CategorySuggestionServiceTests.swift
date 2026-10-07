import Foundation
import Testing
import TidyDomain
@testable import TidyApplication

private final class SuggestionAccessSpy: FolderAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var openCount = 0
    private(set) var isOpen = false
    private(set) var sawReadOutsideScope = false

    var root = URL(filePath: "/tmp/folder")

    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        lock.withLock {
            openCount += 1
            isOpen = true
        }
        defer { lock.withLock { isOpen = false } }
        return try await perform(Dictionary(uniqueKeysWithValues: folders.map { ($0.id, root) }))
    }

    func noteRead(whileOpen open: Bool) {
        if !open { lock.withLock { sawReadOutsideScope = true } }
    }

    var wasOpen: Bool { lock.withLock { isOpen } }
}

private final class SuggestionExtractorSpy: DocumentTextExtracting, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var readPaths: [String] = []
    private(set) var readOutsideScope = false
    var textByName: [String: String] = [:]
    /// Set to observe whether reads happen while a grant is open.
    var access: SuggestionAccessSpy?
    /// The preview closing while this file is read: the task reading it is
    /// cancelled from inside the read.
    var closesWhileReading: String?

    func extractText(from url: URL, limit: Int) async -> String? {
        lock.withLock {
            readPaths.append(url.lastPathComponent)
            if access?.wasOpen == false { readOutsideScope = true }
        }
        if url.lastPathComponent == closesWhileReading {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        guard let text = textByName[url.lastPathComponent] else { return nil }
        return String(text.prefix(limit))
    }
}

private struct SuggestionCategoriserStub: FileCategorising {
    var availability: IntelligenceAvailability = .available
    var usefulTextLength = 500
    var categoryByName: [String: DocumentCategory] = [:]
    /// Records what it was given, so a test can check the text arrived.
    let seen: SuggestionBox<[FileSummary]> = SuggestionBox([])
    /// How many times it was asked at all — an empty list included.
    let asked: SuggestionBox<Int> = SuggestionBox(0)

    func suggestCategories(for files: [FileSummary]) async -> [CategorySuggestion] {
        seen.value = files
        asked.value += 1
        return files.compactMap { file in
            guard let category = categoryByName[file.fileName] else { return nil }
            return CategorySuggestion(relativePath: file.relativePath, category: category)
        }
    }
}

private final class SuggestionBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@Suite("Suggesting where a file might belong")
struct CategorySuggestionServiceTests {
    private let folder = FolderReference(id: FolderID(), url: URL(filePath: "/tmp/folder"))

    private func candidate(_ name: String) -> FileCandidate {
        FileCandidate(relativePath: name, byteSize: 10)
    }

    private func plan(unsorted: [FileCandidate]) -> TidyPlan {
        TidyPlan(groups: [], unsorted: unsorted, skipped: [])
    }

    private var rules: RuleSet { RuleSet(builtIn: KindRules.defaultRules) }

    @Test("A file's words are read and passed to the categoriser")
    func readsAndCategorises() async {
        let access = SuggestionAccessSpy()
        let extractor = SuggestionExtractorSpy()
        extractor.textByName = ["scan.pdf": "VAT RECEIPT Total 2.15"]
        let categoriser = SuggestionCategoriserStub(categoryByName: ["scan.pdf": .receipt])

        let service = CategorySuggestionService(
            access: access,
            extractor: extractor,
            categoriser: categoriser
        )
        let suggestions = await service.suggestions(
            for: plan(unsorted: [candidate("scan.pdf")]),
            rules: rules,
            folder: folder
        )

        #expect(suggestions.count == 1)
        #expect(suggestions[0].destination == "Finance/Receipts")
        #expect(suggestions[0].reading == "Looks like a receipt")
        #expect(categoriser.seen.value.first?.extractedText == "VAT RECEIPT Total 2.15")
    }

    @Test("Files are read inside the folder's grant, and it is opened once")
    func readsInsideTheGrant() async {
        let access = SuggestionAccessSpy()
        let extractor = SuggestionExtractorSpy()
        extractor.access = access

        let service = CategorySuggestionService(
            access: access,
            extractor: extractor,
            categoriser: SuggestionCategoriserStub()
        )
        _ = await service.suggestions(
            for: plan(unsorted: [candidate("a.pdf"), candidate("b.pdf"), candidate("c.pdf")]),
            rules: rules,
            folder: folder
        )

        #expect(extractor.readPaths.count == 3)
        #expect(!extractor.readOutsideScope)
        #expect(access.openCount == 1)
    }

    @Test("Nothing is read at all when the model is unavailable")
    func readsNothingWhenUnavailable() async {
        let extractor = SuggestionExtractorSpy()
        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: extractor,
            categoriser: SuggestionCategoriserStub(availability: .deviceNotEligible)
        )

        let suggestions = await service.suggestions(
            for: plan(unsorted: [candidate("a.pdf")]),
            rules: rules,
            folder: folder
        )

        #expect(suggestions.isEmpty)
        #expect(extractor.readPaths.isEmpty)
    }

    @Test("A file with no readable words is still asked about by name")
    func passesOnFilesWithoutText() async {
        let categoriser = SuggestionCategoriserStub(categoryByName: ["boarding-pass.pdf": .ticket])
        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: SuggestionExtractorSpy(),
            categoriser: categoriser
        )

        let suggestions = await service.suggestions(
            for: plan(unsorted: [candidate("boarding-pass.pdf")]),
            rules: rules,
            folder: folder
        )

        #expect(suggestions.count == 1)
        #expect(categoriser.seen.value.first?.extractedText == nil)
    }

    @Test("Only so many files are read, however many the folder holds")
    func boundsTheWork() async {
        let extractor = SuggestionExtractorSpy()
        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: extractor,
            categoriser: SuggestionCategoriserStub(),
            fileLimit: 3
        )

        _ = await service.suggestions(
            for: plan(unsorted: (0 ..< 50).map { candidate("f\($0).pdf") }),
            rules: rules,
            folder: folder
        )

        #expect(extractor.readPaths.count == 3)
    }

    @Test("A folder with nothing open to suggestion is not opened at all")
    func skipsEmptyWork() async {
        let access = SuggestionAccessSpy()
        let service = CategorySuggestionService(
            access: access,
            extractor: SuggestionExtractorSpy(),
            categoriser: SuggestionCategoriserStub()
        )

        let suggestions = await service.suggestions(
            for: plan(unsorted: []),
            rules: rules,
            folder: folder
        )

        #expect(suggestions.isEmpty)
        #expect(access.openCount == 0)
    }

    @Test("The reading is cut to what the categoriser can use")
    func boundsTextToWhatIsUseful() async {
        let extractor = SuggestionExtractorSpy()
        extractor.textByName = ["long.txt": String(repeating: "x", count: 5000)]
        let categoriser = SuggestionCategoriserStub(usefulTextLength: 40)

        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: extractor,
            categoriser: categoriser
        )
        _ = await service.suggestions(
            for: plan(unsorted: [candidate("long.txt")]),
            rules: rules,
            folder: folder
        )

        #expect(categoriser.seen.value.first?.extractedText?.count == 40)
    }
}

@Suite("Suggesting where a file might belong, at the edges")
struct CategorySuggestionEdgeTests {
    private let folder = FolderReference(id: FolderID(), url: URL(filePath: "/tmp/folder"))

    private func plan(unsorted: [FileCandidate]) -> TidyPlan {
        TidyPlan(groups: [], unsorted: unsorted, skipped: [])
    }

    private var rules: RuleSet { RuleSet(builtIn: KindRules.defaultRules) }

    @Test(
        "The service says whether the model can be asked, as the categoriser does",
        arguments: [IntelligenceAvailability.available, .notEnabled, .modelNotReady]
    )
    func availabilityIsTheCategorisers(state: IntelligenceAvailability) async {
        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: SuggestionExtractorSpy(),
            categoriser: SuggestionCategoriserStub(availability: state)
        )

        #expect(await service.availability == state)
    }

    @Test("A folder in the plan is never read as a document, and does not use up the limit")
    func foldersAreNotRead() async {
        let extractor = SuggestionExtractorSpy()
        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: extractor,
            categoriser: SuggestionCategoriserStub(),
            fileLimit: 2
        )

        _ = await service.suggestions(
            for: plan(unsorted: [
                FileCandidate(relativePath: "Projects", isDirectory: true),
                FileCandidate(relativePath: "Talk.key", isPackage: true, isDirectory: true),
                FileCandidate(relativePath: "a.pdf", byteSize: 10)
            ]),
            rules: rules,
            folder: folder
        )

        // A package is one document to the person who made it.
        #expect(extractor.readPaths == ["Talk.key", "a.pdf"])
    }

    @Test("A limit of none opens nothing and reads nothing")
    func zeroLimitDoesNoWork() async {
        let access = SuggestionAccessSpy()
        let extractor = SuggestionExtractorSpy()
        let service = CategorySuggestionService(
            access: access,
            extractor: extractor,
            categoriser: SuggestionCategoriserStub(),
            fileLimit: 0
        )

        let suggestions = await service.suggestions(
            for: plan(unsorted: [FileCandidate(relativePath: "a.pdf", byteSize: 10)]),
            rules: rules,
            folder: folder
        )

        #expect(suggestions.isEmpty)
        #expect(access.openCount == 0)
        #expect(extractor.readPaths.isEmpty)
    }

    @Test(
        "A folder that cannot be opened, or opens as nothing, yields no suggestions",
        arguments: [true, false]
    )
    func unopenableFolderSuggestsNothing(isRefused: Bool) async {
        let access = ScriptedAccess()
        if isRefused {
            access.failure = FolderAccessError.accessLost(folder.id)
        } else {
            access.omitsURLs = true
        }
        let extractor = SuggestionExtractorSpy()
        let service = CategorySuggestionService(
            access: access,
            extractor: extractor,
            categoriser: SuggestionCategoriserStub(categoryByName: ["a.pdf": .invoice])
        )

        let suggestions = await service.suggestions(
            for: plan(unsorted: [FileCandidate(relativePath: "a.pdf", byteSize: 10)]),
            rules: rules,
            folder: folder
        )

        // The preview goes on without remarks rather than failing over them.
        #expect(suggestions.isEmpty)
        #expect(extractor.readPaths.isEmpty)
    }

    /// The model costs seconds a file, and the files already read belong to
    /// a preview nobody is looking at any more.
    @Test("A preview closed while its files are read does not go on to ask the model")
    func closedWhileReadingAsksNothing() async {
        let extractor = SuggestionExtractorSpy()
        extractor.closesWhileReading = "f1.pdf"
        let categoriser = SuggestionCategoriserStub(categoryByName: ["f0.pdf": .invoice, "f1.pdf": .invoice])
        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: extractor,
            categoriser: categoriser
        )
        let candidates = (0 ..< 5).map { FileCandidate(relativePath: "f\($0).pdf", byteSize: 10) }

        let suggestions = await Task {
            await service.suggestions(for: plan(unsorted: candidates), rules: rules, folder: folder)
        }.value

        #expect(suggestions.isEmpty)
        #expect(extractor.readPaths == ["f0.pdf", "f1.pdf"])
        #expect(categoriser.asked.value == 0)
    }

    @Test("A grant given up because the preview closed is no failure, and suggests nothing")
    func cancelledGrantSuggestsNothing() async {
        let access = ScriptedAccess()
        access.failure = CancellationError()
        let categoriser = SuggestionCategoriserStub(categoryByName: ["a.pdf": .invoice])
        let service = CategorySuggestionService(
            access: access,
            extractor: SuggestionExtractorSpy(),
            categoriser: categoriser
        )

        let suggestions = await service.suggestions(
            for: plan(unsorted: [FileCandidate(relativePath: "a.pdf", byteSize: 10)]),
            rules: rules,
            folder: folder
        )

        #expect(suggestions.isEmpty)
    }

    @Test("Reading stops once nobody is waiting for the answer")
    func cancelledSuggestionsReadNothing() async {
        let extractor = SuggestionExtractorSpy()
        let service = CategorySuggestionService(
            access: SuggestionAccessSpy(),
            extractor: extractor,
            categoriser: SuggestionCategoriserStub()
        )
        let candidates = (0 ..< 5).map { FileCandidate(relativePath: "f\($0).pdf", byteSize: 10) }

        let asking = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await service.suggestions(
                for: plan(unsorted: candidates),
                rules: rules,
                folder: folder
            )
        }

        #expect(await asking.value.isEmpty)
        #expect(extractor.readPaths.isEmpty)
    }
}

@Suite("Folder names are ordered the way a person reads them")
struct WatchStatusOrderingTests {
    private func status(_ name: String) -> WatchStatus {
        WatchStatus(
            folderID: FolderID(),
            displayName: name,
            readyCount: 0,
            waitingCount: 0,
            checkedAt: Date(timeIntervalSince1970: 0)
        )
    }

    /// Scalar comparison is not alphabetical in any language: it files "Zdjęcia"
    /// before "Zebra" and pushes every accented name past "Z".
    @Test("Accented names sort where they belong, not after Z")
    func accentedNamesSortCorrectly() {
        let ordered = FolderWatchService
            .ordered(["Zebra", "Łódź", "Arbeit", "Ćwiczenia", "Zdjęcia"].map(status))
            .map(\.displayName)

        #expect(ordered == ["Arbeit", "Ćwiczenia", "Łódź", "Zdjęcia", "Zebra"])
    }

    @Test("Ordering is case-insensitive, as a reader expects")
    func caseInsensitive() {
        let ordered = FolderWatchService
            .ordered(["banana", "Apple", "cherry"].map(status))
            .map(\.displayName)

        #expect(ordered == ["Apple", "banana", "cherry"])
    }

    @Test("Numbers in names read as numbers, not as text")
    func numbersReadAsNumbers() {
        let ordered = FolderWatchService
            .ordered(["Folder 10", "Folder 2", "Folder 1"].map(status))
            .map(\.displayName)

        #expect(ordered == ["Folder 1", "Folder 2", "Folder 10"])
    }
}
