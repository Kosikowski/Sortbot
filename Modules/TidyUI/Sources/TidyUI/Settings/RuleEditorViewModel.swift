public import Foundation
public import TidyApplication
public import Observation
public import TidyDomain

/// One clause of the sentence the user is building.
public struct RuleConditionDraft: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case fileKind
        case nameContains
        case nameBeginsWith
        case nameEndsWith
        case nameMatches
        case fileExtension
        case olderThan
        case newerThan
        case largerThan
        case smallerThan
        case narrowerThan
        case widerThan
        case shorterThan
        case tallerThan
        case hasTag

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .fileKind: localised("is a")
            case .nameContains: localised("whose name contains")
            case .nameBeginsWith: localised("whose name begins with")
            case .nameEndsWith: localised("whose name ends with")
            case .nameMatches: localised("whose name matches")
            case .fileExtension: localised("with extension")
            case .olderThan: localised("older than")
            case .newerThan: localised("newer than")
            case .largerThan: localised("larger than")
            case .smallerThan: localised("smaller than")
            case .narrowerThan: localised("narrower than")
            case .widerThan: localised("wider than")
            case .shorterThan: localised("shorter than")
            case .tallerThan: localised("taller than")
            case .hasTag: localised("tagged")
            }
        }

        var usesText: Bool {
            switch self {
            case .nameContains, .nameBeginsWith, .nameEndsWith, .nameMatches, .fileExtension, .hasTag:
                true
            default: false
            }
        }

        /// What the text field shows before anything is typed, where the clause
        /// has one — a pattern needs its wildcards shown, not described.
        var textPlaceholder: String {
            switch self {
            case .nameMatches: localised("e.g. IMG_*, DSC_????")
            case .fileExtension: localised("e.g. pdf, docx")
            default: localised("value")
            }
        }

        var usesNumber: Bool {
            switch self {
            case .olderThan, .newerThan, .largerThan, .smallerThan: true
            case .narrowerThan, .widerThan, .shorterThan, .tallerThan: true
            default: false
            }
        }

        /// Whether the clause measures an image in pixels.
        var usesPixels: Bool {
            switch self {
            case .narrowerThan, .widerThan, .shorterThan, .tallerThan: true
            default: false
            }
        }

        /// The number a clause starts at when it is chosen. Thirty days or
        /// megabytes is a sensible start; thirty pixels is no image anyone
        /// means, so a width starts at 800 and a height at 600 — the sizes in
        /// "smaller than 800×600".
        var startingNumber: Int {
            switch self {
            case .narrowerThan, .widerThan: 800
            case .shorterThan, .tallerThan: 600
            default: RuleConditionDraft.defaultNumber
            }
        }

        var usesFileKind: Bool {
            self == .fileKind
        }

        /// Whether the clause reads a date, and so needs the user to say which
        /// one. Spec 03 §4.7 asks for created, modified and added; the draft
        /// carried the field from the start and no control ever set it, so every
        /// rule silently measured "modified".
        var usesDateField: Bool {
            self == .olderThan || self == .newerThan
        }

        /// The unit shown after the number, when there is one.
        var unitLabel: String? {
            switch self {
            case .olderThan, .newerThan: localised("days")
            case .largerThan, .smallerThan: localised("MB")
            case .narrowerThan, .widerThan, .shorterThan, .tallerThan: localised("px")
            default: nil
            }
        }
    }

    /// What a clause's number starts at: thirty days, or thirty megabytes.
    public static let defaultNumber = 30

    public let id: UUID
    public var kind: Kind
    public var text: String
    public var number: Int
    public var fileKind: RuleFileKind
    public var dateField: DateField

    public init(
        id: UUID = UUID(),
        kind: Kind = .fileKind,
        text: String = "",
        number: Int = RuleConditionDraft.defaultNumber,
        fileKind: RuleFileKind = .image,
        dateField: DateField = .modified
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.number = number
        self.fileKind = fileKind
        self.dateField = dateField
    }

    /// `nil` when the clause is incomplete — an empty "name contains" would
    /// otherwise match every file in the folder.
    func makeCondition() -> FileCondition? {
        switch kind {
        case .fileKind:
            return .conformsToType(fileKind.typeIdentifier)
        case .nameContains:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .nameContains(trimmed)
        case .nameBeginsWith:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .nameBeginsWith(trimmed)
        case .nameEndsWith:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .nameEndsWith(trimmed)
        case .nameMatches:
            // Several patterns are any one of them, which is what a comma in a
            // list of names says. Split on commas alone: a space is part of a
            // pattern, as in "Screen Shot*".
            let patterns = text.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map(FileCondition.nameMatchesGlob)
            switch patterns.count {
            case 0: return nil
            case 1: return patterns[0]
            default: return .any(patterns)
            }
        case .fileExtension:
            // ".pdf, .docx" is the natural way to type these, but a candidate's
            // extension never carries the dot — keeping it would build a rule
            // that silently matches nothing.
            let extensions = Set(
                text.split(whereSeparator: { $0 == "," || $0 == " " })
                    .map {
                        $0.trimmingCharacters(in: .whitespaces)
                            .lowercased()
                            .drop { $0 == "." }
                    }
                    .map(String.init)
                    .filter { !$0.isEmpty }
            )
            return extensions.isEmpty ? nil : .pathExtensionIn(extensions)
        case .olderThan:
            return number > 0 ? .olderThan(days: number, field: dateField) : nil
        case .newerThan:
            return number > 0 ? .newerThan(days: number, field: dateField) : nil
        case .largerThan:
            return Self.bytes(megabytes: number).map { .largerThan(bytes: $0) }
        case .smallerThan:
            return Self.bytes(megabytes: number).map { .smallerThan(bytes: $0) }
        // Zero is refused like any other number here that is not a size: no
        // image is narrower than nothing, and "wider than 0" is every image —
        // a rule that would claim them all.
        case .narrowerThan:
            return number > 0 ? .narrowerThan(pixels: number) : nil
        case .widerThan:
            return number > 0 ? .widerThan(pixels: number) : nil
        case .shorterThan:
            return number > 0 ? .shorterThan(pixels: number) : nil
        case .tallerThan:
            return number > 0 ? .tallerThan(pixels: number) : nil
        case .hasTag:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .hasTag(trimmed)
        }
    }

    /// The whole number typed into a clause's field, or `nil` for text that is
    /// not one.
    ///
    /// Read on every keystroke, so the clause and the sentence above it say
    /// what the field shows from the first digit. Thousands may be grouped
    /// with spaces or as the locale groups them — "1,000", or "1 000" in
    /// Polish — but only in threes: "1,5" and "1.5" are not whole numbers of
    /// days, and reading either as 15 would be worse than reading nothing.
    static func number(from text: String, locale: Locale = .current) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let plain = Int(trimmed) { return plain }

        let separators = Set(locale.groupingSeparator ?? "").union([" ", "\u{00A0}", "\u{202F}"])
        let groups = trimmed.split(omittingEmptySubsequences: false, whereSeparator: separators.contains)
        guard groups.count > 1,
              (1 ... 3).contains(groups[0].count),
              groups.dropFirst().allSatisfy({ $0.count == 3 })
        else { return nil }
        return Int(groups.joined())
    }

    /// A size in bytes, or `nil` for one that is not positive or does not fit.
    /// The field takes whatever is typed, and this runs on every keystroke: an
    /// unchecked multiply trapped, and took the app down, at thirteen digits.
    private static func bytes(megabytes: Int) -> Int64? {
        guard megabytes > 0 else { return nil }
        let (bytes, overflowed) = Int64(megabytes).multipliedReportingOverflow(by: 1_048_576)
        return overflowed ? nil : bytes
    }
}

