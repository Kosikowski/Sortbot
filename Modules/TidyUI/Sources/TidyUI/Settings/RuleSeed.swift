internal import Foundation
public import TidyDomain

/// A rule's first draft, worked out from files the user picked in the plan.
///
/// What the files have in common, as the editor's own clauses: the kind all of
/// them are, the start their names share, the extensions and a tag they carry.
/// Enough to start from, and plainly only a start — the editor opens on it for
/// the person to check, narrow or widen before anything is saved. Nothing here
/// guesses a folder: where files go is the one thing the files cannot say.
public struct RuleSeed: Sendable {
    /// The clauses, all of which a file must fit. Empty when the files share
    /// nothing the editor has a clause for.
    public let drafts: [RuleConditionDraft]
    /// The files described in full, for the editor's "Describe it" field, so
    /// Apple Intelligence can be asked about them in one click — every
    /// extension and every name, since the model can only propose what it was
    /// shown, and a suggestion is checked against the text it came from.
    public let description: String
    /// Whether some of the files are already taken by another rule, so the new
    /// one has to be checked ahead of it to take them.
    public let checksFirst: Bool
    /// The files picked. A rule made from them has to go on taking every one,
    /// so Fill In may add to the clauses only what all of them fit.
    public let files: [FileCandidate]
    /// How many of them a rule of the folder's own already takes. Those rules
    /// are checked ahead of the main list, so only another of the folder's
    /// own, put first, can take those files from them.
    public let heldByFolderRules: Int

    public init(
        drafts: [RuleConditionDraft],
        description: String,
        checksFirst: Bool,
        files: [FileCandidate] = [],
        heldByFolderRules: Int = 0
    ) {
        self.drafts = drafts
        self.description = description
        self.checksFirst = checksFirst
        self.files = files
        self.heldByFolderRules = heldByFolderRules
    }

    /// The seed for these files. What the plan does with them is the caller's
    /// to say: whether any of them sits in a group of the plan, which is to
    /// say another rule already claims it, and how many a rule of the
    /// folder's own claims.
    public static func from(
        _ files: [FileCandidate],
        checksFirst: Bool,
        heldByFolderRules: Int = 0
    ) -> RuleSeed {
        RuleSeed(
            drafts: drafts(for: files),
            description: describe(files),
            checksFirst: checksFirst,
            files: files,
            heldByFolderRules: heldByFolderRules
        )
    }

    static func drafts(for files: [FileCandidate]) -> [RuleConditionDraft] {
        guard !files.isEmpty else { return [] }
        var drafts: [RuleConditionDraft] = []

        let kind = sharedKind(of: files)
        if let kind {
            drafts.append(RuleConditionDraft(kind: .fileKind, fileKind: kind))
        }
        if let prefix = sharedNameStart(of: files.map(\.baseName)) {
            drafts.append(RuleConditionDraft(kind: .nameBeginsWith, text: prefix))
        }
        // A kind already says what the files are; an extension list says it
        // again, narrower, and would leave out the next .jpeg among the .jpgs.
        if kind == nil, let extensions = sharedExtensions(of: files) {
            drafts.append(RuleConditionDraft(kind: .fileExtension, text: extensions.joined(separator: ", ")))
        }
        if let tag = sharedTag(of: files) {
            drafts.append(RuleConditionDraft(kind: .hasTag, text: tag))
        }
        return drafts
    }

    /// The narrowest kind every file is, looked for from the most specific
    /// down. "Text file" is left out: nearly every document and source file is
    /// one, so it would say almost nothing.
    static func sharedKind(of files: [FileCandidate]) -> RuleFileKind? {
        let mostSpecificFirst: [RuleFileKind] = [
            .pdf, .font, .application, .script, .sourceCode, .image, .movie, .audio, .archive
        ]
        return mostSpecificFirst.first { kind in
            files.allSatisfy { $0.type?.conforms(to: kind.typeIdentifier) ?? false }
        }
    }

    /// The start every name shares, cut before the first digit — "IMG_4404"
    /// and "IMG_4409" share "IMG_44", and the next photo is "IMG_5102" — and
    /// kept only if at least three letters or signs of it are left. One file's
    /// name is its own shared start, cut the same way: "Invoice-2026-03" gives
    /// "Invoice-".
    static func sharedNameStart(of names: [String]) -> String? {
        guard var shared = names.first else { return nil }
        for name in names.dropFirst() {
            shared = commonPrefix(shared, name)
        }
        if let digit = shared.firstIndex(where: \.isNumber) {
            shared = String(shared[..<digit])
        }
        let trimmed = shared.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3, trimmed.contains(where: \.isLetter) else { return nil }
        return trimmed
    }

    private static func commonPrefix(_ one: String, _ other: String) -> String {
        var result = ""
        for (left, right) in zip(one, other) {
            guard left.lowercased() == right.lowercased() else { break }
            result.append(left)
        }
        return result
    }

    /// Every extension among them, sorted. However many there are: the files
    /// were picked to be filed together, and their extensions are what they
    /// have in common when nothing else is. Capped once, at four, and a pick
    /// of six kinds of file opened on an empty rule.
    static func sharedExtensions(of files: [FileCandidate]) -> [String]? {
        let extensions = Set(files.map { $0.pathExtension.lowercased() }.filter { !$0.isEmpty })
        guard !extensions.isEmpty else { return nil }
        return extensions.sorted()
    }

    /// A Finder tag every file carries — the user's own grouping, and the
    /// strongest hint there is.
    static func sharedTag(of files: [FileCandidate]) -> String? {
        guard let first = files.first else { return nil }
        return first.tags.first { tag in
            files.allSatisfy { file in
                file.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
        }
    }

    /// What the model is asked about when the person clicks Fill In: the
    /// extensions first, then every name.
    ///
    /// Everything, and the extensions ahead of the names. Three names and "and
    /// 3 more" left the model three files to go on, and a suggestion is kept
    /// only as far as the text it was drafted from bears it out — so the
    /// extensions of the files it was never shown were always thrown away. The
    /// model reads a bounded amount; if the names run past it, the extensions
    /// are already in.
    static func describe(_ files: [FileCandidate]) -> String {
        let names = files.map { "“\($0.name)”" }.joined(separator: ", ")
        guard let extensions = sharedExtensions(of: files) else {
            return localised("Files named \(names)")
        }
        let listed = extensions.joined(separator: ", ")
        return localised("Files with the extensions \(listed), named \(names)")
    }
}
