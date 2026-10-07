import Foundation
import Testing
@testable import TidyApplication

/// These cover the value types the app reasons about — the suggestion, what
/// grounds it, and what the machine can do — rather than the model that fills
/// them in. They moved here with the types themselves.

@Suite("RuleSuggestion")
struct RuleSuggestionTests {
    @Test("A suggestion with no conditions is refused — it would match everything")
    func rejectsConditionlessSuggestion() {
        let suggestion = RuleSuggestion(destination: "Finance")

        #expect(!suggestion.hasAnyCondition)
        #expect(!suggestion.isUsable)
    }

    @Test("A suggestion needs somewhere to put the files")
    func rejectsMissingDestination() {
        let suggestion = RuleSuggestion(fileKind: "pdf", destination: "")

        #expect(suggestion.hasAnyCondition)
        #expect(!suggestion.isUsable)
    }

    @Test("A destination that climbs out of the folder is refused")
    func rejectsEscapingDestination() {
        let suggestion = RuleSuggestion(fileKind: "pdf", destination: "../Elsewhere")

        #expect(!suggestion.isUsable)
    }

    @Test(
        "Any single condition is enough",
        arguments: [
            RuleSuggestion(fileKind: "pdf", destination: "Finance"),
            RuleSuggestion(nameContains: "invoice", destination: "Finance"),
            RuleSuggestion(fileExtensions: ["psd"], destination: "Design"),
            RuleSuggestion(olderThanDays: 30, destination: "Archive"),
            RuleSuggestion(largerThanMegabytes: 100, destination: "Large")
        ]
    )
    func acceptsAnyCondition(suggestion: RuleSuggestion) {
        #expect(suggestion.isUsable)
    }

    @Test("An empty name fragment does not count as a condition")
    func emptyNameFragmentIsNotACondition() {
        #expect(!RuleSuggestion(nameContains: "", destination: "Finance").hasAnyCondition)
    }

    @Test(
        "Every unavailable state explains itself, and being available says nothing",
        arguments: [
            (IntelligenceAvailability.available, false),
            (.deviceNotEligible, true),
            (.notEnabled, true),
            (.modelNotReady, true),
            (.languageNotSupported(languageCode: "pl"), true),
            (.unknown, true)
        ]
    )
    func availabilityExplanations(state: IntelligenceAvailability, explains: Bool) {
        #expect((state.explanation != nil) == explains)
        #expect(state.isAvailable == (state == .available))
    }

    @Test("An unsupported language is named, not just coded")
    func languageExplanationNamesTheLanguage() throws {
        let explanation = try #require(
            IntelligenceAvailability.languageNotSupported(languageCode: "pl").explanation
        )

        // The reader is the one being told no; "isn't available in pl yet" tells
        // them nothing.
        #expect(explanation.contains("Polish"))
        #expect(!explanation.contains(" pl "))
        #expect(explanation.contains("by hand"))
    }

    @Test("An unrecognised language code is shown as-is rather than blanked out")
    func unknownCodeStillReads() {
        #expect(IntelligenceAvailability.languageName("zz-ZZ") == "zz-ZZ")
    }

    @Test("A missing language code falls back to words, never to nothing")
    func emptyCodeReads() {
        #expect(!IntelligenceAvailability.languageName("").isEmpty)
    }

    @Test("A language with no name is described in the reader's own language")
    func emptyCodeIsTranslated() {
        // The branch only runs for a genuinely empty code, so a stand-in like
        // "this language" put in place of a missing one would step over it and
        // land an English phrase inside a translated sentence.
        #expect(IntelligenceAvailability.languageName("") == "this language")

        let explanation = IntelligenceAvailability.languageNotSupported(languageCode: "").explanation
        #expect(explanation?.contains("this language") == true)
    }
}

@Suite("Grounding a suggestion in the words the person used")
struct SuggestionGroundingTests {
    @Test("Keeps a name fragment the request actually contains")
    func keepsQuotedName() {
        let grounded = RuleSuggestion(nameContains: "invoice", destination: "Finance")
            .grounded(in: "put invoices older than a month in Finance")

        #expect(grounded.nameContains == "invoice")
    }

    @Test("Drops a name fragment the request never mentioned")
    func dropsInventedName() {
        let grounded = RuleSuggestion(nameContains: "notes", destination: "Large Files")
            .grounded(in: "anything bigger than 100 MB goes to Large Files")

        #expect(grounded.nameContains == nil)
    }

    @Test("Drops extensions the request never mentioned, keeping the ones it did")
    func dropsInventedExtensions() {
        let grounded = RuleSuggestion(fileExtensions: ["psd", "ai", "png"], destination: "Design")
            .grounded(in: "psd and ai files belong in Design")

        #expect(grounded.fileExtensions == ["psd", "ai"])
    }

    @Test("Normalises a leading dot and casing before matching")
    func normalisesExtensions() {
        let grounded = RuleSuggestion(fileExtensions: [".PSD", " ai "], destination: "Design")
            .grounded(in: "Move PSD and AI files to Design")

        #expect(grounded.fileExtensions == ["psd", "ai"])
    }

    @Test("Keeps a kind the request means without naming", arguments: [
        ("move screenshots into a folder called Shots", "image"),
        ("put my photos in Pictures", "image"),
        ("mp3s go to Music", "audio"),
        ("old zip archives from last year go to Archive", "archive"),
    ])
    func keepsMeantKind(request: String, kind: String) {
        let grounded = RuleSuggestion(fileKind: kind, destination: "Somewhere")
            .grounded(in: request)

        #expect(grounded.fileKind == kind)
    }