/// The file kinds offered in the sentence builder, in the vocabulary people use
/// rather than uniform type identifiers.
public enum RuleFileKind: String, CaseIterable, Sendable, Identifiable {
    case image
    case movie
    case audio
    case pdf
    case text
    case archive
    case font
    case sourceCode
    case script
    case application

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .image: localised("image")
        case .movie: localised("video")
        case .audio: localised("audio file")
        case .pdf: localised("PDF")
        case .text: localised("text file")
        case .archive: localised("archive")
        case .font: localised("font")
        case .sourceCode: localised("source code file")
        case .script: localised("script")
        case .application: localised("app")
        }
    }

    /// Written out rather than made by adding an "s". Polish does not pluralise
    /// that way — "obraz" becomes "obrazy" — so a sentence built from label + "s"
    /// is readable only in English.
    public var pluralLabel: String {
        switch self {
        case .image: localised("images")
        case .movie: localised("videos")
        case .audio: localised("audio files")
        case .pdf: localised("PDFs")
        case .text: localised("text files")
        case .archive: localised("archives")
        case .font: localised("fonts")
        case .sourceCode: localised("source code files")
        case .script: localised("scripts")
        case .application: localised("apps")
        }
    }

    var typeIdentifier: String {
        switch self {
        case .image: "public.image"
        case .movie: "public.movie"
        case .audio: "public.audio"
        case .pdf: "com.adobe.pdf"
        case .text: "public.text"
        case .archive: "public.archive"
        case .font: "public.font"
        case .sourceCode: "public.source-code"
        case .script: "public.shell-script"
        case .application: "com.apple.application-bundle"
        }
    }
}

@MainActor
@Observable
public final class RuleEditorViewModel: Identifiable {
    public let id = UUID()
    public var name: String = ""
    public var destination: String = ""
    /// Renaming is off unless asked for: a file's name is the user's, and
    /// changing it is a bigger liberty than moving it.
    public var renameStyle: RenameStyle = .keepOriginal
    /// Straight into the destination, or into a subfolder per day, month or
    /// year beneath it.
    public var destinationStyle: DestinationStyle = .fixed
    /// A new rule starts with one clause that matches nothing until it is
    /// filled in. A clause already set to "is an image" had the heading read
    /// "Move images to …" for a rule nobody had written yet.
    public private(set) var conditions: [RuleConditionDraft] = [RuleEditorViewModel.blankClause()]
    /// Whether a file has to fit every condition, or any one of them. "Any"
    /// is what a kind needs that is both a type and a list of extensions —
    /// a font is anything macOS calls a font, or a .woff it does not.
    public var matchesAny = false
    public private(set) var validationMessage: String?

    /// What the user typed in their own words, before it became clauses.
    public var spokenDescription: String = ""
    public private(set) var isSuggesting = false
    /// Shown under the description field — why nothing happened, or why the
    /// feature is not on offer here.
    public private(set) var suggestionMessage: String?

