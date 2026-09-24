import Foundation
import Testing
import TidyDomain
@testable import TidyUI

private final class RuleStoreSpy: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    private(set) var addedRules: [TidyRule] = []
    var failsAdd = false

    func snapshot() async -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: addedRules,
            folders: [],
            loginItem: .off
        )
    }

    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        if failsAdd { throw Failure.scripted }
        lock.withLock { addedRules.place(rule, placement) }
    }

    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}

    var watchPolicies: [FolderID: WatchPolicy] = [:]
    var schedules: [FolderID: TidySchedule] = [:]

    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {
        if failsAdd { throw Failure.scripted }
        lock.withLock { schedules[id] = schedule }
    }

    func reminderHint() async -> String? { nil }

    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {
        lock.withLock { watchPolicies[id] = policy }
    }
    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    private(set) var deletedCustomRules: [RuleID] = []
    func deleteCustomRule(id: RuleID) async throws {
        lock.withLock {
            deletedCustomRules.append(id)
            addedRules.removeAll { $0.id == id }
        }
    }

    private(set) var updatedCustomRules: [TidyRule] = []
    func updateCustomRule(_ rule: TidyRule) async throws {
        if failsAdd { throw Failure.scripted }
        lock.withLock { updatedCustomRules.append(rule) }
    }

    private(set) var updatedFolderRules: [TidyRule] = []
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {
        if failsAdd { throw Failure.scripted }
        lock.withLock { updatedFolderRules.append(rule) }
    }
    func forgetFolder(id: FolderID) async throws {}
    private(set) var folderRules: [FolderID: [TidyRule]] = [:]
    func folderRules(for id: FolderID) async -> [TidyRule] { folderRules[id] ?? [] }
    func addFolderRule(_ rule: TidyRule, to id: FolderID, at placement: RulePlacement) async throws {
        if failsAdd { throw Failure.scripted }
        lock.withLock { folderRules[id, default: []].place(rule, placement) }
    }
    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {
        lock.withLock { folderRules[id]?.removeAll { $0.id == ruleID } }
    }
    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {}

    func folderRuleSettings(for id: FolderID) async -> [FolderRuleSetting] { [] }
    func setFolderRuleSetting(_ setting: RuleSetting, for id: FolderID) async throws {}
    func clearFolderRuleSetting(_ ruleID: RuleID, for id: FolderID) async throws {}
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { .off }


    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}
    func resetRulesToShipped() async throws {}

    func setDestinationInPlace() async throws {}

    func setDestinationFolder(at url: URL) async throws {}

    func setDestinationIsDated(_ isDated: Bool) async throws {}


    // MARK: Where one folder files
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
}

@MainActor
@Suite("RuleEditorViewModel")
struct RuleEditorViewModelTests {
    private func makeViewModel() -> (RuleEditorViewModel, RuleStoreSpy) {
        let store = RuleStoreSpy()
        return (RuleEditorViewModel(store: store), store)
    }

    private func condition(
        _ viewModel: RuleEditorViewModel,
        _ transform: (inout RuleConditionDraft) -> Void
    ) {
        guard var draft = viewModel.conditions.first else { return }
        transform(&draft)
        viewModel.update(draft)
    }

    // MARK: Building the sentence

    @Test("A new editor starts with one clause and cannot be saved yet")
    func startsIncomplete() {
        let (viewModel, _) = makeViewModel()

        #expect(viewModel.conditions.count == 1)
        #expect(!viewModel.canSave)
    }

    @Test("The sentence reads back the rule as it is built")
    func sentenceReadsBack() {
        let (viewModel, _) = makeViewModel()
        condition(viewModel) { $0.kind = .fileKind; $0.fileKind = .pdf }
        viewModel.destination = "Finance/Invoices"

        #expect(viewModel.sentence == "Move PDFs to Finance/Invoices")
    }

