public import Foundation
public import TidyApplication
internal import FoundationModels

/// Turns a sentence into a draft rule using the on-device model.
///
/// Guided generation rather than parsing prose: the model is constrained to this
/// shape, so what comes back is either a usable draft or nothing — never text
/// that has to be interpreted. Nothing leaves the Mac.
public struct FoundationModelsRuleSuggester: RuleSuggesting {
    /// The kinds the editor offers, so a suggestion can always be shown in it.
    static let offeredKinds = [
        "image", "video", "audio", "pdf", "text", "archive", "font", "code", "script", "app"
    ]

    /// The most of a description the model is asked to read.
    ///
    /// Someone who pastes half a document still means the sentence they started
    /// with, and the model's context is finite: spending it on the rest makes
    /// the rule worse rather than better. Cut rather than refused, because a
    /// long description is a person being thorough, not a mistake.
    ///
    /// Room for a description of files picked in the plan, too — every
    /// extension, then the names — which at 500 characters was cut after a
    /// dozen names.
    public static let usefulDescriptionLength = 2_000

    private let locale: Locale

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public var availability: IntelligenceAvailability {
        ModelAvailability.current(in: locale)
    }

    public func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
        let availability = availability
        guard availability.isAvailable else {
            throw RuleSuggestionError.unavailable(availability)
        }

        guard let description = Self.promptText(from: text) else {
            throw RuleSuggestionError.notUnderstood
        }
        // Several seconds of the model's time, so not spent on an editor that
        // has already closed.
        try Task.checkCancellation()

        let session = LanguageModelSession(instructions: Self.instructions)
        let draft: DraftRule
        do {
            draft = try await session.respond(to: description, generating: DraftRule.self).content
        } catch let cancelled as CancellationError {
            throw cancelled
        } catch {
            // Closed while the model worked. Whatever the model then failed
            // with, nobody is waiting to be told about it.
            try Task.checkCancellation()
            throw Self.outcome(of: error)
        }

        // Grounded against what the model was actually shown, so a condition
        // cannot be justified by words beyond the cut that it never saw.
        return try Self.kept(draft.asSuggestion, groundedIn: description, kinds: KindVocabulary.forLanguage(locale))
    }

    /// What a failed generation comes to for the person who asked.
    ///
    /// Each failure the person can do something about is told apart, since
    /// the advice differs: shorten it, word it differently, use another
    /// language, wait. Only an answer that could not be read into a draft —
    /// or a failure this build has never heard of — is "not understood".
    /// The log keeps the error's domain and code whatever it comes to.
    static func outcome(of error: any Error) -> RuleSuggestionError {
        let failure = error as NSError
        IntelligenceLog.model.debug(
            "The model drafted no rule: \(failure.domain, privacy: .public) \(failure.code)"
        )

        #if compiler(>=6.4)
        // macOS 27 reports these through types of its own, and the SDK that
        // declares them is the one that comes with this compiler.
        if #available(macOS 27, *), let outcome = outcome(ofMacOS27Error: error) {
            return outcome
        }
        #endif

        guard let generation = error as? LanguageModelSession.GenerationError else {
            return .notUnderstood
        }
        return switch generation {
        case .exceededContextWindowSize: .tooLong
        case .guardrailViolation, .refusal: .declined
        case .unsupportedLanguageOrLocale: .unsupportedLanguage
        // A session per request means this app never has two in the air, so
        // another app is keeping the model busy, which waiting outlasts.
        case .rateLimited, .concurrentRequests: .busy
        // The model's files are not on this Mac yet, which is what "still
        // getting ready" already says, with the way round it.
        case .assetsUnavailable: .unavailable(.modelNotReady)
        // The answer could not be read into the shape it was asked for.
        case .decodingFailure, .unsupportedGuide: .notUnderstood
        @unknown default: .notUnderstood
        }
    }

    #if compiler(>=6.4)
    @available(macOS 27, *)
    private static func outcome(ofMacOS27Error error: any Error) -> RuleSuggestionError? {
        if let language = error as? LanguageModelError {
            return switch language {
            case .contextSizeExceeded: .tooLong
            case .guardrailViolation, .refusal: .declined
            case .unsupportedLanguageOrLocale: .unsupportedLanguage
            // A request that took too long is one the model had no room
            // for, so the advice is the same: try again shortly.
            case .rateLimited, .timeout: .busy
            case .unsupportedCapability, .unsupportedTranscriptContent, .unsupportedGenerationGuide:
                .notUnderstood
            @unknown default: .notUnderstood
            }
        }
        if error is SystemLanguageModel.Error {
            return .unavailable(.modelNotReady)
        }
        if let session = error as? LanguageModelSession.Error, session == .concurrentRequests {
            return .busy
        }
        return nil
    }
    #endif

    /// What of the model's answer is kept: only what the description bears
    /// out, and refused only when that leaves nothing at all.
    ///
    /// A folder alone is still an answer. The editor opened on files picked in
    /// the plan already has their clauses, and takes the folder for them; one
    /// written from nothing says the answer did not come through.
    static func kept(
        _ answer: RuleSuggestion,
        groundedIn description: String,
        kinds: KindVocabulary?
    ) throws -> RuleSuggestion {
        let suggestion = answer.grounded(in: description, kinds: kinds)
        guard suggestion.hasAnyCondition || !suggestion.destination.isEmpty else {
            throw RuleSuggestionError.notUnderstood
        }
        return suggestion
    }

    /// The part of a description worth prompting with, or `nil` when there is
    /// nothing in it to read.
    static func promptText(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(usefulDescriptionLength))
    }

    /// Naming the empty value is what makes the fields get filled: the model
    /// treats "leave it out" as licence to leave out everything hard.
    private static let instructions = """
    You turn a person's description of how they want files organised into a \
    filing rule.

    Capture every constraint the description states: a kind of file, a word that \
    appears in the name, specific file types, an age, a size, an image's width \
    or height in pixels. A resolution written as 800x600 is 800 wide and 600 \
    high: "smaller than 800x600" is narrower than 800 and shorter than 600, \
    "larger than 800x600" is wider than 800 and taller than 600. The limits \
    are strict, so "at least 1920 wide" is wider than 1919 and "at most 800 \
    wide" is narrower than 801. Use the empty \
    value — empty text, an empty list, or 0 — for anything the description does \
    not mention. The destination is a folder name, never a path that goes \
    outside the folder being tidied.
    """
}

