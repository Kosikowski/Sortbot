import Foundation
import Testing
import TidyDomain
import TidyApplication
@testable import TidyIntelligence

@Suite("FoundationModelsRuleSuggester")
struct FoundationModelsRuleSuggesterTests {
    @Test("A language the model does not speak is reported, not attempted", .touchesOnDeviceAI)
    func unsupportedLanguageIsReported() async {
        // Polish is not among the model's languages, so the app must fall back
        // to the manual builder rather than prompt in a language whose
        // guardrails Apple says are unreliable.
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "pl_PL"))

        guard case .languageNotSupported = suggester.availability else {
            // If the device cannot run the model at all, that is reported first
            // and this test has nothing to say.
            #expect(!suggester.availability.isAvailable)
            return
        }

        await #expect(throws: RuleSuggestionError.self) {
            try await suggester.suggestRule(describedBy: "Faktury do Finanse")
        }
    }

    @Test("An empty description is refused without troubling the model", .needsAppleIntelligence)
    func emptyDescriptionIsRefused() async {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "en_US"))

        await #expect(throws: RuleSuggestionError.notUnderstood) {
            try await suggester.suggestRule(describedBy: "   ")
        }
    }

    @Test("A locale with no language of its own is described in words, not by code", .touchesOnDeviceAI)
    func unnamedLanguageIsDescribed() {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: ""))

        guard case let .languageNotSupported(code) = suggester.availability else {
            // The model is unavailable on this machine for a more basic reason,
            // which is reported first and leaves this case unreachable.
            #expect(!suggester.availability.isAvailable)
            return
        }

        #expect(code.isEmpty)
        #expect(suggester.availability.explanation?.contains("this language") == true)
    }

    @Test("An answer whose conditions the description does not bear out still gives its folder")
    func folderAloneIsKept() throws {
        // Picked files, described by their extensions and names, none of
        // which says PDF or "models".
        let description = "Files with the extensions code-off-snippet, gguf, icon, named “Qwen3.gguf”"
        let answer = RuleSuggestion(fileKind: "pdf", nameContains: "models", destination: "Tools")

        let kept = try FoundationModelsRuleSuggester.kept(answer, groundedIn: description, kinds: .english)

        #expect(!kept.hasAnyCondition)
        #expect(kept.destination == "Tools")
    }

    @Test("An answer with neither a condition nor a folder is refused")
    func nothingIsRefused() {
        let answer = RuleSuggestion(fileKind: "pdf", destination: "")

        #expect(throws: RuleSuggestionError.notUnderstood) {
            try FoundationModelsRuleSuggester.kept(answer, groundedIn: "move these", kinds: .english)
        }
    }

    @Test("A description longer than the model can usefully read is cut, not refused")
    func capsALongDescription() throws {
        let rambling = String(repeating: "put invoices in Finance, ", count: 200)

        let prompt = try #require(FoundationModelsRuleSuggester.promptText(from: rambling))

        #expect(prompt.count == FoundationModelsRuleSuggester.usefulDescriptionLength)
        #expect(rambling.hasPrefix(prompt))
    }

    @Test("A description short enough to read is passed on as the person wrote it")
    func keepsAShortDescription() {
        #expect(
            FoundationModelsRuleSuggester.promptText(from: "  invoices to Finance  ")
                == "invoices to Finance"
        )
    }

    @Test("A description with nothing in it never reaches the model")
    func blankDescriptionHasNothingToSend() {
        #expect(FoundationModelsRuleSuggester.promptText(from: "   \n\t ") == nil)
        #expect(FoundationModelsRuleSuggester.promptText(from: "") == nil)
    }

    @Test("A description exactly as long as the model reads is passed on whole")
    func keepsADescriptionAtTheLimit() {
        let limit = FoundationModelsRuleSuggester.usefulDescriptionLength
        let exact = String(repeating: "a", count: limit - 1) + "Z"

        #expect(FoundationModelsRuleSuggester.promptText(from: exact) == exact)
        #expect(FoundationModelsRuleSuggester.promptText(from: exact + "Y") == exact)
    }

    @Test("Space before a pasted description does not use up what the model reads")
    func trimsBeforeCutting() throws {
        let words = String(repeating: "b", count: FoundationModelsRuleSuggester.usefulDescriptionLength)

        let prompt = try #require(
            FoundationModelsRuleSuggester.promptText(from: String(repeating: " \n", count: 300) + words)
        )

        #expect(prompt == words)
    }

    @Test("Line breaks inside a description are kept, since they separate what was said")
    func keepsInnerLineBreaks() {
        #expect(
            FoundationModelsRuleSuggester.promptText(from: "\ninvoices\nto Finance\n")
                == "invoices\nto Finance"
        )
    }

    @Test("An answer with a condition but no folder is kept, for the editor to finish")
    func conditionAloneIsKept() throws {
        let answer = RuleSuggestion(fileExtensions: ["pdf"], destination: "")

        let kept = try FoundationModelsRuleSuggester.kept(answer, groundedIn: "all the pdf files", kinds: .english)

        #expect(kept.fileExtensions == ["pdf"])
        #expect(kept.destination.isEmpty)
    }

    @Test("Where nobody has written down the words for kinds, the model's kind is taken on trust")
    func kindIsTrustedWithoutAVocabulary() throws {
        let answer = RuleSuggestion(fileKind: "pdf", destination: "Finanse")

        let kept = try FoundationModelsRuleSuggester.kept(
            answer,
            groundedIn: "faktury do Finanse",
            kinds: KindVocabulary.forLanguage(Locale(identifier: "pl_PL"))
        )

        #expect(kept.fileKind == "pdf")
    }

    @Test("What the description bears out is kept, even when the rest of the answer is dropped")
    func ungroundedConditionIsDropped() throws {
        let answer = RuleSuggestion(
            fileKind: "pdf",
            nameContains: "invoice",
            fileExtensions: ["pdf", "docx"],
            olderThanDays: 30,
            destination: "Finance"
        )

        let kept = try FoundationModelsRuleSuggester.kept(
            answer,
            groundedIn: "PDF invoices older than a month to Finance",
            kinds: .english
        )

        #expect(kept.fileKind == "pdf")
        #expect(kept.nameContains == "invoice")
        #expect(kept.fileExtensions == ["pdf"])
        #expect(kept.olderThanDays == 30)
        #expect(kept.destination == "Finance")
    }

    @Test(
        "A model kept away for any reason is refused with that reason, before the description is read",
        .touchesOnDeviceAI,
        arguments: ["pl_PL", "tlh", "", "en_US"]
    )
    func unavailableIsRefusedWithTheReason(identifier: String) async {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: identifier))
        let availability = suggester.availability
        guard !availability.isAvailable else { return }

        // Blank, so that only availability can explain what is thrown.
        await #expect(throws: RuleSuggestionError.unavailable(availability)) {
            try await suggester.suggestRule(describedBy: "  ")
        }
    }

    /// The cut counts characters and the model counts tokens. An emoji is
    /// several tokens, so a description well inside the cut can still be
    /// twice what the model holds, and it refuses before generating anything.
    @Test(
        "A description too dense for the model is said to be too long, not misunderstood",
        .needsAppleIntelligence,
        .timeLimit(.minutes(1))
    )
    func overlongDescriptionIsTooLong() async throws {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "en_US"))
        let description = "Move these files to Archive. " + String(repeating: "🌍", count: 1_970)
        #expect(try #require(FoundationModelsRuleSuggester.promptText(from: description)) == description)

        await #expect(throws: RuleSuggestionError.tooLong) {
            try await suggester.suggestRule(describedBy: description)
        }
    }

    @Test(
        "A suggestion nobody is waiting for any more ends as cancelled, not as a failure",
        .needsAppleIntelligence,
        .timeLimit(.minutes(1))
    )
    func cancelledBeforeAskingIsCancelled() async {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "en_US"))

        let asking = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await suggester.suggestRule(describedBy: "Move PDF files to Archive")
        }

        await #expect(throws: CancellationError.self) { try await asking.value }
    }

    /// What the model says varies, so this holds it to what every answer must
    /// be once it has been through the suggester, rather than to one answer.
    @Test(
        "A plainly worded rule comes back holding only what the words bear out",
        .needsAppleIntelligence,
        .timeLimit(.minutes(1))
    )
    func modelAnswerIsGrounded() async throws {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "en_US"))
        let description = "Move PDF files older than 30 days to Archive"
        let said = description.lowercased()

        let suggestion: RuleSuggestion
        do {
            suggestion = try await suggester.suggestRule(describedBy: description)
        } catch let error as RuleSuggestionError {
            // Declining is allowed; any other answer is not.
            #expect(error == .notUnderstood)
            return
        }

        #expect(suggestion.hasAnyCondition || !suggestion.destination.isEmpty)
        if let kind = suggestion.fileKind {
            #expect(FoundationModelsRuleSuggester.offeredKinds.contains(kind))
        }
        if let word = suggestion.nameContains {
            #expect(said.contains(word.lowercased()))
        }
        #expect(suggestion.fileExtensions.allSatisfy { said.contains($0) })
        #expect((suggestion.olderThanDays ?? 1) > 0)
        #expect((suggestion.largerThanMegabytes ?? 1) > 0)
        #expect(suggestion.destination == suggestion.destination.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test("The kinds offered to the model are the ones the editor can show")
    func offeredKindsMatchTheEditor() {
        // A kind the editor cannot display would produce a suggestion the user
        // could never see or change.
        #expect(FoundationModelsRuleSuggester.offeredKinds == [
            "image", "video", "audio", "pdf", "text", "archive", "font", "code", "script", "app"
        ])
    }
}