    @Test("Several clauses read as one sentence")
    func multiClauseSentence() {
        let (viewModel, _) = makeViewModel()
        condition(viewModel) { $0.kind = .nameContains; $0.text = "invoice" }
        viewModel.addCondition()
        var second = viewModel.conditions[1]
        second.kind = .olderThan
        second.number = 30
        second.dateField = .modified
        viewModel.update(second)
        viewModel.destination = "Finance"

        #expect(
            viewModel.sentence
                == "Move files whose name contains “invoice” and modified more than 30 days ago to Finance"
        )
    }

    /// Every clause must hold, so the sentence has to read that way. Joined as
    /// "PDFs, and files whose name contains…" it read as either would do.
    @Test("A kind is the noun the other clauses narrow, wherever it was added")
    func kindIsTheNoun() {
        let (viewModel, _) = makeViewModel()
        condition(viewModel) { $0.kind = .nameContains; $0.text = "invoice" }
        viewModel.addCondition()
        var second = viewModel.conditions[1]
        second.kind = .fileKind
        second.fileKind = .pdf
        viewModel.update(second)
        viewModel.destination = "Finance"

        #expect(viewModel.sentence == "Move PDFs whose name contains “invoice” to Finance")
    }

    @Test("One day is not \"1 days\"")
    func oneDayIsSingular() {
        let (viewModel, _) = makeViewModel()
        condition(viewModel) {
            $0.kind = .olderThan
            $0.number = 1
            $0.dateField = .added
        }
        viewModel.destination = "Old"

        #expect(viewModel.sentence == "Move files added more than 1 day ago to Old")
    }

    @Test("An unfinished destination shows as a placeholder, not an empty gap")
    func placeholderDestination() {
        let (viewModel, _) = makeViewModel()
        condition(viewModel) { $0.kind = .fileKind }
        #expect(viewModel.sentence.hasSuffix("to …"))
    }

    /// A new rule used to open on "Move images to …", a rule nobody had
    /// written: the first clause arrived already set to a kind.
    @Test("A new rule claims nothing until it is written")
    func newRuleIsBlank() {
        let (viewModel, _) = makeViewModel()

        #expect(viewModel.conditions.allSatisfy { $0.makeCondition() == nil })
        #expect(viewModel.sentence == "Choose which files to move, and where to")

        viewModel.destination = "Finance"
        #expect(viewModel.sentence == "Choose which files to move to Finance")
    }

    // MARK: Clause management

    @Test("Clauses can be added")
    func addCondition() {
        let (viewModel, _) = makeViewModel()

        viewModel.addCondition()

        #expect(viewModel.conditions.count == 2)
    }

    @Test("The last clause cannot be removed, so a rule can never match everything")
    func cannotRemoveLastCondition() {
        let (viewModel, _) = makeViewModel()

        viewModel.removeCondition(id: viewModel.conditions[0].id)

        #expect(viewModel.conditions.count == 1)
    }

    @Test("Extra clauses can be removed")
    func removeCondition() {
        let (viewModel, _) = makeViewModel()
        viewModel.addCondition()
        let removedID = viewModel.conditions[1].id

        viewModel.removeCondition(id: removedID)

        #expect(viewModel.conditions.count == 1)
        #expect(!viewModel.conditions.contains { $0.id == removedID })
    }

    // MARK: Validation

    @Test("A rule with no destination is refused with an explanation")
    func requiresDestination() async {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .fileKind }

        let saved = await viewModel.save()

        #expect(!saved)
        #expect(store.addedRules.isEmpty)
        #expect(viewModel.validationMessage?.contains("folder") == true)
    }

    @Test("An empty text clause does not count as a condition")
    func emptyTextClauseIsNotUsable() async {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .nameContains; $0.text = "   " }
        viewModel.destination = "Somewhere"

        #expect(!viewModel.canSave)
        let saved = await viewModel.save()

        #expect(!saved)
        #expect(store.addedRules.isEmpty)
        #expect(viewModel.validationMessage?.contains("at least one condition") == true)
    }

    @Test("A zero-day clause is not usable either")
    func zeroDaysIsNotUsable() async {
        let (viewModel, _) = makeViewModel()
        condition(viewModel) { $0.kind = .olderThan; $0.number = 0 }
        viewModel.destination = "Archive"

        #expect(!viewModel.canSave)
    }

    // MARK: Saving

    @Test("A saved rule carries the destination and a usable condition")
    func savesRule() async throws {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .fileKind; $0.fileKind = .pdf }
        viewModel.destination = "Finance/Invoices"
        viewModel.name = "Invoices"

        let saved = await viewModel.save()

        #expect(saved)
        let rule = try #require(store.addedRules.first)
        #expect(rule.name == "Invoices")
        #expect(rule.destinationSubpath == "Finance/Invoices")
        #expect(!rule.isBuiltIn)
        #expect(rule.isEnabled)
    }

    @Test("Without a name the rule is named after its folder")
    func defaultsNameToDestination() async throws {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .fileKind }
        viewModel.destination = "Screenshots/Old"

        _ = await viewModel.save()

        #expect(store.addedRules.first?.name == "Screenshots/Old")
    }

    @Test("The destination is trimmed before it is stored")
    func trimsDestination() async {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .fileKind }
        viewModel.destination = "  Finance  "

        _ = await viewModel.save()

        #expect(store.addedRules.first?.destinationSubpath == "Finance")
    }

    @Test("A failure to save is reported and the sheet stays open")
    func saveFailureIsReported() async {
        let (viewModel, store) = makeViewModel()
        store.failsAdd = true
        condition(viewModel) { $0.kind = .fileKind }
        viewModel.destination = "Finance"

        let saved = await viewModel.save()

        #expect(!saved)
        #expect(viewModel.validationMessage != nil)
    }

    // MARK: The rule actually works

    @Test("The built rule matches the files the sentence describes")
    func builtRuleClassifiesCorrectly() async throws {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .nameContains; $0.text = "invoice" }
        viewModel.addCondition()
        var second = viewModel.conditions[1]
        second.kind = .fileKind
        second.fileKind = .pdf
        viewModel.update(second)
        viewModel.destination = "Finance"

        _ = await viewModel.save()
        let rule = try #require(store.addedRules.first)

        let pdf = FileTypeDescriptor(identifier: "com.adobe.pdf", conformsTo: ["public.data"])
        let matching = FileCandidate(relativePath: "invoice-2026.pdf", type: pdf)
        let wrongName = FileCandidate(relativePath: "receipt.pdf", type: pdf)
        let wrongType = FileCandidate(
            relativePath: "invoice.png",
            type: FileTypeDescriptor(identifier: "public.png", conformsTo: ["public.image"])
        )

        #expect(rule.matches(matching, now: .now))
        #expect(!rule.matches(wrongName, now: .now))
        #expect(!rule.matches(wrongType, now: .now))
    }

    @Test("A comma-separated extension clause becomes one condition over all of them")
    func extensionListBecomesOneCondition() async throws {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .fileExtension; $0.text = "psd, ai , SKETCH" }
        viewModel.destination = "Design"

        _ = await viewModel.save()
        let rule = try #require(store.addedRules.first)

        #expect(rule.matches(FileCandidate(relativePath: "a.psd"), now: .now))
        #expect(rule.matches(FileCandidate(relativePath: "b.sketch"), now: .now))
        #expect(!rule.matches(FileCandidate(relativePath: "c.png"), now: .now))
    }

    @Test("A second click on Add Rule while the first is saving adds nothing")
    func doubleSaveAddsOnce() async {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .fileKind; $0.fileKind = .pdf }
        viewModel.destination = "Finance"

        async let first = viewModel.save()
        async let second = viewModel.save()
        let results = await [first, second]

        #expect(results.filter { $0 }.count == 1)
        #expect(store.addedRules.count == 1)
        #expect(viewModel.canSave)
    }

    @Test("A size too large to hold in bytes is an unfinished clause, not a crash")
    func oversizedSizeIsRefused() {
        let (viewModel, _) = makeViewModel()
        condition(viewModel) { $0.kind = .largerThan; $0.number = 9_000_000_000_000 }
        viewModel.destination = "Large"

        #expect(!viewModel.canSave)
    }

    @Test("Size is entered in megabytes and stored in bytes")
    func sizeIsConvertedToBytes() async throws {
        let (viewModel, store) = makeViewModel()
        condition(viewModel) { $0.kind = .largerThan; $0.number = 25 }
        viewModel.destination = "Large"

        _ = await viewModel.save()
        let rule = try #require(store.addedRules.first)

        #expect(rule.matches(FileCandidate(relativePath: "big.bin", byteSize: 30_000_000), now: .now))
        #expect(!rule.matches(FileCandidate(relativePath: "small.bin", byteSize: 1_000), now: .now))
    }
}