/// The shape the model is constrained to.
///
/// Every field is non-optional with a documented "not mentioned" value. Asked
/// for optionals, the model simply skipped them — "invoices older than a month"
/// came back with neither the word nor the age. With sentinels it fills them in.
@Generable
private struct DraftRule {
    // Ordered kind-first deliberately. Generation is sequential, and moving the
    // kind after the specifics — on the theory it would then be better informed —
    // made every field worse: the age rule became "text", and the size rule
    // picked up both a kind and a name fragment it had no business having.
    @Guide(
        description: "Kind of file, or empty if the description does not say",
        .anyOf(FoundationModelsRuleSuggester.offeredKinds + [""])
    )
    var fileKind: String

    @Guide(description: "A word that must appear in the file name, or empty if not mentioned")
    var nameContains: String

    @Guide(description: "File extensions without dots, or empty if not mentioned")
    var fileExtensions: [String]

    @Guide(
        description: "Minimum age in days, or 0 if the description does not mention age",
        .range(0 ... 3650)
    )
    var olderThanDays: Int

    @Guide(
        description: "Minimum size in megabytes, or 0 if the description does not mention size",
        .range(0 ... 1_000_000)
    )
    var largerThanMegabytes: Int

    // Four limits rather than one "resolution": a person says "narrower than
    // 800" as often as "smaller than 800x600", and each side is its own clause.
    @Guide(
        description: "Images must be narrower than this many pixels wide, or 0 if no maximum width is mentioned",
        .range(0 ... 100_000)
    )
    var narrowerThanPixels: Int

    @Guide(
        description: "Images must be wider than this many pixels, or 0 if no minimum width is mentioned",
        .range(0 ... 100_000)
    )
    var widerThanPixels: Int

    @Guide(
        description: "Images must be shorter than this many pixels high, or 0 if no maximum height is mentioned",
        .range(0 ... 100_000)
    )
    var shorterThanPixels: Int

    @Guide(
        description: "Images must be taller than this many pixels, or 0 if no minimum height is mentioned",
        .range(0 ... 100_000)
    )
    var tallerThanPixels: Int

    @Guide(description: "The destination folder name")
    var destination: String

    var asSuggestion: RuleSuggestion {
        RuleSuggestion(
            fileKind: FoundationModelsRuleSuggester.offeredKinds.contains(fileKind)
                ? fileKind
                : nil,
            nameContains: nameContains,
            fileExtensions: fileExtensions,
            olderThanDays: olderThanDays > 0 ? olderThanDays : nil,
            largerThanMegabytes: largerThanMegabytes > 0 ? largerThanMegabytes : nil,
            narrowerThanPixels: narrowerThanPixels > 0 ? narrowerThanPixels : nil,
            widerThanPixels: widerThanPixels > 0 ? widerThanPixels : nil,
            shorterThanPixels: shorterThanPixels > 0 ? shorterThanPixels : nil,
            tallerThanPixels: tallerThanPixels > 0 ? tallerThanPixels : nil,
            destination: destination.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
