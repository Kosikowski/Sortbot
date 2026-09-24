import Foundation
import Testing
import TidyDomain
import TidyApplication
@testable import TidyIntelligence

@Suite("FoundationModelsRuleSuggester")
struct FoundationModelsRuleSuggesterTests {
    @Test("A language the model does not speak is reported, not attempted")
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

    @Test("An empty description is refused without troubling the model")
    func emptyDescriptionIsRefused() async {
        let suggester = FoundationModelsRuleSuggester(locale: Locale(identifier: "en_US"))
        guard suggester.availability.isAvailable else { return }

        await #expect(throws: RuleSuggestionError.notUnderstood) {
            try await suggester.suggestRule(describedBy: "   ")
        }
    }

    @Test("A locale with no language of its own is described in words, not by code")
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

    @Test("The kinds offered to the model are the ones the editor can show")
    func offeredKindsMatchTheEditor() {
        // A kind the editor cannot display would produce a suggestion the user
        // could never see or change.
        #expect(FoundationModelsRuleSuggester.offeredKinds == [
            "image", "video", "audio", "pdf", "text", "archive", "font", "code", "script", "app"
        ])
    }
}
