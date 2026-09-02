public import Foundation
internal import FoundationModels

/// Turns a sentence into a draft rule using the on-device model.
///
/// Guided generation rather than parsing prose: the model is constrained to this
/// shape, so what comes back is either a usable draft or nothing — never text
/// that has to be interpreted. Nothing leaves the Mac.
public struct FoundationModelsRuleSuggester: RuleSuggesting {
    /// The kinds the editor offers, so a suggestion can always be shown in it.
    static let offeredKinds = ["image", "video", "audio", "pdf", "text", "archive"]

    private let locale: Locale

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public var availability: IntelligenceAvailability {
        let model = SystemLanguageModel.default

        switch model.availability {
        case .available:
            break
        case let .unavailable(reason):
            return switch reason {
            case .deviceNotEligible: .deviceNotEligible
            case .appleIntelligenceNotEnabled: .notEnabled
            case .modelNotReady: .modelNotReady
            @unknown default: .unknown
            }
        @unknown default:
            return .unknown
        }

        // Checked separately from availability: the model reports itself
        // available on a Mac set to an unsupported language, and prompting it
        // anyway produces answers its own guardrails were not built for.
        guard model.supportsLocale(locale) else {
            return .languageNotSupported(
                languageCode: locale.language.languageCode?.identifier ?? "this language"
            )
        }
        return .available
    }

    public func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
        let availability = availability
        guard availability.isAvailable else {
            throw RuleSuggestionError.unavailable(availability)
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RuleSuggestionError.notUnderstood }

        let session = LanguageModelSession(instructions: Self.instructions)
        let draft: DraftRule
        do {
            draft = try await session.respond(to: trimmed, generating: DraftRule.self).content
        } catch {
            throw RuleSuggestionError.notUnderstood
        }

        let suggestion = draft.asSuggestion
            .grounded(in: trimmed, kinds: KindVocabulary.forLanguage(locale))
        guard suggestion.hasAnyCondition else { throw RuleSuggestionError.notUnderstood }
        return suggestion
    }

    /// Naming the empty value is what makes the fields get filled: the model
    /// treats "leave it out" as licence to leave out everything hard.
    private static let instructions = """
    You turn a person's description of how they want files organised into a \
    filing rule.

    Capture every constraint the description states: a kind of file, a word that \
    appears in the name, specific file types, an age, a size. Use the empty \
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
            destination: destination.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