    /// Which folders the rule applies to (spec 03 §5.3): every one, or the
    /// ones ticked. One rule, assigned — never a copy per folder, which would
    /// drift from the others the first time one was edited.
    public var scope: RuleScope

    /// The folders a scope can name: every folder the app remembers.
    public let folders: [FolderSummary]

    /// Whether there is any folder to narrow the rule to. With none remembered
    /// there is nothing to tick, and a choice that cannot be made is not shown.
    public var canChooseScope: Bool { !folders.isEmpty || folderID != nil }

    /// Every folder, or only the ones ticked — the choice the picker shows.
    ///
    /// Narrowing starts from the folder the editor was opened in, when there is
    /// one, and otherwise from every folder: ticking boxes down from "all of
    /// them" changes nothing until a box is unticked, so the switch alone
    /// never quietly takes a rule away from a folder.
    public var appliesToEveryFolder: Bool {
        get { scope == .allFolders }
        set {
            guard newValue != appliesToEveryFolder else { return }
            if newValue {
                scope = .allFolders
            } else if let folderID {
                scope = .folders([folderID])
            } else {
                scope = .folders(Set(folders.map(\.id)))
            }
        }
    }

    public func isChosen(_ folder: FolderID) -> Bool {
        scope.includes(folder)
    }

    /// Ticks or unticks one folder. Only meaningful while the rule is narrowed
    /// to chosen folders; for every folder there is nothing to tick.
    public func setChosen(_ chosen: Bool, folder: FolderID) {
        guard case let .folders(current) = scope else { return }
        scope = .folders(chosen ? current.union([folder]) : current.subtracting([folder]))
    }

    private let store: any SettingsStoring
    private let suggester: (any RuleSuggesting)?
    private let onSaved: @MainActor () async -> Void
    /// The folder this editor was opened in, when it was opened in one: a new
    /// rule starts out given to it alone. Which folders the rule ends up on is
    /// `scope`'s business, not this one's.
    private let folderID: FolderID?
    /// That folder's name, for when it is not among `folders` — a snapshot
    /// read before it was remembered.
    public let folderName: String?
    /// Folders other rules already file into, offered as the destination is
    /// typed so several rules can share one without retyping it.
    public let knownFolders: [String]

    /// The other rules in the list this one sits in.
    private let neighbours: [TidyRule]

    /// The rules that file into the folder this rule is being moved away from.
    ///
    /// Several rules pointed at one folder were most likely pointed there to
    /// go together, so moving one is the moment to ask about the rest. Empty
    /// when nothing is moving, or nothing else was there. Compared without
    /// regard to case, like the volume: "pdfs" and "PDFs" are one folder.
    public var rulesLeftBehind: [TidyRule] {
        guard let editing,
              let target = Self.sanitisedDestination(
                  destination.trimmingCharacters(in: .whitespacesAndNewlines)
              ),
              target.compare(editing.destinationSubpath, options: .caseInsensitive) != .orderedSame
        else { return [] }
        return neighbours.filter {
            $0.destinationSubpath.compare(editing.destinationSubpath, options: .caseInsensitive)
                == .orderedSame
        }
    }

    /// Saves, then points the rules left behind at the new folder too — each
    /// keeping everything else about it, and its place in the list.
    ///
    /// The rule being edited is saved first and stays saved whatever happens
    /// to the others, so a failure part-way says exactly that and reloads the
    /// list, rather than claiming the rule itself was not saved.
    public func saveTakingAlong(_ rules: [TidyRule]) async -> Bool {
        guard await save() else { return false }
        guard let target = Self.sanitisedDestination(
            destination.trimmingCharacters(in: .whitespacesAndNewlines)
        ) else { return true }
        for var rule in rules {
            // A name that was only ever the folder echoed back follows it.
            if Self.nameFollowsFolder(rule) { rule.name = target }
            rule.destinationSubpath = target
            do {
                try await store.updateCustomRule(rule)
            } catch {
                validationMessage = localised(
                    "This rule was saved, but not every other rule could be moved: \(FailureMessage.text(for: error))"
                )
                await onSaved()
                return false
            }
        }
        await onSaved()
        return true
    }

    /// Whether a rule's name is only its folder echoed back, and so should
    /// follow the folder when that changes.
    ///
    /// Never for the kinds the list shipped with. In English "Images" files
    /// into Images by design, not by default, and moving its folder must not
    /// rename it to "Media/Pictures" — while in Polish, where "Obrazy" files
    /// into Images, it never would. One rule for both languages.
    static func nameFollowsFolder(_ rule: TidyRule) -> Bool {
        rule.name == rule.destinationSubpath
            && !rule.id.rawValue.hasPrefix(KindRules.idPrefix)
    }

    /// The folders rules file into, once each and in the order the Finder would
    /// list them — "pdfs" and "PDFs" are one folder on the volume, so one
    /// suggestion.
    public nonisolated static func knownFolders(in folders: [String]) -> [String] {
        var seen: Set<String> = []
        return folders
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The known folders that fit what has been typed so far.
    public var folderSuggestions: [String] {
        let typed = destination.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return knownFolders }
        return knownFolders.filter {
            $0.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                && $0.compare(typed, options: .caseInsensitive) != .orderedSame
        }
    }
    /// The rule this editor was opened on, when it was opened on one.
    ///
    /// Kept whole rather than as its id: saving has to put back everything the
    /// sentence builder does not show — whether the rule is switched on, and
    /// where it sits in the order, which is its priority.
    private let editing: TidyRule?

