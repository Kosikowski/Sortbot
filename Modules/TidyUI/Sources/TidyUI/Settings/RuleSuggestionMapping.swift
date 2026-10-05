internal import Foundation
internal import TidyApplication
internal import UniformTypeIdentifiers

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

    /// Whether every file with one of these extensions is of this kind.
    ///
    /// Every clause must hold, so a kind beside extensions its files are not —
    /// "woff" fonts, which macOS does not call fonts; "html", which it does
    /// not call code — makes a rule that matches nothing. The extensions were
    /// named and the kind inferred, so it is the kind that goes.
    static func kind(_ kind: RuleFileKind, covers extensions: [String]) -> Bool {
        guard let kindType = UTType(kind.typeIdentifier) else { return false }
        return extensions.allSatisfy { ext in
            // As a bundle as well as a file: ".app" is an application only as
            // the bundle it always is on disk.
            [UTType(filenameExtension: ext), UTType(filenameExtension: ext, conformingTo: .package)]
                .contains { $0?.conforms(to: kindType) == true }
        }
    }

    var conditionDrafts: [RuleConditionDraft] {
        var drafts: [RuleConditionDraft] = []

        if let fileKind, let kind = Self.editorKind(for: fileKind),
           Self.kind(kind, covers: fileExtensions) {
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
        if let narrowerThanPixels {
            drafts.append(RuleConditionDraft(kind: .narrowerThan, number: narrowerThanPixels))
        }
        if let widerThanPixels {
            drafts.append(RuleConditionDraft(kind: .widerThan, number: widerThanPixels))
        }
        if let shorterThanPixels {
            drafts.append(RuleConditionDraft(kind: .shorterThan, number: shorterThanPixels))
        }
        if let tallerThanPixels {
            drafts.append(RuleConditionDraft(kind: .tallerThan, number: tallerThanPixels))
        }

        return drafts
    }
}
