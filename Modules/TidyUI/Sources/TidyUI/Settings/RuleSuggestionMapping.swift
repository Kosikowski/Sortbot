internal import Foundation
internal import TidyApplication

/// Turns a suggested rule into the clauses the editor already knows how to show.
///
/// The suggestion never becomes a rule directly. It becomes the same draft the
/// user would have built by hand, in the same sentence, which they then read and
/// change before saving — the model fills the form in, it does not press save.
extension RuleSuggestion {
    /// The kind names the model is offered, mapped to the ones the editor shows.
    /// `nil` for a kind the editor has no clause for, which is dropped rather
    /// than approximated into the wrong one.
    static func editorKind(for suggested: String) -> RuleFileKind? {
        switch suggested {
        case "image": .image
        case "video": .movie
        case "audio": .audio
        case "pdf": .pdf
        case "text": .text
        case "archive": .archive
        case "font": .font
        case "code": .sourceCode
        case "script": .script
        case "app": .application
        default: nil
        }
    }

    var conditionDrafts: [RuleConditionDraft] {
        var drafts: [RuleConditionDraft] = []

        if let fileKind, let kind = Self.editorKind(for: fileKind) {
            drafts.append(RuleConditionDraft(kind: .fileKind, fileKind: kind))
        }
        if let nameContains, !nameContains.isEmpty {
            drafts.append(RuleConditionDraft(kind: .nameContains, text: nameContains))
        }
        if !fileExtensions.isEmpty {
            drafts.append(
                RuleConditionDraft(
                    kind: .fileExtension,
                    text: fileExtensions.joined(separator: ", ")
                )
            )
        }
        if let olderThanDays {
            drafts.append(RuleConditionDraft(kind: .olderThan, number: olderThanDays))
        }
        if let largerThanMegabytes {
            drafts.append(RuleConditionDraft(kind: .largerThan, number: largerThanMegabytes))
        }

        return drafts
    }
}
