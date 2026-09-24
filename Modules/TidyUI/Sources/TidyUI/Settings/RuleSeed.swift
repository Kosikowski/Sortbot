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
    /// The files named, for the editor's "Describe it" field, so Apple
    /// Intelligence can be asked about them in one click.
    public let description: String
    /// Whether some of the files are already taken by another rule, so the new
    /// one has to be checked ahead of it to take them.
    public let checksFirst: Bool

    public init(drafts: [RuleConditionDraft], description: String, checksFirst: Bool) {
        self.drafts = drafts
        self.description = description
        self.checksFirst = checksFirst
    }

    /// The seed for these files. `checksFirst` is the caller's to say: whether
    /// any of them sits in a group of the plan, which is to say another rule
    /// already claims it.
    public static func from(_ files: [FileCandidate], checksFirst: Bool) -> RuleSeed {
        RuleSeed(
            drafts: drafts(for: files),
            description: describe(files),
            checksFirst: checksFirst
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

    /// Up to four extensions between them, sorted — more than that is not a
    /// kind of file any more, it is a list of whatever was picked.
    static func sharedExtensions(of files: [FileCandidate]) -> [String]? {
        let extensions = Set(files.map { $0.pathExtension.lowercased() }.filter { !$0.isEmpty })
        guard (1 ... 4).contains(extensions.count) else { return nil }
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

    /// "Files like “a.pdf”, “b.pdf” and 3 more" — what the model is asked
    /// about when the person clicks Fill In.
    static func describe(_ files: [FileCandidate]) -> String {
        let names = files.prefix(3).map { "“\($0.name)”" }
        let more = files.count - 3
        guard more > 0 else {
            let shown = names.formatted(.list(type: .and))
            return localised("Files like \(shown)")
        }
        // Commas only, so "and" is said once, before the count.
        let shown = names.joined(separator: ", ")
        return localised("Files like \(shown) and \(more) more")
    }
}