    @Test("Drops a kind the request never asked for", arguments: [
        ("anything bigger than 100 MB goes to Large Files", "text"),
        ("put invoices older than a month in Finance", "text"),
        ("psd and ai files belong in Design", "image"),
    ])
    func dropsInventedKind(request: String, kind: String) {
        let grounded = RuleSuggestion(fileKind: kind, destination: "Somewhere")
            .grounded(in: request)

        #expect(grounded.fileKind == nil)
    }

    @Test("Takes the kind on trust in a language with no vocabulary written down")
    func keepsKindWithoutVocabulary() {
        let grounded = RuleSuggestion(fileKind: "image", destination: "Bilder")
            .grounded(in: "Screenshots nach Bilder verschieben", kinds: nil)

        #expect(grounded.fileKind == "image")
    }

    @Test("A word inside a longer word does not count as saying the kind")
    func doesNotMatchWithinWords() {
        let grounded = RuleSuggestion(fileKind: "text", destination: "Docs")
            .grounded(in: "move the documentation build output to Docs")

        #expect(grounded.fileKind == nil)
    }

    @Test("Keeps an age and a size the request gives, in words or in figures")
    func keepsNumbers() {
        let grounded = RuleSuggestion(
            olderThanDays: 30,
            largerThanMegabytes: 100,
            destination: "Finance"
        ).grounded(in: "invoices older than a month and bigger than 100 MB go in Finance")

        #expect(grounded.olderThanDays == 30)
        #expect(grounded.largerThanMegabytes == 100)
    }

    @Test("A suggestion left with nothing but a destination is not usable")
    func groundingCanEmptyASuggestion() {
        let grounded = RuleSuggestion(
            nameContains: "notes",
            fileExtensions: ["txt"],
            destination: "Large Files"
        ).grounded(in: "anything bigger than 100 MB goes to Large Files")

        #expect(!grounded.hasAnyCondition)
        #expect(!grounded.isUsable)
    }

    @Test("The folder's own name is not evidence about the files going into it")
    func ignoresDestinationMention() {
        let grounded = RuleSuggestion(
            nameContains: "Large Files",
            largerThanMegabytes: 100,
            destination: "Large Files"
        ).grounded(in: "anything bigger than 100 MB goes to Large Files")

        #expect(grounded.nameContains == nil)
        #expect(grounded.largerThanMegabytes == 100)
    }

    @Test("A word said about the files survives the folder sharing it")
    func keepsWordSaidTwice() {
        let grounded = RuleSuggestion(nameContains: "invoice", destination: "Invoices")
            .grounded(in: "put invoices in a folder called Invoices")

        #expect(grounded.nameContains == "invoice")
    }

    @Test("An empty name fragment is dropped rather than kept as blank")
    func dropsBlankName() {
        let grounded = RuleSuggestion(nameContains: "   ", destination: "Finance")
            .grounded(in: "put things in Finance")

        #expect(grounded.nameContains == nil)
    }
}

@Suite("A suggestion about files picked in the plan")
struct PickedFilesSuggestionTests {
    /// The description the plan writes for picked files names every extension
    /// up front, so none the model proposes is thrown away as unfounded — which
    /// is what happened to every extension of a file it was never shown.
    @Test("Every extension named in the description survives grounding")
    func everyExtensionSurvives() {
        let description = "Files with the extensions code-off-snippet, gguf, icon, named “Qwen3-0.6B-Q4_K_M.gguf”, “SPS.icon”, “Temp.code-off-snippet”"
        let suggestion = RuleSuggestion(fileExtensions: ["gguf", "icon", "code-off-snippet"], destination: "Tools")

        let grounded = suggestion.grounded(in: description)

        #expect(grounded.fileExtensions == ["gguf", "icon", "code-off-snippet"])
    }
}

@Suite("The kinds added for fonts, code, scripts and apps")
struct NewKindGroundingTests {
    @Test(
        "A kind is kept when the request names it",
        arguments: [
            ("font", "put the fonts I download into Type"),
            ("code", "move python and swift source into Projects"),
            ("script", "shell scripts go in Scripts"),
            ("app", "apps I download go to Apps")
        ]
    )
    func keptWhenNamed(kind: String, request: String) {
        let grounded = RuleSuggestion(fileKind: kind, destination: "Somewhere").grounded(in: request)
        #expect(grounded.fileKind == kind)
    }

    @Test("A kind the request never mentions is dropped", arguments: ["font", "code", "script", "app"])
    func droppedWhenUnsaid(kind: String) {
        let grounded = RuleSuggestion(fileKind: kind, destination: "Big").grounded(in: "anything over 100 MB goes to Big")
        #expect(grounded.fileKind == nil)
    }
}

@Suite("A kind named only by an extension its files are not")
struct ForeignExtensionGroundingTests {
    /// A .woff file is no font to macOS, and HTML, CSS, a .ts file and a
    /// notebook are no source code, so a kind kept on the strength of their
    /// extension makes a rule none of those files fits.
    @Test(
        "is not kept",
        arguments: [
            ("font", "move woff files to Web Fonts", "Web Fonts"),
            ("code", "html pages to Web", "Web"),
            ("code", "css and typescript go to Site", "Site"),
            ("code", "put my notebooks and ipynb files in Analysis", "Analysis"),
            ("text", "docx files to Word", "Word")
        ]
    )
    func notKept(kind: String, request: String, destination: String) {
        let grounded = RuleSuggestion(fileKind: kind, destination: destination).grounded(in: request)
        #expect(grounded.fileKind == nil)
    }
}