    public init(
        store: any SettingsStoring,
        suggester: (any RuleSuggesting)? = nil,
        folderID: FolderID? = nil,
        folderName: String? = nil,
        folders: [FolderSummary] = [],
        knownFolders: [String] = [],
        onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        self.store = store
        self.suggester = suggester
        self.folderID = folderID
        self.folderName = folderName
        self.folders = folders
        self.knownFolders = knownFolders
        self.neighbours = []
        self.onSaved = onSaved
        self.editing = nil
        // Opened from a folder, so a new rule starts given to it alone — which
        // is what the person asked for by opening it there.
        self.scope = folderID.map { .folders([$0]) } ?? .allFolders
    }

    /// Opens the editor on a new rule drafted from files picked in the plan —
    /// their shared clauses filled in, and their names put in "Describe it" so
    /// Apple Intelligence can be asked in one click.
    public convenience init(
        seed: RuleSeed,
        store: any SettingsStoring,
        suggester: (any RuleSuggesting)? = nil,
        folderID: FolderID?,
        folderName: String?,
        folders: [FolderSummary] = [],
        knownFolders: [String] = [],
        onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        self.init(
            store: store,
            suggester: suggester,
            folderID: folderID,
            folderName: folderName,
            folders: folders,
            knownFolders: knownFolders,
            onSaved: onSaved
        )
        if !seed.drafts.isEmpty {
            conditions = seed.drafts
            seedDrafts = seed.drafts
        }
        seedFiles = seed.files
        spokenDescription = seed.description
        checksFirst = seed.checksFirst
    }

    /// The clauses the editor was opened on from picked files, for Fill In to
    /// add to rather than replace while they stand as they were.
    private var seedDrafts: [RuleConditionDraft]?
    /// The files those clauses were drawn from.
    private var seedFiles: [FileCandidate] = []

    /// A suggestion's clauses laid over the seed's, so that every picked file
    /// still fits the rule: every clause must hold, so one a single file fails
    /// would leave that file out of the rule made for it.
    ///
    /// Extensions are joined into the seed's list, which only widens it. Any
    /// other kind of clause the seed lacks is added when every file fits it —
    /// except an extension list over a seeded file kind, which says the same
    /// thing narrower and would leave out the next .jpeg among the .jpgs. A
    /// clause the seed already has of that kind stays as it is.
    static func merging(
        _ suggested: [RuleConditionDraft],
        into seed: [RuleConditionDraft],
        keeping files: [FileCandidate],
        now: Date = Date()
    ) -> [RuleConditionDraft] {
        var merged = seed
        for draft in suggested {
            if draft.kind == .fileExtension,
               let index = merged.firstIndex(where: { $0.kind == .fileExtension }) {
                let listed = { (text: String) in
                    text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                }
                let existing = listed(merged[index].text)
                let added = listed(draft.text).filter { !$0.isEmpty && !existing.contains($0) }
                merged[index].text = (existing + added).joined(separator: ", ")
                continue
            }
            let isNew = !merged.contains { $0.kind == draft.kind }
            let restatesKind = draft.kind == .fileExtension && merged.contains { $0.kind == .fileKind }
            guard isNew, !restatesKind, let condition = draft.makeCondition(),
                  files.allSatisfy({ condition.evaluate($0, now: now) })
            else { continue }
            merged.append(draft)
        }
        return merged
    }

    /// Whether a new rule goes to the top of the list rather than the end:
    /// made from files another rule already takes, it has to be checked ahead
    /// of that rule to take them. At the end, it would change nothing.
    public private(set) var checksFirst = false

    /// Where a new rule goes in the list.
    ///
    /// A rule given to particular folders goes first, whatever it was made
    /// from: it was written to change what happens in those folders, and at
    /// the end of the list the sixteen kinds would claim its files before it
    /// was ever asked — a rule that did nothing, with nothing to say why.
    var placement: RulePlacement {
        checksFirst || scope != .allFolders ? .first : .last
    }

    /// Opens the editor on a rule that already exists.
    ///
    /// Fails when the sentence builder cannot hold the rule exactly — see
    /// `RuleRoundTrip.editableDrafts(for:)`. Failable rather than lenient on
    /// purpose: an editor that cannot represent a rule cannot write it back
    /// unchanged, and there is no way to construct one that would try.
    public init?(
        editing rule: TidyRule,
        store: any SettingsStoring,
        suggester: (any RuleSuggesting)? = nil,
        folderID: FolderID? = nil,
        folderName: String? = nil,
        folders: [FolderSummary] = [],
        knownFolders: [String] = [],
        neighbours: [TidyRule] = [],
        onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        guard let form = RuleRoundTrip.editableForm(for: rule) else { return nil }

        self.store = store
        self.suggester = suggester
        self.folderID = folderID
        self.folderName = folderName
        self.folders = folders
        self.knownFolders = knownFolders
        self.neighbours = neighbours.filter { $0.id != rule.id }
        self.onSaved = onSaved
        self.editing = rule
        // The rule's own, wherever the editor was opened: a rule given to three
        // folders and edited from one of them is still the rule for all three.
        self.scope = rule.scope

        self.conditions = form.drafts
        self.matchesAny = form.matchesAny
        self.destination = rule.destinationSubpath
        self.renameStyle = rule.renameStyle
        self.destinationStyle = rule.destinationStyle
        // Left blank when it is only the destination echoed back, so the field's
        // placeholder ("defaults to the folder name") stays true and the name
        // goes on following the destination if that is edited.
        self.name = Self.nameFollowsFolder(rule) ? "" : rule.name
    }