@MainActor
@Suite("RuleEditorViewModel — input hygiene")
struct RuleEditorInputTests {
    private func makeViewModel() -> (RuleEditorViewModel, RuleStoreSpy) {
        let store = RuleStoreSpy()
        return (RuleEditorViewModel(store: store), store)
    }

    @Test("Extensions typed with a leading dot still match")
    func stripsLeadingDots() async throws {
        let (viewModel, store) = makeViewModel()
        var draft = viewModel.conditions[0]
        draft.kind = .fileExtension
        draft.text = ".pdf, .docx"
        viewModel.update(draft)
        viewModel.destination = "Documents"

        _ = await viewModel.save()
        let rule = try #require(store.addedRules.first)

        #expect(rule.matches(FileCandidate(relativePath: "a.pdf"), now: .now))
        #expect(rule.matches(FileCandidate(relativePath: "b.docx"), now: .now))
    }

    @Test("A destination cannot climb out of the folder being tidied")
    func rejectsEscapingDestination() async {
        let (viewModel, store) = makeViewModel()
        var draft = viewModel.conditions[0]
        draft.kind = .fileKind
        viewModel.update(draft)
        viewModel.destination = "../Elsewhere"

        let saved = await viewModel.save()

        #expect(!saved)
        #expect(store.addedRules.isEmpty)
        #expect(viewModel.validationMessage?.contains("outside") == true)
    }