@Suite("FoundationModelsRuleSuggester — sizes in pixels")
struct PixelSuggestionKeptTests {
    @Test("A resolution the person typed is kept as the two limits it names")
    func resolutionKept() throws {
        let answer = RuleSuggestion(
            fileKind: "image", narrowerThanPixels: 800, shorterThanPixels: 600, destination: "Miniatures"
        )

        let kept = try FoundationModelsRuleSuggester.kept(
            answer,
            groundedIn: "Put all images with resolution lower than 800x600 to Miniatures folder.",
            kinds: .english
        )

        #expect(kept.fileKind == "image")
        #expect(kept.narrowerThanPixels == 800)
        #expect(kept.shorterThanPixels == 600)
        #expect(kept.widerThanPixels == nil)
        #expect(kept.tallerThanPixels == nil)
    }

    @Test("An answer whose only condition is an invented size is a folder and nothing else")
    func inventedSizeLeavesOnlyTheFolder() throws {
        let answer = RuleSuggestion(widerThanPixels: 1_920, destination: "Wallpapers")

        let kept = try FoundationModelsRuleSuggester.kept(answer, groundedIn: "big pictures to Wallpapers", kinds: .english)

        #expect(kept.widerThanPixels == nil)
        #expect(!kept.hasAnyCondition)
        #expect(kept.destination == "Wallpapers")
    }
}
