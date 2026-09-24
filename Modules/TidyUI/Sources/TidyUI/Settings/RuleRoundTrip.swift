internal import Foundation
internal import TidyDomain

/// Turns a saved rule back into the clauses that built it — and refuses when it
/// cannot do so exactly.
///
/// The rule algebra is wider than the sentence builder: `.any`, `.not`, nesting,
/// globs, `isPackage`, any uniform type outside the six `RuleFileKind` offers, a
/// byte count that is not a whole number of megabytes. A decomposition that
/// quietly approximated any of those would let a person open a rule to change
/// its folder and silently change what it matches.
///
/// So the decomposition below is *not* the guarantee. `editableDrafts(for:)` is:
/// it compiles the drafts back and demands the very same rule. A decomposition
/// that ever approximates simply fails that check, and the rule is left
/// uneditable rather than quietly rewritten. That is what makes this safe to
/// extend later — a new clause that gets its decomposition subtly wrong costs a
/// missing Edit button, never a changed rule.
enum RuleRoundTrip {
    /// Bytes in a megabyte, as the editor's number field means it.
    static let bytesPerMegabyte: Int64 = 1_048_576

    /// The clauses that reproduce this rule exactly, or `nil` when the editor
    /// cannot hold it.
    ///
    /// Everything a rule carries has to survive, not only its condition: a
    /// renaming style the picker has no tag for would come back as the first
    /// one, and a dated destination has no control at all and would come back
    /// `.fixed`.
    static func editableDrafts(for rule: TidyRule) -> [RuleConditionDraft]? {
        // A built-in's conditions are fixed by design — it can be switched off,
        // renamed and pointed elsewhere, never rewritten.
        guard !rule.isBuiltIn else { return nil }

        guard let drafts = drafts(for: rule.condition),
              condition(from: drafts) == rule.condition,
              RuleEditorViewModel.offeredRenameStyles.contains(rule.renameStyle),
              isOffered(rule.destinationStyle),
              // `save()` sanitises the destination, so one stored in another
              // form would be rewritten by the act of saving.
              RelativePath.sanitisedDirectory(rule.destinationSubpath) == rule.destinationSubpath
        else { return nil }

        return drafts
    }

    /// Whether the destination picker has a choice for this style. Every date
    /// field and granularity is offered today; asked rather than assumed, so
    /// narrowing the picker later cannot open a rule it would then rewrite.
    private static func isOffered(_ style: DestinationStyle) -> Bool {
        guard case let .dated(field, granularity) = style else { return true }
        return RuleEditorViewModel.offeredDateFields.contains(field)
            && RuleEditorViewModel.offeredGranularities.contains(granularity)
    }

    /// The condition a set of clauses builds, or `nil` when none of them is
    /// complete. The one place the editor's output shape is decided, so
    /// `save()` and the check above cannot disagree about it.
    static func condition(from drafts: [RuleConditionDraft]) -> FileCondition? {
        let usable = drafts.compactMap { $0.makeCondition() }
        guard !usable.isEmpty else { return nil }
        return usable.count == 1 ? usable[0] : .all(usable)
    }

    /// The clauses a condition decomposes into, or `nil` for a shape the editor
    /// has no clause for.
    private static func drafts(for condition: FileCondition) -> [RuleConditionDraft]? {
        // The editor produces a single clause or a flat `.all` of them, and
        // nothing else — so anything nested is out of reach.
        guard case let .all(conditions) = condition else {
            return draft(for: condition).map { [$0] }
        }

        var drafts: [RuleConditionDraft] = []
        for condition in conditions {
            guard let draft = draft(for: condition) else { return nil }
            drafts.append(draft)
        }
        // `.all([])` matches everything — the archive sweep's shape. Decomposed
        // it is no clauses at all, which the editor would show as its default
        // and save as a rule about images.
        return drafts.isEmpty ? nil : drafts
    }

    private static func draft(for condition: FileCondition) -> RuleConditionDraft? {
        switch condition {
        case let .conformsToType(identifier):
            guard let kind = RuleFileKind(typeIdentifier: identifier) else { return nil }
            return RuleConditionDraft(kind: .fileKind, fileKind: kind)

        case let .nameContains(text):
            return RuleConditionDraft(kind: .nameContains, text: text)

        case let .nameBeginsWith(text):
            return RuleConditionDraft(kind: .nameBeginsWith, text: text)

        case let .nameEndsWith(text):
            return RuleConditionDraft(kind: .nameEndsWith, text: text)

        case let .pathExtensionIn(extensions):
            // Sorted rather than left to however the set enumerates, so opening
            // one rule twice shows the same text both times. Order does not
            // affect the recompiled condition — a `Set` compares equal either
            // way — so the check above is unmoved by it.
            return RuleConditionDraft(
                kind: .fileExtension,
                text: extensions.sorted().joined(separator: ", ")
            )

        case let .olderThan(days, field):
            return RuleConditionDraft(kind: .olderThan, number: days, dateField: field)

        case let .newerThan(days, field):
            return RuleConditionDraft(kind: .newerThan, number: days, dateField: field)

        case let .largerThan(bytes):
            // Deliberately no divisibility guard. The number field means whole
            // megabytes, so a byte count that is not one comes back short — and
            // the equality check catches it, which is where that judgement
            // belongs.
            return RuleConditionDraft(kind: .largerThan, number: Int(bytes / bytesPerMegabyte))

        case let .smallerThan(bytes):
            return RuleConditionDraft(kind: .smallerThan, number: Int(bytes / bytesPerMegabyte))

        case let .hasTag(tag):
            return RuleConditionDraft(kind: .hasTag, text: tag)

        case let .nameMatchesGlob(pattern):
            return RuleConditionDraft(kind: .nameMatches, text: pattern)

        // "Any of these patterns" is the one alternative the builder holds, as
        // one clause listing them. A pattern with a comma in it comes back as
        // two, and the equality check refuses the rule.
        case let .any(conditions):
            let patterns = conditions.compactMap { condition -> String? in
                guard case let .nameMatchesGlob(pattern) = condition else { return nil }
                return pattern
            }
            guard patterns.count == conditions.count, patterns.count > 1 else { return nil }
            return RuleConditionDraft(kind: .nameMatches, text: patterns.joined(separator: ", "))

        // No clause offers these, and approximating any of them would change
        // what the rule matches.
        case .isPackage, .all, .not:
            return nil
        }
    }
}

extension RuleFileKind {
    /// The kind that names this uniform type, or `nil` for one the editor does
    /// not offer — `public.source-code`, say, which a built-in category uses and
    /// the sentence builder has no word for.
    init?(typeIdentifier: String) {
        guard let match = Self.allCases.first(where: { $0.typeIdentifier == typeIdentifier })
        else { return nil }
        self = match
    }
}