    /// Whether this editor is changing a rule rather than writing a new one.
    public var isEditing: Bool { editing != nil }

    /// Whether to offer the description field at all. Hidden rather than shown
    /// disabled: a control that never works is worse than one that was never
    /// there, and the clauses below it do the same job.
    public var canDescribeInWords: Bool {
        suggester?.availability.isAvailable ?? false
    }

    /// Why the description field is absent, when there is a reason worth giving.
    public var unavailableExplanation: String? {
        guard let suggester, !suggester.availability.isAvailable else { return nil }
        return suggester.availability.explanation
    }

    public var canSuggest: Bool {
        !isSuggesting && !spokenDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Fills the clauses in from the sentence, leaving them entirely editable.
    ///
    /// A suggestion replaces the draft rather than merging into it, so what the
    /// user reads back is the whole of what was understood — a merge would let
    /// a leftover clause masquerade as something the model proposed.
    ///
    /// The form stays open to edits while the model works, which takes
    /// seconds, and an answer that lands after the person has changed what it
    /// would replace is set aside rather than laid over the change. What they
    /// did since is the newer and the more deliberate of the two. Locking the
    /// form instead would hold it for as long as the model cares to take, only
    /// to fill it in with what may by then not be wanted.
    ///
    /// Started and owned here, so `cancelSuggestion()` can stop it when the
    /// sheet closes.
    public func requestSuggestion() {
        guard let suggester, canSuggest else { return }

        let asked = draftAsked
        isSuggesting = true
        suggestionMessage = nil
        suggesting = Task { [weak self] in
            let answer: Result<RuleSuggestion, any Error>
            do {
                answer = .success(try await suggester.suggestRule(describedBy: asked.spokenDescription))
            } catch {
                answer = .failure(error)
            }
            self?.receive(answer, askedOf: asked)
        }
    }

    /// Stops the suggestion being worked on, if there is one.
    ///
    /// For the sheet closing: the model need not go on working for an editor
    /// nobody can see, and whatever it would have said lands on nothing.
    public func cancelSuggestion() {
        suggesting?.cancel()
    }

    /// Asks for a suggestion, or joins the one already asked for, and returns
    /// once it has landed.
    public func suggestFromDescription() async {
        requestSuggestion()
        await suggestionSettled()
    }

    /// Returns once the suggestion asked for last has landed, or been set
    /// aside.
    func suggestionSettled() async {
        await suggesting?.value
    }

    /// The suggestion being worked on, or the last one.
    @ObservationIgnored private var suggesting: Task<Void, Never>?

    /// What a suggestion would replace, as it stood when the suggestion was
    /// asked for, and the words it was asked about. Only those: the renaming,
    /// the dated folders and the folders the rule applies to are left as they
    /// are by a suggestion, so changing them meanwhile takes nothing away.
    private struct DraftAsked: Equatable, Sendable {
        let conditions: [RuleConditionDraft]
        let matchesAny: Bool
        let destination: String
        let name: String
        let spokenDescription: String
    }

    private var draftAsked: DraftAsked {
        DraftAsked(
            conditions: conditions,
            matchesAny: matchesAny,
            destination: destination,
            name: name,
            spokenDescription: spokenDescription
        )
    }

    private func receive(_ answer: Result<RuleSuggestion, any Error>, askedOf asked: DraftAsked) {
        isSuggesting = false
        // The sheet closed while the model worked: there is no one to show an
        // answer to, and no message either.
        guard !Task.isCancelled else { return }

        switch answer {
        case let .success(suggestion):
            guard draftAsked == asked else {
                suggestionMessage = localised(
                    "You changed the rule while it was being filled in, so your changes were kept. Click Fill In to try the description again."
                )
                return
            }
            apply(suggestion)
        case let .failure(error):
            suggestionMessage = Self.message(for: error)
        }
    }

    /// What to say under the description when it did not become a draft, or
    /// `nil` when there is nothing to say.
    ///
    /// Each in the app's own words, and each giving the advice that fits:
    /// telling someone to reword a description that was simply too long, or
    /// one the model was too busy to read, sends them to fix what was not
    /// broken.
    static func message(for error: any Error) -> String? {
        // Stopped because the sheet closed: nobody is there to read a message.
        if error is CancellationError { return nil }
        guard let error = error as? RuleSuggestionError else { return notUnderstood }
        return switch error {
        case let .unavailable(availability):
            availability.explanation
        case .notUnderstood:
            notUnderstood
        case .tooLong:
            localised("That's more than Apple Intelligence can read at once. Try a shorter description.")
        case .declined:
            localised(
                "Apple Intelligence's safety checks stopped it answering that. Try naming only what to move and where."
            )
        case .unsupportedLanguage:
            localised(
                "Apple Intelligence can't read that language yet. Try another, or write the rule by hand below."
            )
        case .busy:
            localised("Apple Intelligence has too much to do just now. Try again in a moment.")
        }
    }

    private static var notUnderstood: String {
        localised("That didn't come through. Try naming what to move and where.")
    }

    func apply(_ suggestion: RuleSuggestion) {
        let drafts = suggestion.conditionDrafts
        let isUntouchedSeed = seedDrafts.map { conditions == $0 } ?? false
        // Picked files already have their clauses; a suggestion that brings
        // only a folder for them is still an answer.
        guard !drafts.isEmpty || (isUntouchedSeed && !suggestion.destination.isEmpty) else {
            suggestionMessage = Self.notUnderstood
            return
        }

        // The clauses are replaced, so what was known about the old ones goes.
        defer { numberIsPixels = numberIsPixels.filter { id, _ in conditions.contains { $0.id == id } } }

        // Opened on files picked in the plan and not changed since, the clauses
        // are exact about those files: the model adds to them, and does not get
        // to swap six extensions for the one it happened to name.
        var unmeasured = false
        if isUntouchedSeed, let seeded = seedDrafts {
            conditions = Self.merging(drafts, into: seeded, keeping: seedFiles)
            // A size clause is kept only if every picked file fits it, and a
            // file nobody has measured fits none — the plan was read without
            // sizes, since no rule asked for them. Left out in silence, it
            // looked as though the size had not been understood.
            // Only an image nobody measured is the reason: a PDF among the
            // picks has no size to measure, and an image that was measured and
            // did not fit is a different reason, which the clause's absence
            // already shows.
            unmeasured = drafts.contains { draft in
                draft.kind.usesPixels && !conditions.contains { $0.kind == draft.kind }
            } && seedFiles.contains { $0.pixelSize == nil && $0.type?.conforms(to: "public.image") == true }
        } else {
            conditions = drafts
        }
        // A description names one set of files and narrows it, so its clauses
        // all hold. A leftover "any of these" would turn "PDFs over 10 MB" into
        // every PDF and every file over 10 MB.
        matchesAny = false
        if let destination = Self.sanitisedDestination(suggestion.destination) {
            self.destination = destination
        }
        // Named from the description so the rule is findable later by what the
        // person called it, not by where it happens to put things.
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = suggestion.destination
        }
        suggestionMessage = unmeasured
            ? localised("The size in pixels was left out: the files you picked haven't been measured yet. Add it below if you want it.")
            : nil
    }

