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

    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {
        lock.withLock {
            var policy = watchPolicies[id] ?? .disabled
            edit(&policy)
            watchPolicies[id] = policy
        }
    }
    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {}
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {}
    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {}
    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {}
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

    func forgetFolder(id: FolderID) async throws {}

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


/// Spec 03 §5.3: a rule says which folders it applies to — every one, or the
/// ones ticked. It is one rule wherever it applies, so what is worth pinning is
/// that the scope is a value the editor carries, and that saving never makes a
/// second copy of a rule anywhere.
@MainActor
@Suite("How far a rule reaches")
struct RuleScopeTests {
    private let downloads = FolderSummary(
        id: FolderID(), displayName: "Downloads", path: "/Users/tester/Downloads", hasLostAccess: false
    )
    private let desktop = FolderSummary(
        id: FolderID(), displayName: "Desktop", path: "/Users/tester/Desktop", hasLostAccess: false
    )

    private func rule(_ name: String = "invoices", scope: RuleScope = .allFolders) -> TidyRule {
        TidyRule(
            id: RuleID("custom.\(name)"),
            name: name,
            destinationSubpath: "Finance",
            condition: .pathExtensionIn(["pdf"]),
            scope: scope
        )
    }

    /// Opened from Downloads' settings, with both folders remembered.
    private func folderEditor(_ store: RuleStoreSpy, editing: TidyRule? = nil) -> RuleEditorViewModel? {
        if let editing {
            return RuleEditorViewModel(
                editing: editing, store: store,
                folderID: downloads.id, folderName: "Downloads", folders: [downloads, desktop]
            )
        }
        return RuleEditorViewModel(
            store: store, folderID: downloads.id, folderName: "Downloads", folders: [downloads, desktop]
        )
    }

    /// Opened from the Rules tab: no folder in hand, both remembered.
    private func listEditor(_ store: RuleStoreSpy) -> RuleEditorViewModel {
        RuleEditorViewModel(store: store, folders: [downloads, desktop])
    }