    @Test(
        "Destination sanitising keeps ordinary paths and rejects traversal",
        arguments: [
            ("Finance/Invoices", "Finance/Invoices"),
            ("/Finance/", "Finance"),
            ("../Elsewhere", nil),
            ("Finance/../../etc", nil),
            ("./Finance", nil),
            ("", nil)
        ]
    )
    func sanitisation(input: String, expected: String?) {
        #expect(RuleEditorViewModel.sanitisedDestination(input) == expected)
    }
}

@MainActor
@Suite("RuleEditorViewModel — renaming")
struct RuleEditorRenamingTests {
    private func makeViewModel() -> (RuleEditorViewModel, RuleStoreSpy) {
        let store = RuleStoreSpy()
        return (RuleEditorViewModel(store: store), store)
    }

    @Test("Renaming is off unless the user asks for it")
    func renamingIsOptIn() {
        let (viewModel, _) = makeViewModel()

        #expect(viewModel.renameStyle == .keepOriginal)
        #expect(!viewModel.renameStyle.isRenaming)
    }

    @Test("A renaming rule says so in the sentence")
    func sentenceMentionsRenaming() {
        let (viewModel, _) = makeViewModel()
        var draft = viewModel.conditions[0]
        draft.kind = .fileKind
        draft.fileKind = .pdf
        viewModel.update(draft)
        viewModel.destination = "Finance"

        #expect(viewModel.sentence == "Move PDFs to Finance")

        viewModel.renameStyle = .datePrefix(field: .created)

        #expect(viewModel.sentence == "Move PDFs to Finance, renaming them with the date in front")
    }

    @Test("The chosen renaming is carried into the saved rule")
    func savesRenameStyle() async throws {
        let (viewModel, store) = makeViewModel()
        var draft = viewModel.conditions[0]
        draft.kind = .fileKind
        viewModel.update(draft)
        viewModel.destination = "Filed"
        viewModel.renameStyle = .sortableDate(field: .created)

        _ = await viewModel.save()

        let rule = try #require(store.addedRules.first)
        #expect(rule.renameStyle == .sortableDate(field: .created))
    }

    @Test("Every offered style has wording, and keeping names is the first option")
    func offeredStyles() {
        #expect(RuleEditorViewModel.offeredRenameStyles.first == .keepOriginal)
        for style in RuleEditorViewModel.offeredRenameStyles {
            #expect(!RuleEditorViewModel.describe(style).isEmpty)
        }
    }
}

/// Spec 03 §4.7 lists the clauses the sentence builder offers: "kind,
/// extension, name contains/begins/ends, date created/modified/added
/// (relative), size, Finder tag". Three of those were missing, and the date
/// field was modelled, rendered and settable by nothing.
@MainActor
@Suite("Every clause the spec asks for is on offer")
struct RuleEditorClauseCoverageTests {
    private func editor() -> RuleEditorViewModel {
        RuleEditorViewModel(store: RuleStoreSpy())
    }

    @Test("A name can be matched at its start, its end, or anywhere")
    func everyNameClauseIsOffered() {
        let offered = Set(RuleConditionDraft.Kind.allCases)

        #expect(offered.contains(.nameContains))
        #expect(offered.contains(.nameBeginsWith))
        #expect(offered.contains(.nameEndsWith))
    }

    @Test("Size can be bounded in either direction")
    func sizeGoesBothWays() {
        #expect(RuleConditionDraft.Kind.allCases.contains(.smallerThan))
    }