    /// Says plainly how far the rule reaches, so a rule for one folder is
    /// never mistaken for one for every folder — nor one for no folder for
    /// one that does something.
    public var scopeDescription: String {
        let names = ScopeWording.folderNames(in: scope, among: folders, fallback: fallbackFolder)
        switch scope {
        case .allFolders:
            return localised("Applies to every folder you tidy.")
        case .folders where names.isEmpty:
            return localised("Applies to no folder yet. Tick one for it to do anything.")
        case .folders where names.count == 1:
            let name = names[0]
            return localised("Applies to \(name) only.")
        case .folders:
            let listed = ScopeWording.list(names)
            return localised("Applies to \(listed).")
        }
    }

    /// Said when the rule being changed is one that more than one folder
    /// uses: the change reaches all of them, because it is one rule.
    public var sharedChangeNote: String? {
        guard isEditing else { return nil }
        switch scope {
        case .allFolders:
            return localised("Changes reach every folder this rule applies to.")
        case let .folders(chosen) where chosen.count > 1:
            return localised("Changes reach every folder this rule applies to.")
        case .folders:
            return nil
        }
    }

    /// The folder the editor was opened in, named, for a scope that mentions
    /// it before it is among `folders`.
    private var fallbackFolder: FolderSummary? {
        guard let folderID, let folderName, !folders.contains(where: { $0.id == folderID }) else {
            return nil
        }
        return FolderSummary(id: folderID, displayName: folderName, path: "", hasLostAccess: false)
    }

    /// The folders offered for ticking: every remembered one, and the folder
    /// the editor was opened in should the snapshot not have it yet.
    public var choosableFolders: [FolderSummary] {
        folders + [fallbackFolder].compactMap { $0 }
    }

    /// The sentence as it currently reads, so the user sees the rule they are
    /// building rather than a form they must imagine the effect of.
    ///
    /// Every clause must hold, so the sentence names one set of files and
    /// narrows it: the first kind is the noun, and each other clause qualifies
    /// it. Joining whole clauses — "PDFs, and files whose name contains…" —
    /// read as either one would do.
    public var sentence: String {
        // Until there is a rule to read back, the heading says what is missing
        // rather than inventing a sentence out of placeholders.
        let hasCondition = conditions.contains { $0.makeCondition() != nil }
        let hasFolder = !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch (hasCondition, hasFolder) {
        case (false, false):
            return localised("Choose which files to move, and where to")
        case (false, true):
            let folder = destination.trimmingCharacters(in: .whitespacesAndNewlines)
            return localised("Choose which files to move to \(folder)")
        default:
            break
        }
        return Self.sentence(
            conditions: conditions,
            matchesAny: matchesAny,
            destination: destination,
            renameStyle: renameStyle,
            destinationStyle: destinationStyle
        )
    }

    /// A saved rule read the way the editor would read it, or `nil` when the
    /// sentence builder cannot hold the rule — a sentence built from clauses
    /// that do not reproduce it would describe some other rule.
    static func sentence(for rule: TidyRule) -> String? {
        guard let form = RuleRoundTrip.editableForm(for: rule) else { return nil }
        return sentence(
            conditions: form.drafts,
            matchesAny: form.matchesAny,
            destination: rule.destinationSubpath,
            renameStyle: rule.renameStyle,
            destinationStyle: rule.destinationStyle
        )
    }