    private func fillIn(_ editor: RuleEditorViewModel) {
        editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .fileKind))
        editor.destination = "Finance"
    }

    @Test("The choice is offered wherever there is a folder to narrow to")
    func offeredWhereThereAreFolders() throws {
        let store = RuleStoreSpy()

        #expect(try #require(folderEditor(store)).canChooseScope)
        #expect(listEditor(store).canChooseScope)
        #expect(!RuleEditorViewModel(store: store).canChooseScope)
    }

    @Test("A rule written in a folder starts given to that folder alone")
    func startsScopedToTheFolder() throws {
        let editor = try #require(folderEditor(RuleStoreSpy()))

        #expect(editor.scope == .folders([downloads.id]))
        #expect(!editor.appliesToEveryFolder)
        #expect(editor.isChosen(downloads.id))
        #expect(!editor.isChosen(desktop.id))
        #expect(editor.scopeDescription == "Applies to Downloads only.")
    }

    @Test("A rule written in the list starts for every folder")
    func listRuleStartsEverywhere() {
        let editor = listEditor(RuleStoreSpy())

        #expect(editor.scope == .allFolders)
        #expect(editor.scopeDescription == "Applies to every folder you tidy.")
    }

    /// The sentence follows the choice, not the screen it was opened from —
    /// otherwise it would go on claiming a scope the user has just changed.
    @Test("Widening the choice changes what the sentence claims, and narrowing brings the folder back")
    func sentenceFollowsTheChoice() throws {
        let editor = try #require(folderEditor(RuleStoreSpy()))

        editor.appliesToEveryFolder = true
        #expect(editor.scope == .allFolders)
        #expect(editor.scopeDescription == "Applies to every folder you tidy.")

        editor.appliesToEveryFolder = false
        #expect(editor.scope == .folders([downloads.id]))
    }

    /// Ticked down from every folder: the switch alone changes nothing about
    /// which folders the rule reaches until a box is unticked.
    @Test("Narrowing a rule from the list starts with every folder ticked")
    func narrowingFromTheListTicksEveryFolder() {
        let editor = listEditor(RuleStoreSpy())

        editor.appliesToEveryFolder = false

        #expect(editor.scope == .folders([downloads.id, desktop.id]))
        #expect(editor.scopeDescription == "Applies to Downloads and Desktop.")
    }

    @Test("Unticking folders narrows the rule, down to none, and says so")
    func untickingDownToNothing() {
        let editor = listEditor(RuleStoreSpy())
        editor.appliesToEveryFolder = false

        editor.setChosen(false, folder: downloads.id)
        #expect(editor.scope == .folders([desktop.id]))
        #expect(editor.scopeDescription == "Applies to Desktop only.")

        editor.setChosen(false, folder: desktop.id)
        #expect(editor.scope.appliesNowhere)
        #expect(editor.scopeDescription == "Applies to no folder yet. Tick one for it to do anything.")

        editor.setChosen(true, folder: desktop.id)
        #expect(editor.scope == .folders([desktop.id]))
    }

    @Test("A tick means nothing while the rule is for every folder")
    func tickingWhileEverywhereIsIgnored() {
        let editor = listEditor(RuleStoreSpy())

        editor.setChosen(false, folder: downloads.id)

        #expect(editor.scope == .allFolders)
    }

    @Test("Setting the choice it already has changes nothing")
    func settingTheSameChoiceIsANoOp() throws {
        let editor = try #require(folderEditor(RuleStoreSpy()))
        editor.setChosen(true, folder: desktop.id)

        editor.appliesToEveryFolder = false

        #expect(editor.scope == .folders([downloads.id, desktop.id]))
    }

    @Test("The folder it was opened in is offered even when the list of folders lacks it")
    func fallbackFolderIsOffered() {
        let editor = RuleEditorViewModel(
            store: RuleStoreSpy(), folderID: downloads.id, folderName: "Downloads", folders: [desktop]
        )

        #expect(editor.choosableFolders.map(\.displayName) == ["Desktop", "Downloads"])
        #expect(editor.scopeDescription == "Applies to Downloads only.")
    }

    @Test("A folder the app no longer remembers is not named")
    func forgottenFolderIsNotNamed() throws {
        let editor = try #require(folderEditor(
            RuleStoreSpy(),
            editing: rule(scope: .folders([desktop.id, FolderID()]))
        ))

        #expect(editor.scopeDescription == "Applies to Desktop only.")
    }

    @Test("A new rule left on its folder is added to the list, first, given to that folder")
    func newScopedRuleGoesFirstInTheList() async throws {
        let store = RuleStoreSpy()
        try await store.addCustomRule(rule("existing"), at: .last)
        let editor = try #require(folderEditor(store))
        fillIn(editor)

        #expect(await editor.save())

        #expect(store.addedRules.map(\.destinationSubpath) == ["Finance", "Finance"])
        #expect(store.addedRules.first?.scope == .folders([downloads.id]))
        #expect(store.addedRules.last?.id == RuleID("custom.existing"))
    }

    @Test("A new rule for every folder goes at the end, where it changes nothing else")
    func newGlobalRuleGoesLast() async throws {
        let store = RuleStoreSpy()
        try await store.addCustomRule(rule("existing"), at: .last)
        let editor = listEditor(store)
        fillIn(editor)

        #expect(await editor.save())

        #expect(store.addedRules.first?.id == RuleID("custom.existing"))
        #expect(store.addedRules.last?.scope == .allFolders)
    }

    @Test("A new rule narrowed in the list goes first, given to the folders ticked")
    func newNarrowedListRuleGoesFirst() async throws {
        let store = RuleStoreSpy()
        try await store.addCustomRule(rule("existing"), at: .last)
        let editor = listEditor(store)
        fillIn(editor)
        editor.appliesToEveryFolder = false
        editor.setChosen(false, folder: downloads.id)

        #expect(await editor.save())

        #expect(store.addedRules.first?.scope == .folders([desktop.id]))
    }

    @Test("An edited rule is updated in place with its scope, never added a second time")
    func editUpdatesInPlace() async throws {
        let store = RuleStoreSpy()
        let existing = rule(scope: .folders([desktop.id]))
        let editor = try #require(folderEditor(store, editing: existing))
        #expect(editor.scope == .folders([desktop.id]))

        editor.setChosen(true, folder: downloads.id)
        #expect(await editor.save())

        #expect(store.addedRules.isEmpty)
        #expect(store.updatedCustomRules.map(\.id) == [existing.id])
        #expect(store.updatedCustomRules.first?.scope == .folders([desktop.id, downloads.id]))
    }

    /// An edit keeps the rule's identity whatever its scope becomes: order is
    /// priority, and a fresh id would quietly change which of two rules claims
    /// a file.
    @Test("A rule widened to every folder keeps its identity")
    func widenedRuleKeepsItsIdentity() async throws {
        let store = RuleStoreSpy()
        let existing = rule(scope: .folders([downloads.id]))
        let editor = try #require(folderEditor(store, editing: existing))

        editor.appliesToEveryFolder = true
        #expect(await editor.save())

        #expect(store.updatedCustomRules.first?.id == existing.id)
        #expect(store.updatedCustomRules.first?.scope == .allFolders)
    }

    @Test("An edit that cannot be written says so and changes nothing")
    func failedEditChangesNothing() async throws {
        let store = RuleStoreSpy()
        let editor = try #require(folderEditor(store, editing: rule()))
        store.failsAdd = true

        editor.appliesToEveryFolder = false
        #expect(!(await editor.save()))

        #expect(store.addedRules.isEmpty)
        #expect(store.updatedCustomRules.isEmpty)
        #expect(editor.validationMessage != nil)
    }

    @Test("Changing a rule more than one folder uses comes with a word about the others")
    func sharedChangeNote() throws {
        let store = RuleStoreSpy()

        #expect(try #require(folderEditor(store, editing: rule())).sharedChangeNote != nil)
        #expect(try #require(folderEditor(store, editing: rule(scope: .folders([downloads.id, desktop.id]))))
            .sharedChangeNote != nil)
        #expect(try #require(folderEditor(store, editing: rule(scope: .folders([downloads.id]))))
            .sharedChangeNote == nil)
        // A rule being written for the first time has no other folders to warn about.
        #expect(try #require(folderEditor(store)).sharedChangeNote == nil)
    }
}

extension RuleStoreSpy {
    func tidyAccess() async -> TidyAccess { .unlocked }
}