    @Test("A prefix clause builds the condition it reads as")
    func beginsWithBuildsItsCondition() {
        var draft = RuleConditionDraft(kind: .nameBeginsWith)
        draft.text = "  invoice  "

        #expect(draft.makeCondition() == .nameBeginsWith("invoice"))
    }

    @Test("A suffix clause builds the condition it reads as")
    func endsWithBuildsItsCondition() {
        var draft = RuleConditionDraft(kind: .nameEndsWith)
        draft.text = "-final.pdf"

        #expect(draft.makeCondition() == .nameEndsWith("-final.pdf"))
    }

    @Test("A smaller-than clause is measured in megabytes, as the larger one is")
    func smallerThanBuildsItsCondition() {
        var draft = RuleConditionDraft(kind: .smallerThan)
        draft.number = 5

        #expect(draft.makeCondition() == .smallerThan(bytes: 5 * 1_048_576))
    }

    @Test("An empty name edge is refused, exactly as an empty fragment is")
    func emptyEdgesAreRefused() {
        #expect(RuleConditionDraft(kind: .nameBeginsWith, text: "  ").makeCondition() == nil)
        #expect(RuleConditionDraft(kind: .nameEndsWith, text: "").makeCondition() == nil)
        #expect(RuleConditionDraft(kind: .smallerThan, number: 0).makeCondition() == nil)
    }

    @Test("A date clause measures the date it was told to", arguments: DateField.allCases)
    func theDateFieldIsHonoured(field: DateField) {
        var older = RuleConditionDraft(kind: .olderThan)
        older.number = 30
        older.dateField = field
        var newer = RuleConditionDraft(kind: .newerThan)
        newer.number = 7
        newer.dateField = field

        // Before this the field was carried, rendered in the sentence, and set
        // by nothing — so every date rule silently measured "modified".
        #expect(older.makeCondition() == .olderThan(days: 30, field: field))
        #expect(newer.makeCondition() == .newerThan(days: 7, field: field))
    }

    @Test("Only the date clauses ask which date, and only the numeric ones a unit")
    func theControlsMatchTheClause() {
        for kind in RuleConditionDraft.Kind.allCases {
            let isDateClause = kind == .olderThan || kind == .newerThan
            #expect(kind.usesDateField == isDateClause)
            #expect((kind.unitLabel != nil) == kind.usesNumber)
        }
    }

    @Test("Every clause reads as a sentence rather than vanishing from it")
    func everyClauseHasWords() async {
        for kind in RuleConditionDraft.Kind.allCases {
            #expect(!kind.label.isEmpty)

            let editor = editor()
            editor.destination = "Somewhere"
            var draft = editor.conditions[0]
            draft.kind = kind
            draft.text = "invoice"
            draft.number = 3
            editor.update(draft)

            // A clause the sentence cannot describe is one the user is asked to
            // approve without being shown.
            #expect(editor.sentence.contains("Somewhere"))
            #expect(editor.canSave, "\(kind) built nothing usable")
        }
    }

    @Test("A rule built from a prefix clause classifies the files its sentence describes")
    func aPrefixRuleClassifiesWhatItSays() async {
        let store = RuleStoreSpy()
        let editor = RuleEditorViewModel(store: store)
        editor.destination = "Finance"
        var draft = editor.conditions[0]
        draft.kind = .nameBeginsWith
        draft.text = "invoice"
        editor.update(draft)

        #expect(await editor.save())

        let rule = store.addedRules.last
        #expect(rule?.matches(FileCandidate(relativePath: "invoice-2025.pdf"), now: .now) == true)
        #expect(rule?.matches(FileCandidate(relativePath: "2025-invoice.pdf"), now: .now) == false)
    }
}


/// Spec 03 §5.3: a custom rule gains an "applies to [All folders / only
/// Downloads]" selector. What is worth pinning is where the rule ends up when
/// that selector is what changed — a move is two writes, and the wrong order
/// loses the rule.
@MainActor
@Suite("How far a rule reaches")
struct RuleScopeTests {
    private let downloads = FolderID()

    private func rule(_ name: String = "invoices") -> TidyRule {
        TidyRule(
            id: RuleID("custom.\(name)"),
            name: name,
            destinationSubpath: "Finance",
            condition: .pathExtensionIn(["pdf"])
        )
    }

    private func folderEditor(_ store: RuleStoreSpy, editing: TidyRule? = nil)
        -> RuleEditorViewModel? {
        if let editing {
            return RuleEditorViewModel(
                editing: editing,
                store: store,
                folderID: downloads,
                folderName: "Downloads"
            )
        }
        return RuleEditorViewModel(store: store, folderID: downloads, folderName: "Downloads")
    }

