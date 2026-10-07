import Foundation
import FoundationModels
import Testing
import TidyApplication
@testable import TidyIntelligence

/// What each way the model can fail comes to. Built from the errors
/// themselves, so it runs where the model cannot.
@Suite("What a failed suggestion is reported as")
struct SuggestionOutcomeTests {
    private typealias GenerationError = LanguageModelSession.GenerationError

    private static let context = GenerationError.Context(debugDescription: "test")

    @Test("A description longer than the model holds is too long, not misunderstood")
    func contextWindowIsTooLong() {
        #expect(FoundationModelsRuleSuggester.outcome(of: GenerationError.exceededContextWindowSize(Self.context)) == .tooLong)
    }

    @Test("Stopped by the safety checks, or refused, the description was declined")
    func guardrailsAreDeclined() {
        let refusal = GenerationError.Refusal(transcriptEntries: [])

        #expect(FoundationModelsRuleSuggester.outcome(of: GenerationError.guardrailViolation(Self.context)) == .declined)
        #expect(FoundationModelsRuleSuggester.outcome(of: GenerationError.refusal(refusal, Self.context)) == .declined)
    }

    @Test("A language the model does not read is said to be the language")
    func unsupportedLanguageIsTheLanguage() {
        #expect(
            FoundationModelsRuleSuggester.outcome(of: GenerationError.unsupportedLanguageOrLocale(Self.context))
                == .unsupportedLanguage
        )
    }

    @Test("A model with too much to do is busy, which waiting outlasts")
    func rateLimitIsBusy() {
        #expect(FoundationModelsRuleSuggester.outcome(of: GenerationError.rateLimited(Self.context)) == .busy)
        #expect(FoundationModelsRuleSuggester.outcome(of: GenerationError.concurrentRequests(Self.context)) == .busy)
    }

    @Test("A model whose files are not on the Mac yet is still getting ready")
    func missingAssetsAreNotReady() {
        #expect(
            FoundationModelsRuleSuggester.outcome(of: GenerationError.assetsUnavailable(Self.context))
                == .unavailable(.modelNotReady)
        )
    }

    @Test("An answer that could not be read into a draft did not come through")
    func unreadableAnswerIsNotUnderstood() {
        #expect(FoundationModelsRuleSuggester.outcome(of: GenerationError.decodingFailure(Self.context)) == .notUnderstood)
        #expect(FoundationModelsRuleSuggester.outcome(of: GenerationError.unsupportedGuide(Self.context)) == .notUnderstood)
    }

    @Test("An error from anywhere else did not come through either")
    func otherErrorsAreNotUnderstood() {
        #expect(FoundationModelsRuleSuggester.outcome(of: CocoaError(.fileReadUnknown)) == .notUnderstood)
        #expect(FoundationModelsRuleSuggester.outcome(of: URLError(.timedOut)) == .notUnderstood)
    }
}