    private static func sentence(
        conditions: [RuleConditionDraft],
        matchesAny: Bool,
        destination: String,
        renameStyle: RenameStyle,
        destinationStyle: DestinationStyle
    ) -> String {
        let complete = conditions.filter { $0.makeCondition() != nil }
        let subject: String
        if matchesAny, complete.count > 1 {
            // Any one will do, so no clause is the noun: the sentence names
            // files, then lists the alternatives.
            let alternatives = complete
                .map { draft in
                    draft.kind == .fileKind
                        ? localised("that are \(draft.fileKind.pluralLabel)")
                        : qualifier(draft)
                }
                .joined(separator: localised(" or "))
            let files = localised("files")
            subject = localised("\(files) \(alternatives)")
        } else {
            let kind = complete.first { $0.kind == .fileKind }
            let noun = kind?.fileKind.pluralLabel ?? localised("files")
            let qualifiers = complete
                .filter { $0.id != kind?.id }
                .map(qualifier)
                .joined(separator: localised(" and "))
            subject = qualifiers.isEmpty ? noun : localised("\(noun) \(qualifiers)")
        }
        let target = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        var move = localised("Move \(subject) to \(target.isEmpty ? "…" : target)")
        if case .dated = destinationStyle {
            move = localised("\(move), \(describe(destinationStyle))")
        }
        guard renameStyle.isRenaming else { return move }
        return localised("\(move), renaming them \(describe(renameStyle))")
    }

    /// True while a save is on its way to the store. A new rule gets a fresh id
    /// on every save, so a second click before the sheet closes saved it twice.
    public private(set) var isSaving = false

    public var canSave: Bool {
        !isSaving
            && !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !conditions.compactMap { $0.makeCondition() }.isEmpty
    }

    /// A clause with nothing chosen: a name test waiting for its text.
    static func blankClause() -> RuleConditionDraft {
        RuleConditionDraft(kind: .nameContains)
    }

    public func addCondition() {
        conditions.append(Self.blankClause())
    }

    public func removeCondition(id: RuleConditionDraft.ID) {
        // Always leave one clause: a rule with no conditions would claim every file.
        guard conditions.count > 1 else { return }
        conditions.removeAll { $0.id == id }
        numberIsPixels[id] = nil
    }

    public func update(_ condition: RuleConditionDraft) {
        guard let index = conditions.firstIndex(where: { $0.id == condition.id }) else { return }
        var updated = condition
        // A clause whose kind alone was changed — the picker, which carries
        // the old number across — starts at a number for its new kind: into
        // pixels at a size rather than at thirty days or megabytes, and out of
        // pixels at thirty rather than at 800 days. Changed between widths and
        // heights, or between days and megabytes, it keeps what was typed. A
        // number given with the change is the one wanted, and is kept.
        //
        // Which it is is remembered past a clause with no number: "older than
        // 90 days", switched to "name contains" and back, is still 90 days —
        // the number it carried was always a number of days.
        let previous = conditions[index]
        // The unit the clause holds now, before this change — recorded here as
        // well as below, because a clause can arrive holding a number without
        // ever having been changed into it: one opened from a saved rule, a
        // seed, or Fill In.
        if previous.kind.usesNumber {
            numberIsPixels[previous.id] = previous.kind.usesPixels
        }
        if updated.kind.usesNumber {
            let isPixels = updated.kind.usesPixels
            let wasPixels = numberIsPixels[updated.id] ?? false
            if updated.kind != previous.kind, updated.number == previous.number, isPixels != wasPixels {
                updated.number = updated.kind.startingNumber
            }
            numberIsPixels[updated.id] = isPixels
        }
        conditions[index] = updated
    }

    /// For each clause, whether the number it last held was in pixels, so a
    /// detour through a clause with no number does not lose track.
    @ObservationIgnored private var numberIsPixels: [RuleConditionDraft.ID: Bool] = [:]