    @Test("The choice is offered only where there is a folder to narrow to")
    func offeredOnlyInAFolder() throws {
        let store = RuleStoreSpy()

        #expect(try #require(folderEditor(store)).canChooseScope)
        #expect(!RuleEditorViewModel(store: store).canChooseScope)
    }

    @Test("A rule written in a folder starts scoped to it")
    func startsScopedToTheFolder() throws {
        let editor = try #require(folderEditor(RuleStoreSpy()))

        #expect(editor.appliesToFolderOnly)
        #expect(editor.scopeDescription.contains("Downloads"))
    }

    /// The sentence follows the choice, not the screen it was opened from —
    /// otherwise it would go on claiming a scope the user has just changed.
    @Test("Widening the choice changes what the sentence claims")
    func sentenceFollowsTheChoice() throws {
        let editor = try #require(folderEditor(RuleStoreSpy()))

        editor.appliesToFolderOnly = false

        #expect(!editor.scopeDescription.contains("Downloads"))
    }

    @Test("A new rule left scoped is written to the folder")
    func newScopedRuleGoesToTheFolder() async throws {
        let store = RuleStoreSpy()
        let editor = try #require(folderEditor(store))
        editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .fileKind))
        editor.destination = "Finance"

        #expect(await editor.save())

        #expect(await store.folderRules(for: downloads).count == 1)
        #expect(store.addedRules.isEmpty)
    }

    @Test("A new rule widened is written globally instead")
    func newWidenedRuleGoesGlobal() async throws {
        let store = RuleStoreSpy()
        let editor = try #require(folderEditor(store))
        editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .fileKind))
        editor.destination = "Finance"
        editor.appliesToFolderOnly = false

        #expect(await editor.save())

        #expect(store.addedRules.count == 1)
        #expect(await store.folderRules(for: downloads).isEmpty)
    }

    @Test("An edited rule left where it is is updated in place, never moved")
    func unchangedScopeUpdatesInPlace() async throws {
        let store = RuleStoreSpy()
        let existing = rule()
        try await store.addFolderRule(existing, to: downloads)
        let editor = try #require(folderEditor(store, editing: existing))

        #expect(await editor.save())

        #expect(store.updatedFolderRules.count == 1)
        #expect(store.addedRules.isEmpty)
        #expect(await store.folderRules(for: downloads).count == 1)
    }

    /// The move. Both halves have to happen, or the rule is either lost or
    /// left in two places claiming files twice.
    @Test("Widening an existing rule moves it out of the folder and into the global list")
    func wideningMovesTheRule() async throws {
        let store = RuleStoreSpy()
        let existing = rule()
        try await store.addFolderRule(existing, to: downloads)
        let editor = try #require(folderEditor(store, editing: existing))

        editor.appliesToFolderOnly = false
        #expect(await editor.save())

        #expect(store.addedRules.map(\.id) == [existing.id])
        #expect(await store.folderRules(for: downloads).isEmpty)
    }

    /// An edit keeps the rule's identity wherever it lands: order is priority,
    /// and a fresh id would quietly change which of two rules claims a file.
    @Test("A moved rule keeps its identity")
    func movedRuleKeepsItsIdentity() async throws {
        let store = RuleStoreSpy()
        let existing = rule()
        try await store.addFolderRule(existing, to: downloads)
        let editor = try #require(folderEditor(store, editing: existing))

        editor.appliesToFolderOnly = false
        #expect(await editor.save())

        #expect(store.addedRules.first?.id == existing.id)
    }

    /// Written to its new home first: a delete that landed and an add that did
    /// not would lose the rule outright.
    @Test("A move that cannot be written leaves the rule where it was")
    func failedMoveLeavesTheRuleAlone() async throws {
        let store = RuleStoreSpy()
        let existing = rule()
        try await store.addFolderRule(existing, to: downloads)
        let editor = try #require(folderEditor(store, editing: existing))
        store.failsAdd = true

        editor.appliesToFolderOnly = false
        #expect(!(await editor.save()))

        #expect(await store.folderRules(for: downloads).count == 1)
        #expect(store.addedRules.isEmpty)
    }
}

extension RuleStoreSpy {
    func tidyAccess() async -> TidyAccess { .unlocked }
}
