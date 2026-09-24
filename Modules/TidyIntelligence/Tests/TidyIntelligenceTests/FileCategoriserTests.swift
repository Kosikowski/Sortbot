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

    @Test("The words are set apart from the name, so the model can tell which is which")
    func separatesTextFromName() {
        #expect(
            categoriser.prompt(for: summary("scan.pdf", text: "VAT RECEIPT"))
                == "File name: scan.pdf\n\nText in the file:\nVAT RECEIPT"
        )
    }

    @Test("Text exactly as long as the limit is sent whole, and one character more is cut")
    func cutsAtTheLimitExactly() {
        let limit = categoriser.usefulTextLength
        let fits = String(repeating: "a", count: limit - 1) + "Z"
        let over = fits + "Y"

        #expect(categoriser.prompt(for: summary("fits.txt", text: fits)).hasSuffix("aZ"))
        #expect(categoriser.prompt(for: summary("over.txt", text: over)).hasSuffix("aZ"))
    }

    @Test("Blank lines before the words do not use up what is sent")
    func trimsBeforeCutting() {
        let text = String(repeating: "\n", count: 500) + String(repeating: "a", count: 2_000)

        let prompt = categoriser.prompt(for: summary("padded.txt", text: text))

        #expect(prompt.hasSuffix("\n" + String(repeating: "a", count: categoriser.usefulTextLength)))
    }
}

/// Answers each file by name, so one run can hold a mixture of readings.
private actor ReaderByFileName: DocumentCategoryReading {
    nonisolated let availability = IntelligenceAvailability.available

    private let answers: [String: String]
    private(set) var prompts: [String] = []

    init(_ answers: [String: String]) {
        self.answers = answers
    }

    func readCategoryName(for prompt: String) async -> String? {
        prompts.append(prompt)
        return answers.first { prompt.hasPrefix("File name: \($0.key)") }?.value
    }
}

@Suite("Which files the categoriser asks about, and what it keeps")
struct FileCategoriserLoopTests {
    @Test("Only the files the model had an opinion about come back, in the order given")
    func keepsOnlyOpinionsInOrder() async {
        let reader = ReaderByFileName([
            "a.pdf": "invoice",
            "c.pdf": "unknown",
            "d.pdf": "hologram",
            "e.pdf": "ticket"
        ])
        let categoriser = FoundationModelsFileCategoriser(reader: reader)

        let suggestions = await categoriser.suggestCategories(
            for: ["a.pdf", "b.pdf", "c.pdf", "d.pdf", "e.pdf"].map { summary($0) }
        )

        #expect(suggestions.map(\.relativePath) == ["Downloads/a.pdf", "Downloads/e.pdf"])
        #expect(suggestions.map(\.category) == [.invoice, .ticket])
        // Silence about one file is not a reason to stop asking about the next.
        #expect(await reader.prompts.count == 5)
    }

    @Test("Each file is described by its own prompt, in the order given")
    func asksWithEachFilesPrompt() async {
        let reader = ReaderByFileName([:])
        let categoriser = FoundationModelsFileCategoriser(reader: reader)
        let files = [summary("scan.pdf", text: "VAT RECEIPT"), summary("notes.txt")]

        _ = await categoriser.suggestCategories(for: files)

        #expect(await reader.prompts == files.map(categoriser.prompt(for:)))
    }

    @Test(
        "Every category the app knows is recognised when the model names it",
        arguments: DocumentCategory.allCases.filter { $0 != .unknown }
    )
    func everyCategoryIsRecognised(category: DocumentCategory) async throws {
        let categoriser = FoundationModelsFileCategoriser(reader: ScriptedReader(answer: category.rawValue))

        let suggestion = try #require(await categoriser.suggestCategories(for: [summary("scan.pdf")]).first)

        #expect(suggestion.category == category)
        #expect(suggestion.destination == category.destination)
    }

    @Test(
        "No more files are asked about than there are, nor than the limit allows",
        arguments: [(0, 20, 0), (3, 20, 3), (3, 3, 3), (4, 3, 3), (5, 0, 0)]
    )
    func asksAboutAtMostTheLimit(fileCount: Int, fileLimit: Int, expected: Int) async {
        let reader = ScriptedReader(answer: "receipt")
        let categoriser = FoundationModelsFileCategoriser(reader: reader, fileLimit: fileLimit)

        let suggestions = await categoriser.suggestCategories(
            for: (0 ..< fileCount).map { summary("receipt-\($0).pdf") }
        )

        #expect(await reader.readCount == expected)
        #expect(suggestions.count == expected)
    }

    @Test("A preview closed before reading began asks the model nothing")
    func cancelledBeforeStartingAsksNothing() async {
        let reader = ScriptedReader(answer: "receipt")
        let categoriser = FoundationModelsFileCategoriser(reader: reader)
        let begin = Gate()

        let reading = Task {
            await begin.wait()
            return await categoriser.suggestCategories(for: [summary("scan.pdf")])
        }
        reading.cancel()
        await begin.open()

        #expect(await reading.value.isEmpty)
        #expect(await reader.readCount == 0)
    }

    @Test(
        "Whatever keeps the model away is reported as it is, and nothing is asked",
        arguments: [
            IntelligenceAvailability.deviceNotEligible,
            .notEnabled,
            .modelNotReady,
            .languageNotSupported(languageCode: "pl"),
            .unknown
        ]
    )
    func unavailableForAnyReason(availability: IntelligenceAvailability) async {
        let reader = ScriptedReader(answer: "receipt", availability: availability)
        let categoriser = FoundationModelsFileCategoriser(reader: reader)

        #expect(categoriser.availability == availability)
        #expect(await categoriser.suggestCategories(for: [summary("scan.pdf")]).isEmpty)
        #expect(await reader.readCount == 0)
    }
}

/// The real model, where this Mac has one; the same gate as the rest of the
/// package, so a machine without Apple Intelligence passes by having nothing to
/// say.
@Suite("Reading a file with the on-device model")
struct OnDeviceCategoryReaderTests {
    private let reader = OnDeviceCategoryReader(locale: Locale(identifier: "en_US"))

    /// The model answers from its own list of kinds and the app files by
    /// another. A name on the first and not the second would be dropped as no
    /// opinion without a word, so this is where the two lists meet.
    @Test("The model only ever names a kind the app knows", .timeLimit(.minutes(1)))
    func namesOnlyKnownKinds() async {
        guard reader.availability.isAvailable else { return }
        let categoriser = FoundationModelsFileCategoriser(reader: reader)
        let prompt = categoriser.prompt(for: summary("Receipt 2026.pdf", text: "VAT RECEIPT\nTotal 2.15"))

        if let answer = await reader.readCategoryName(for: prompt) {
            #expect(DocumentCategory(rawValue: answer) != nil, "the model named \(answer)")
        }
    }

    @Test("A prompt the model cannot hold is no reading, not a failure", .timeLimit(.minutes(1)))
    func refusalIsNoReading() async {
        guard reader.availability.isAvailable else { return }

        // Twice the model's context, so it refuses before generating anything.
        #expect(await reader.readCategoryName(for: String(repeating: "receipt ", count: 8_000)) == nil)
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