    public func save() async -> Bool {
        guard !isSaving else { return false }
        let destination = destination.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !destination.isEmpty else {
            validationMessage = localised("Choose a folder to move matching files into.")
            return false
        }
        guard let condition = RuleRoundTrip.condition(from: conditions, matchesAny: matchesAny) else {
            validationMessage = localised(
                "Add at least one condition, so the rule cannot match everything."
            )
            return false
        }

        guard let destination = Self.sanitisedDestination(destination) else {
            validationMessage = localised("A folder name can't step outside the folder being tidied.")
            return false
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = TidyRule(
            // An edited rule keeps its identity. A fresh id would move it to the
            // end of the list, and the order is what decides which of two rules
            // claims a file first.
            id: editing?.id ?? RuleID("custom.\(UUID().uuidString)"),
            name: trimmedName.isEmpty ? destination : trimmedName,
            destinationSubpath: destination,
            condition: condition,
            // Both carried through: neither is on this screen, and a rule that
            // switched itself on because it was edited would be the app making
            // a decision nobody asked for.
            isEnabled: editing?.isEnabled ?? true,
            // Never true in practice — `editableDrafts` refuses a built-in, so
            // no editor is ever opened on one — but named rather than assumed,
            // because the initialiser takes it and a rule is not the union of
            // the fields this screen happens to draw.
            isBuiltIn: editing?.isBuiltIn ?? false,
            renameStyle: renameStyle,
            destinationStyle: destinationStyle,
            scope: scope
        )

        isSaving = true
        defer { isSaving = false }
        do {
            try await write(rule)
            validationMessage = nil
            await onSaved()
            return true
        } catch {
            validationMessage = localised(
                "The rule could not be saved: \(FailureMessage.text(for: error))"
            )
            return false
        }
    }

    /// Writes the rule into the one list: added where `placement` says, or
    /// put back in its place when it already existed. Its scope travels with
    /// it, so there is nowhere else for it to go.
    private func write(_ rule: TidyRule) async throws {
        if editing == nil {
            try await store.addCustomRule(rule, at: placement)
        } else {
            try await store.updateCustomRule(rule)
        }
    }

    /// Rejects a destination that would climb out of the folder being tidied.
    /// The sandbox would refuse the move anyway, but the preview must not
    /// promise a destination the app cannot honour.
    static func sanitisedDestination(_ destination: String) -> String? {
        RelativePath.sanitisedDirectory(destination)
    }

    static func describe(_ style: RenameStyle) -> String {
        switch style {
        case .keepOriginal: localised("as they are")
        case .datePrefix: localised("with the date in front")
        case .sortableDate: localised("date first, tidied up")
        }
    }

    /// A dated destination in words, as it follows the folder in the sentence.
    /// Empty for a fixed one, which needs nothing said.
    static func describe(_ style: DestinationStyle) -> String {
        guard case let .dated(field, granularity) = style else { return "" }
        let date = describeAsDate(field)
        return switch granularity {
        case .day: localised("one folder per day (\(date))")
        case .month: localised("one folder per month (\(date))")
        case .year: localised("one folder per year (\(date))")
        }
    }

    /// The date a dated destination files by, named as a date on its own —
    /// "date created" — where `describe(_: DateField)` is the word that
    /// finishes a clause.
    static func describeAsDate(_ field: DateField) -> String {
        switch field {
        case .created: localised("date created")
        case .modified: localised("date modified")
        case .added: localised("date added")
        }
    }

    /// The ways of filing under the destination on offer: straight in, or a
    /// subfolder per day, month or year.
    public nonisolated static let offeredGranularities: [DateGranularity] = [.day, .month, .year]

    /// The renaming choices offered, in the order they read as increasingly
    /// opinionated.
    ///
    /// `nonisolated` because the round-trip check reads it, and whether a rule
    /// can be represented is a fact about the rule rather than about the main
    /// actor.
    public nonisolated static let offeredRenameStyles: [RenameStyle] = [
        .keepOriginal,
        .datePrefix(field: .created),
        .sortableDate(field: .created)
    ]

    /// The date fields a clause can measure, in the order they read.
    public nonisolated static let offeredDateFields: [DateField] = [.created, .modified, .added]

    /// The date a rule reads, in words. The enum's raw value is an identifier,
    /// not English, and putting it on screen leaks it into every language.
    public static func describe(_ field: DateField) -> String {
        switch field {
        case .created: localised("created")
        case .modified: localised("modified")
        case .added: localised("added")
        }
    }

    /// A clause as it narrows the sentence's noun: "whose name contains…",
    /// never "files whose name contains…".
    private static func qualifier(_ draft: RuleConditionDraft) -> String {
        switch draft.kind {
        case .fileKind:
            // Only a second kind lands here; the first is the noun.
            let label = draft.fileKind.pluralLabel
            return localised("that are also \(label)")
        case .nameContains:
            return localised("whose name contains “\(draft.text)”")
        case .nameBeginsWith:
            return localised("whose name begins with “\(draft.text)”")
        case .nameEndsWith:
            return localised("whose name ends with “\(draft.text)”")
        case .nameMatches:
            // A list can run to dozens — the screenshot names of every language
            // macOS speaks — and spelt out whole it buries where the files go.
            // The field keeps all of them; the sentence names two and counts the
            // rest.
            let patterns = draft.text.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard patterns.count > 3 else {
                return localised("whose name matches “\(draft.text)”")
            }
            let shown = patterns.prefix(2).joined(separator: ", ")
            let more = patterns.count - 2
            return localised("whose name matches “\(shown)” (and \(more) more)")
        case .fileExtension:
            // A kind like Code lists a score of extensions; the sentence names
            // a few and counts the rest, as it does for name patterns.
            let extensions = draft.text.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard extensions.count > 5 else {
                return localised("with extension \(draft.text)")
            }
            let shown = extensions.prefix(4).joined(separator: ", ")
            let more = extensions.count - 4
            return localised("with extension \(shown) (and \(more) more)")
        case .olderThan:
            return localised("\(describe(draft.dateField)) more than \(draft.number) days ago")
        case .newerThan:
            return localised("\(describe(draft.dateField)) in the last \(draft.number) days")
        case .largerThan:
            return localised("larger than \(draft.number) MB")
        case .smallerThan:
            return localised("smaller than \(draft.number) MB")
        case .narrowerThan:
            return localised("narrower than \(draft.number) px")
        case .widerThan:
            return localised("wider than \(draft.number) px")
        case .shorterThan:
            return localised("shorter than \(draft.number) px")
        case .tallerThan:
            return localised("taller than \(draft.number) px")
        case .hasTag:
            return localised("tagged “\(draft.text)”")
        }
    }
}
