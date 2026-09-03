import Foundation
import TidyApplication
import Testing
@testable import TidyIntelligence

/// Holds a reader still until the test lets it go, so cancellation lands in a
/// known place rather than wherever the scheduler happened to be.
private actor Gate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}

/// Answers in the model's place, and remembers what it was asked.
private actor ScriptedReader: DocumentCategoryReading {
    nonisolated let availability: IntelligenceAvailability

    private let answer: String?
    private let startedFirstRead: Gate?
    private let holdFirstRead: Gate?
    private(set) var prompts: [String] = []

    var readCount: Int { prompts.count }

    init(
        answer: String?,
        availability: IntelligenceAvailability = .available,
        startedFirstRead: Gate? = nil,
        holdFirstRead: Gate? = nil
    ) {
        self.answer = answer
        self.availability = availability
        self.startedFirstRead = startedFirstRead
        self.holdFirstRead = holdFirstRead
    }

    func readCategoryName(for prompt: String) async -> String? {
        prompts.append(prompt)
        if prompts.count == 1, let startedFirstRead, let holdFirstRead {
            await startedFirstRead.open()
            await holdFirstRead.wait()
        }
        return answer
    }
}

private func summary(_ fileName: String, text: String? = nil) -> FileSummary {
    FileSummary(
        relativePath: "Downloads/\(fileName)",
        fileName: fileName,
        pathExtension: URL(fileURLWithPath: fileName).pathExtension,
        extractedText: text
    )
}

@Suite("The prompt a file is described to the model with")
struct FileCategoriserPromptTests {
    private let categoriser = FoundationModelsFileCategoriser(reader: ScriptedReader(answer: nil))

    @Test("A file with nothing readable in it is asked about by name")
    func namesTheFile() {
        #expect(categoriser.prompt(for: summary("Receipt 2026.pdf")) == "File name: Receipt 2026.pdf")
    }

    @Test("Words found in the file are offered alongside the name")
    func offersTheText() {
        let prompt = categoriser.prompt(for: summary("scan.pdf", text: "VAT RECEIPT\nTotal 2.15"))

        #expect(prompt.contains("File name: scan.pdf"))
        #expect(prompt.contains("VAT RECEIPT"))
    }

    @Test("Text that is only whitespace is not offered as text")
    func ignoresBlankText() {
        #expect(categoriser.prompt(for: summary("empty.txt", text: "  \n ")) == "File name: empty.txt")
    }

    @Test("Only the words worth reading are sent, however long the file is")
    func cutsLongText() {
        let prompt = categoriser.prompt(
            for: summary("long.txt", text: String(repeating: "a", count: 50_000))
        )

        #expect(prompt.contains(String(repeating: "a", count: categoriser.usefulTextLength)))
        #expect(!prompt.contains(String(repeating: "a", count: categoriser.usefulTextLength + 1)))
    }
}

@Suite("FoundationModelsFileCategoriser")
struct FileCategoriserTests {
    @Test("A reading the app knows becomes a suggestion the preview can show")
    func readingBecomesASuggestion() async throws {
        let categoriser = FoundationModelsFileCategoriser(reader: ScriptedReader(answer: "receipt"))

        let suggestions = await categoriser.suggestCategories(for: [summary("scan.pdf")])

        let suggestion = try #require(suggestions.first)
        #expect(suggestion.relativePath == "Downloads/scan.pdf")
        #expect(suggestion.category == .receipt)
        #expect(suggestion.destination == "Finance/Receipts")
        #expect(suggestion.reading == "Looks like a receipt")
    }

    @Test("Unknown is a real answer, and it says nothing about the file")
    func unknownSaysNothing() async {
        let categoriser = FoundationModelsFileCategoriser(reader: ScriptedReader(answer: "unknown"))

        #expect(await categoriser.suggestCategories(for: [summary("scan.pdf")]).isEmpty)
    }

    @Test("A kind this app has never heard of is read as no opinion, not as a guess")
    func unrecognisedKindIsUnknown() async {
        // The model can only answer from the list it is given, but the list and
        // the app's categories are two declarations, and this is what happens
        // when they drift.
        let categoriser = FoundationModelsFileCategoriser(reader: ScriptedReader(answer: "hologram"))

        #expect(await categoriser.suggestCategories(for: [summary("scan.pdf")]).isEmpty)
    }

    @Test("A file the model declined is left alone rather than guessed at")
    func silenceLeavesTheFileAlone() async {
        let categoriser = FoundationModelsFileCategoriser(reader: ScriptedReader(answer: nil))

        #expect(await categoriser.suggestCategories(for: [summary("scan.pdf")]).isEmpty)
    }

    @Test("No more files are asked about than the limit allows")
    func stopsAtTheFileLimit() async {
        let reader = ScriptedReader(answer: "receipt")
        let categoriser = FoundationModelsFileCategoriser(reader: reader, fileLimit: 3)

        let suggestions = await categoriser.suggestCategories(
            for: (0 ..< 10).map { summary("receipt-\($0).pdf") }
        )

        // A folder of a thousand strays must not turn a preview into a wait.
        #expect(await reader.readCount == 3)
        #expect(suggestions.count == 3)
    }

    @Test("An unavailable model is not asked anything at all")
    func unavailableModelIsNotAsked() async {
        let reader = ScriptedReader(answer: "receipt", availability: .notEnabled)
        let categoriser = FoundationModelsFileCategoriser(reader: reader)

        #expect(await categoriser.suggestCategories(for: [summary("scan.pdf")]).isEmpty)
        #expect(await reader.readCount == 0)
        #expect(!categoriser.availability.isAvailable)
    }

    @Test("Closing the preview stops it asking about the rest of the files")
    func cancellationStopsTheLoop() async {
        let started = Gate()
        let held = Gate()
        let reader = ScriptedReader(
            answer: "receipt",
            startedFirstRead: started,
            holdFirstRead: held
        )
        let categoriser = FoundationModelsFileCategoriser(reader: reader)
        let files = (0 ..< 5).map { summary("receipt-\($0).pdf") }

        let reading = Task { await categoriser.suggestCategories(for: files) }
        await started.wait()
        reading.cancel()
        await held.open()
        let suggestions = await reading.value

        // The file already being read still counts; the four behind it are not
        // asked about at all.
        #expect(await reader.readCount == 1)
        #expect(suggestions.count == 1)
    }

    @Test("A locale with no language of its own is described in words, not left blank")
    func unnamedLanguageIsDescribed() {
        let categoriser = FoundationModelsFileCategoriser(locale: Locale(identifier: ""))

        guard case let .languageNotSupported(code) = categoriser.availability else {
            // The model is unavailable on this machine for a more basic reason,
            // which is reported first and leaves this case unreachable.
            #expect(!categoriser.availability.isAvailable)
            return
        }

        #expect(code.isEmpty)
        #expect(categoriser.availability.explanation?.contains("this language") == true)
    }
}
