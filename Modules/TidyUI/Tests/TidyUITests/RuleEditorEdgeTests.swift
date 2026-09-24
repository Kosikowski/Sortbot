import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Keeps the rules it is given, in both lists, and can be told to refuse
/// updates from a given one on.
private final class EditorStore: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    private var _customRules: [TidyRule] = []
    private var _updates: [TidyRule] = []
    private var _folderRules: [FolderID: [TidyRule]] = [:]

    var failsAdds = false
    /// Updates after this many succeed are refused.
    var updatesAllowed = Int.max

    var customRules: [TidyRule] { lock.withLock { _customRules } }
    var updates: [TidyRule] { lock.withLock { _updates } }
    func rules(in folder: FolderID) -> [TidyRule] { lock.withLock { _folderRules[folder] ?? [] } }

    func seed(_ rules: [TidyRule]) { lock.withLock { _customRules = rules } }

    func snapshot() async -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: customRules,
            folders: [],
            loginItem: .off
        )
    }

    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        if failsAdds { throw Failure.scripted }
        lock.withLock {
            switch placement {
            case .last: _customRules.append(rule)
            case .first: _customRules.insert(rule, at: 0)
            }
        }
    }

    func updateCustomRule(_ rule: TidyRule) async throws {
        try lock.withLock {
            guard _updates.count < updatesAllowed else { throw Failure.scripted }
            _updates.append(rule)
            if let index = _customRules.firstIndex(where: { $0.id == rule.id }) {
                _customRules[index] = rule
            }
        }
    }

    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {
        lock.withLock {
            _updates.append(rule)
            if let index = _folderRules[id]?.firstIndex(where: { $0.id == rule.id }) {
                _folderRules[id]?[index] = rule
            }
        }
    }

    func addFolderRule(_ rule: TidyRule, to id: FolderID, at placement: RulePlacement) async throws {
        if failsAdds { throw Failure.scripted }
        lock.withLock { _folderRules[id, default: []].append(rule) }
    }

    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {
        lock.withLock { _folderRules[id]?.removeAll { $0.id == ruleID } }
    }

    func deleteCustomRule(id: RuleID) async throws {
        lock.withLock { _customRules.removeAll { $0.id == id } }
    }

    func folderRules(for id: FolderID) async -> [TidyRule] { rules(in: id) }
    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}
    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}
    func resetRulesToShipped() async throws {}
    func setDestinationInPlace() async throws {}
    func setDestinationFolder(at url: URL) async throws {}
    func setDestinationIsDated(_ isDated: Bool) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func folderRuleSettings(for id: FolderID) async -> [FolderRuleSetting] { [] }
    func setFolderRuleSetting(_ setting: RuleSetting, for id: FolderID) async throws {}
    func clearFolderRuleSetting(_ ruleID: RuleID, for id: FolderID) async throws {}
    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {}
    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {}
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {}
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
    func reminderHint() async -> String? { nil }
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { .off }
    func tidyAccess() async -> TidyAccess { .unlocked }
}

private func draft(
    _ kind: RuleConditionDraft.Kind,
    text: String = "",
    number: Int = 30,
    fileKind: RuleFileKind = .image,
    dateField: DateField = .modified
) -> RuleConditionDraft {
    RuleConditionDraft(kind: kind, text: text, number: number, fileKind: fileKind, dateField: dateField)
}

/// An editor holding exactly these clauses, filing into `destination`.
@MainActor
private func makeEditor(
    _ clauses: [RuleConditionDraft],
    destination: String = "Finance",
    store: EditorStore = EditorStore()
) -> RuleEditorViewModel {
    let editor = RuleEditorViewModel(store: store)
    for _ in clauses.dropFirst() { editor.addCondition() }
    for (slot, clause) in zip(editor.conditions, clauses) {
        editor.update(RuleConditionDraft(
            id: slot.id,
            kind: clause.kind,
            text: clause.text,
            number: clause.number,
            fileKind: clause.fileKind,
            dateField: clause.dateField
        ))
    }
    editor.destination = destination
    return editor
}

private func customRule(
    _ name: String,
    destination: String,
    condition: FileCondition = .nameContains("x")
) -> TidyRule {
    TidyRule(
        id: RuleID("custom.\(name)"),
        name: name,
        destinationSubpath: destination,
        condition: condition
    )
}

@Suite("RuleEditor — each clause says which control it needs")
struct RuleClauseKindTests {
    @Test("A clause asks for exactly one thing: text, a number or a kind", arguments: RuleConditionDraft.Kind.allCases)
    func oneControlPerClause(kind: RuleConditionDraft.Kind) {
        let controls = [kind.usesText, kind.usesNumber, kind.usesFileKind].filter { $0 }
        #expect(controls.count == 1)
        #expect(kind.id == kind.rawValue)
    }

    @Test("A pattern shows its wildcards and an extension an example; other text fields a plain word")
    func placeholders() {
        #expect(RuleConditionDraft.Kind.nameMatches.textPlaceholder.contains("*"))
        #expect(RuleConditionDraft.Kind.fileExtension.textPlaceholder.contains("pdf"))
        for kind in [RuleConditionDraft.Kind.nameContains, .nameBeginsWith, .nameEndsWith, .hasTag] {
            #expect(kind.textPlaceholder == "value")
        }
    }

    @Test("Every clause and every kind of file has words of its own")
    func labelsAreDistinct() {
        let clauseLabels = RuleConditionDraft.Kind.allCases.map(\.label)
        #expect(Set(clauseLabels).count == clauseLabels.count)

        let kinds = RuleFileKind.allCases
        #expect(Set(kinds.map(\.label)).count == kinds.count)
        #expect(Set(kinds.map(\.pluralLabel)).count == kinds.count)
        for kind in kinds {
            #expect(kind.id == kind.rawValue)
            #expect(kind.label != kind.pluralLabel, "\(kind) reads the same for one and many")
        }
    }

    @Test("A kind of file is found again from the type it files by", arguments: RuleFileKind.allCases)
    func kindFromItsType(kind: RuleFileKind) {
        #expect(RuleFileKind(typeIdentifier: kind.typeIdentifier) == kind)
    }

    @Test("A type the builder has no word for names no kind")
    func unknownType() {
        #expect(RuleFileKind(typeIdentifier: "public.data") == nil)
        #expect(RuleFileKind(typeIdentifier: "") == nil)
        #expect(RuleFileKind(typeIdentifier: "PUBLIC.IMAGE") == nil)
    }
}

@Suite("RuleEditor — what a clause builds from what was typed")
struct RuleClauseInputTests {
    @Test("A list of name patterns is any one of them; empty entries between commas are dropped")
    func patternList() {
        #expect(
            draft(.nameMatches, text: "IMG_*, , DSC_????,").makeCondition()
                == .any([.nameMatchesGlob("IMG_*"), .nameMatchesGlob("DSC_????")])
        )
        #expect(draft(.nameMatches, text: " , ,").makeCondition() == nil)
    }

    @Test("One pattern is itself, not a list of one, and keeps the spaces inside it")
    func singlePattern() {
        #expect(draft(.nameMatches, text: "  Screen Shot*  ").makeCondition() == .nameMatchesGlob("Screen Shot*"))
    }

    @Test(
        "Extensions are split on commas and spaces, lowercased, undotted and listed once",
        arguments: [
            ("PDF, .Pdf pdf", Set(["pdf"])),
            ("..pdf", Set(["pdf"])),
            ("tar.gz, .TGZ", Set(["tar.gz", "tgz"])),
            ("jpg,,  png", Set(["jpg", "png"]))
        ]
    )
    func extensionList(typed: String, expected: Set<String>) {
        #expect(draft(.fileExtension, text: typed).makeCondition() == .pathExtensionIn(expected))
    }

    @Test("Dots and separators alone make no extension", arguments: [".", " , . ,", ""])
    func extensionListOfNothing(typed: String) {
        #expect(draft(.fileExtension, text: typed).makeCondition() == nil)
    }

    @Test("A tag is trimmed, and an empty one is no clause")
    func tag() {
        #expect(draft(.hasTag, text: "  Red \n").makeCondition() == .hasTag("Red"))
        #expect(draft(.hasTag, text: " \n ").makeCondition() == nil)
    }

    @Test("A name in another script is kept as typed")
    func unicodeName() {
        #expect(draft(.nameContains, text: " Zdjęcie ").makeCondition() == .nameContains("Zdjęcie"))
        #expect(draft(.nameEndsWith, text: "—final").makeCondition() == .nameEndsWith("—final"))
    }

    @Test("A day count must be at least one, either way", arguments: [-1, 0])
    func daysBelowOne(days: Int) {
        #expect(draft(.olderThan, number: days).makeCondition() == nil)
        #expect(draft(.newerThan, number: days).makeCondition() == nil)
    }

    @Test("One day is a clause")
    func oneDay() {
        #expect(draft(.newerThan, number: 1, dateField: .added).makeCondition() == .newerThan(days: 1, field: .added))
    }

    @Test("A size is a whole number of megabytes, one or more", arguments: [-5, 0])
    func sizeBelowOne(megabytes: Int) {
        #expect(draft(.largerThan, number: megabytes).makeCondition() == nil)
        #expect(draft(.smallerThan, number: megabytes).makeCondition() == nil)
    }

    /// 2^43 megabytes is 2^63 bytes, one more than an Int64 holds.
    @Test("The largest size that fits in bytes is kept, and the next one up is refused")
    func sizeAtTheLimit() {
        let largest = 8_796_093_022_207
        #expect(
            draft(.largerThan, number: largest).makeCondition()
                == .largerThan(bytes: Int64(largest) * 1_048_576)
        )
        #expect(draft(.largerThan, number: largest + 1).makeCondition() == nil)
        #expect(draft(.smallerThan, number: Int.max).makeCondition() == nil)
    }

    @Test("One megabyte is the binary one, as the Finder's sizes are not")
    func oneMegabyte() {
        #expect(draft(.smallerThan, number: 1).makeCondition() == .smallerThan(bytes: 1_048_576))
    }
}

@MainActor
@Suite("RuleEditor — the sentence read back")
struct RuleSentenceEdgeTests {
    @Test("Any one of several clauses reads as alternatives, with no clause as the noun")
    func anyOfReadsAsAlternatives() {
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf), draft(.nameContains, text: "invoice")])
        editor.matchesAny = true

        #expect(editor.sentence == "Move files that are PDFs or whose name contains “invoice” to Finance")
    }

    @Test("\"Any\" with only one finished clause reads as that clause alone")
    func anyOfOneReadsPlainly() {
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf), draft(.nameContains, text: " ")])
        editor.matchesAny = true

        #expect(editor.sentence == "Move PDFs to Finance")
    }

    @Test("A second kind narrows the first rather than replacing it")
    func secondKind() {
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf), draft(.fileKind, fileKind: .image)])

        #expect(editor.sentence == "Move PDFs that are also images to Finance")
    }

    @Test("An unfinished clause is left out of the sentence, not read as a blank")
    func unfinishedClauseIsLeftOut() {
        let editor = makeEditor([draft(.nameBeginsWith, text: "Scan"), draft(.nameContains, text: "")])

        #expect(editor.sentence == "Move files whose name begins with “Scan” to Finance")
    }

    @Test(
        "A dated destination says what it files by, per day, month or year",
        arguments: [
            (DateGranularity.day, DateField.created, "one folder per day (date created)"),
            (.month, .modified, "one folder per month (date modified)"),
            (.year, .added, "one folder per year (date added)")
        ]
    )
    func datedDestination(granularity: DateGranularity, field: DateField, words: String) {
        let editor = makeEditor([draft(.fileKind, fileKind: .image)], destination: "Photos")
        editor.destinationStyle = .dated(field: field, granularity: granularity)

        #expect(editor.sentence == "Move images to Photos, \(words)")
        #expect(RuleEditorViewModel.describe(DestinationStyle.dated(field: field, granularity: granularity)) == words)
    }

    @Test("A dated destination and a new name are both said, in that order")
    func datedAndRenamed() {
        let editor = makeEditor([draft(.fileKind, fileKind: .image)], destination: "Photos")
        editor.destinationStyle = .dated(field: .created, granularity: .month)
        editor.renameStyle = .sortableDate(field: .created)

        #expect(
            editor.sentence
                == "Move images to Photos, one folder per month (date created), renaming them date first, tidied up"
        )
    }

    @Test("A fixed destination needs nothing said after the folder")
    func fixedDestination() {
        #expect(RuleEditorViewModel.describe(DestinationStyle.fixed).isEmpty)
    }

    @Test("Three name patterns are spelt out; a fourth is counted instead")
    func patternListShortens() {
        let three = makeEditor([draft(.nameMatches, text: "a*, b*, c*")])
        #expect(three.sentence == "Move files whose name matches “a*, b*, c*” to Finance")

        let five = makeEditor([draft(.nameMatches, text: "a*, b*, c*, d*, e*")])
        #expect(five.sentence == "Move files whose name matches “a*, b*” (and 3 more) to Finance")
    }

    @Test("Five extensions are spelt out; a sixth is counted instead")
    func extensionListShortens() {
        let five = makeEditor([draft(.fileExtension, text: "a, b, c, d, e")])
        #expect(five.sentence == "Move files with extension a, b, c, d, e to Finance")

        let seven = makeEditor([draft(.fileExtension, text: "a, b, c, d, e, f, g")])
        #expect(seven.sentence == "Move files with extension a, b, c, d (and 3 more) to Finance")
    }

    @Test("A folder of spaces is no folder yet")
    func blankDestination() {
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf)], destination: "   ")

        #expect(editor.sentence == "Move PDFs to …")
        #expect(!editor.canSave)
    }

    @Test("Every date field has words, and the date a folder files by is named as a date")
    func dateFieldWords() {
        let fields = RuleEditorViewModel.offeredDateFields
        #expect(Set(fields.map(RuleEditorViewModel.describe)).count == fields.count)
        #expect(fields.map(RuleEditorViewModel.describeAsDate) == ["date created", "date modified", "date added"])
    }

    @Test("A saved rule is read the way the editor opened on it would read it")
    func savedRuleReadsAsTheEditor() throws {
        let rule = TidyRule(
            id: RuleID("custom.invoices"),
            name: "Invoices",
            destinationSubpath: "Finance",
            condition: .any([.conformsToType("com.adobe.pdf"), .nameContains("invoice")]),
            destinationStyle: .dated(field: .added, granularity: .year)
        )
        let opened = try #require(RuleEditorViewModel(editing: rule, store: EditorStore()))

        #expect(RuleEditorViewModel.sentence(for: rule) == opened.sentence)
        #expect(
            RuleEditorViewModel.sentence(for: rule)
                == "Move files that are PDFs or whose name contains “invoice” to Finance, one folder per year (date added)"
        )
    }

    @Test("A rule the editor cannot hold has no sentence, rather than someone else's")
    func unholdableRuleHasNoSentence() {
        #expect(RuleEditorViewModel.sentence(for: KindRules.desktopArchive()) == nil)
        #expect(RuleEditorViewModel.sentence(for: customRule("x", destination: "X", condition: .isPackage)) == nil)
    }
}

@MainActor
@Suite("RuleEditor — the folders offered as the destination is typed")
struct RuleFolderSuggestionTests {
    @Test("Known folders are listed once each, however they are cased, in the Finder's order")
    func knownFoldersAreDeduplicated() {
        let known = RuleEditorViewModel.knownFolders(in: ["Scans 10", "pdfs", "", "Scans 2", "PDFs", "Ärchive"])

        #expect(known == ["Ärchive", "pdfs", "Scans 2", "Scans 10"])
    }

    @Test("Nothing typed offers every known folder")
    func nothingTyped() {
        let editor = RuleEditorViewModel(store: EditorStore(), knownFolders: ["Finance", "Photos"])

        editor.destination = "  "
        #expect(editor.folderSuggestions == ["Finance", "Photos"])
    }

    @Test("Typing narrows the list, ignoring case and accents")
    func typingNarrows() {
        let editor = RuleEditorViewModel(
            store: EditorStore(),
            knownFolders: ["Docs/PDF", "PDFs", "Photos", "Zdjęcia"]
        )

        editor.destination = "pdf"
        #expect(editor.folderSuggestions == ["Docs/PDF", "PDFs"])

        editor.destination = "zdjecia"
        #expect(editor.folderSuggestions == ["Zdjęcia"])
    }

    @Test("A folder already typed in full is not offered back")
    func exactMatchIsNotOffered() {
        let editor = RuleEditorViewModel(store: EditorStore(), knownFolders: ["PDFs", "PDFs/Old"])

        editor.destination = "pdfs"

        #expect(editor.folderSuggestions == ["PDFs/Old"])
    }
}

@MainActor
@Suite("RuleEditor — saving, and not saving")
struct RuleSavingEdgeTests {
    @Test("Nothing reaches the store until Save: closing the sheet writes nothing")
    func nothingWrittenBeforeSave() async throws {
        let store = EditorStore()
        let original = customRule("invoices", destination: "Finance")
        store.seed([original])
        let editing = try #require(RuleEditorViewModel(editing: original, store: store))
        editing.destination = "Elsewhere"
        editing.name = "Renamed"
        let fresh = makeEditor([draft(.fileKind, fileKind: .pdf)], store: store)
        fresh.name = "Unsaved"

        #expect(store.customRules == [original])
        #expect(store.updates.isEmpty)
    }

    @Test("Two rules may share a name; each is its own rule")
    func duplicateNames() async {
        let store = EditorStore()
        let first = makeEditor([draft(.fileKind, fileKind: .pdf)], store: store)
        first.name = "Invoices"
        let second = makeEditor([draft(.nameContains, text: "invoice")], store: store)
        second.name = "Invoices"

        #expect(await first.save())
        #expect(await second.save())

        #expect(store.customRules.map(\.name) == ["Invoices", "Invoices"])
        #expect(Set(store.customRules.map(\.id)).count == 2)
    }

    @Test("A name of spaces is no name: the rule is named after its folder")
    func blankName() async {
        let store = EditorStore()
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf)], destination: "Finance/Bills", store: store)
        editor.name = "   "

        #expect(await editor.save())
        #expect(store.customRules.first?.name == "Finance/Bills")
    }

    @Test("Without a folder or a clause, the folder is asked for first")
    func validationOrder() async {
        let editor = makeEditor([draft(.nameContains, text: "")], destination: "")

        #expect(await editor.save() == false)
        #expect(editor.validationMessage == "Choose a folder to move matching files into.")
    }

    @Test("A save that failed can be tried again, and the complaint goes when it works")
    func retryAfterFailure() async {
        let store = EditorStore()
        store.failsAdds = true
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf)], store: store)

        #expect(await editor.save() == false)
        #expect(editor.validationMessage?.hasPrefix("The rule could not be saved") == true)
        #expect(!editor.isSaving)
        #expect(editor.canSave)

        store.failsAdds = false
        #expect(await editor.save())
        #expect(editor.validationMessage == nil)
        #expect(store.customRules.count == 1)
    }

    @Test("\"Any\" with one finished clause is saved as that clause, not a list of one")
    func anyOfOneIsSavedPlain() async {
        let store = EditorStore()
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf), draft(.nameContains, text: "")], store: store)
        editor.matchesAny = true

        #expect(await editor.save())
        #expect(store.customRules.first?.condition == .conformsToType("com.adobe.pdf"))
    }

    @Test("\"Any\" of several is saved as any, \"all\" as all")
    func anyAndAllAreSaved() async {
        let store = EditorStore()
        let clauses = [draft(.fileKind, fileKind: .pdf), draft(.nameContains, text: "invoice")]
        let any = makeEditor(clauses, store: store)
        any.matchesAny = true
        let all = makeEditor(clauses, store: store)

        #expect(await any.save())
        #expect(await all.save())

        let conditions = store.customRules.map(\.condition)
        #expect(conditions == [
            .any([.conformsToType("com.adobe.pdf"), .nameContains("invoice")]),
            .all([.conformsToType("com.adobe.pdf"), .nameContains("invoice")])
        ])
    }

    @Test("A clause that is not in the editor is not updated into it, nor removed from it")
    func unknownClause() {
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf), draft(.nameContains, text: "a")])
        let before = editor.conditions

        editor.update(draft(.hasTag, text: "Red"))
        editor.removeCondition(id: UUID())

        #expect(editor.conditions == before)
    }

    @Test("Removing the first of two clauses keeps the second")
    func removeFirstClause() {
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf), draft(.nameContains, text: "a")])
        let second = editor.conditions[1]

        editor.removeCondition(id: editor.conditions[0].id)

        #expect(editor.conditions == [second])
        #expect(editor.sentence == "Move files whose name contains “a” to Finance")
    }
}

@MainActor
@Suite("RuleEditor — moving a folder, and the rules that share it")
struct RuleTakeAlongEdgeTests {
    private let pdfs = customRule("pdfs", destination: "PDFs", condition: .conformsToType("com.adobe.pdf"))
    /// Named only after its folder, so it follows the folder.
    private let echo = customRule("PDFs", destination: "PDFs", condition: .nameContains("scan"))
    private let named = customRule("Receipts", destination: "pdfs", condition: .nameContains("receipt"))

    @Test("Every rule filing into the old folder is found, whatever its case")
    func leftBehindIgnoresCase() throws {
        let editor = try #require(
            RuleEditorViewModel(editing: pdfs, store: EditorStore(), neighbours: [pdfs, echo, named])
        )

        editor.destination = "Docs/PDFs"

        #expect(editor.rulesLeftBehind.map(\.id) == [echo.id, named.id])
    }

    @Test("Changing only the folder's case moves nothing, so leaves nothing behind")
    func caseOnlyChangeIsNoMove() throws {
        let editor = try #require(
            RuleEditorViewModel(editing: pdfs, store: EditorStore(), neighbours: [echo, named])
        )

        editor.destination = "pdfs"

        #expect(editor.rulesLeftBehind.isEmpty)
    }

    @Test("A folder that could not be saved leaves nothing behind to take along")
    func escapingFolderLeavesNothing() throws {
        let editor = try #require(
            RuleEditorViewModel(editing: pdfs, store: EditorStore(), neighbours: [echo, named])
        )

        editor.destination = "../Elsewhere"

        #expect(editor.rulesLeftBehind.isEmpty)
    }

    @Test("A new rule is moving from nowhere, so it leaves nothing behind")
    func newRuleLeavesNothing() {
        let editor = makeEditor([draft(.fileKind, fileKind: .pdf)], destination: "Elsewhere")

        #expect(editor.rulesLeftBehind.isEmpty)
    }

    @Test("Taken along, a name that echoed the folder follows it and a chosen one stays")
    func namesOnTheWay() async throws {
        let store = EditorStore()
        store.seed([pdfs, echo, named])
        let editor = try #require(RuleEditorViewModel(editing: pdfs, store: store, neighbours: [pdfs, echo, named]))
        editor.destination = "Docs/PDFs"

        #expect(await editor.saveTakingAlong(editor.rulesLeftBehind))

        #expect(store.customRules.map(\.destinationSubpath) == ["Docs/PDFs", "Docs/PDFs", "Docs/PDFs"])
        #expect(store.customRules.map(\.name) == ["pdfs", "Docs/PDFs", "Receipts"])
    }

    /// The rule being edited is saved first, and stays saved: saying it was
    /// not would send the person to save it again.
    @Test("A rule that cannot be taken along says the edited rule was still saved, and reloads")
    func partFailure() async throws {
        let store = EditorStore()
        store.seed([pdfs, echo, named])
        store.updatesAllowed = 2
        var reloads = 0
        let editor = try #require(
            RuleEditorViewModel(editing: pdfs, store: store, neighbours: [pdfs, echo, named]) { reloads += 1 }
        )
        editor.destination = "Docs/PDFs"

        #expect(await editor.saveTakingAlong(editor.rulesLeftBehind) == false)

        #expect(editor.validationMessage?.hasPrefix("This rule was saved, but not every other rule could be moved") == true)
        #expect(store.customRules.map(\.destinationSubpath) == ["Docs/PDFs", "Docs/PDFs", "pdfs"])
        #expect(reloads >= 1)
    }

    @Test("When the edited rule itself cannot be saved, no other rule is touched")
    func firstSaveFails() async throws {
        let store = EditorStore()
        store.seed([pdfs, echo])
        store.updatesAllowed = 0
        let editor = try #require(RuleEditorViewModel(editing: pdfs, store: store, neighbours: [echo]))
        editor.destination = "Docs/PDFs"

        #expect(await editor.saveTakingAlong([echo]) == false)

        #expect(store.updates.isEmpty)
        #expect(editor.validationMessage?.hasPrefix("The rule could not be saved") == true)
    }
}

/// Every clause the editor offers, saved and opened again: what opens must be
/// what was saved, and saving it untouched must write exactly the same rule.
@MainActor
@Suite("RuleEditor — every rule it writes, it can open and write back unchanged")
struct RuleEditorRoundTripEdgeTests {
    nonisolated static let shapes: [(String, [RuleConditionDraft])] = [
        ("kind", [draft(.fileKind, fileKind: .sourceCode)]),
        ("contains", [draft(.nameContains, text: "invoice")]),
        ("begins", [draft(.nameBeginsWith, text: "IMG_")]),
        ("ends", [draft(.nameEndsWith, text: "-final")]),
        ("one pattern", [draft(.nameMatches, text: "DSC_????")]),
        ("patterns", [draft(.nameMatches, text: "Screenshot*, Screen Shot*")]),
        ("extensions", [draft(.fileExtension, text: ".PDF, docx")]),
        ("older", [draft(.olderThan, number: 90, dateField: .added)]),
        ("newer", [draft(.newerThan, number: 1, dateField: .created)]),
        ("larger", [draft(.largerThan, number: 500)]),
        ("smaller", [draft(.smallerThan, number: 1)]),
        ("tag", [draft(.hasTag, text: "Zdjęcia")]),
        ("everything at once", [
            draft(.fileKind, fileKind: .image),
            draft(.nameBeginsWith, text: "IMG"),
            draft(.newerThan, number: 7),
            draft(.largerThan, number: 2),
            draft(.hasTag, text: "Red")
        ])
    ]

    @Test("Saved, opened and saved again, a rule is the same rule", arguments: shapes.indices)
    func roundTrip(index: Int) async throws {
        let (name, clauses) = Self.shapes[index]
        let store = EditorStore()
        let written = makeEditor(clauses, destination: "Sorted/\(name)", store: store)
        written.renameStyle = .datePrefix(field: .created)
        written.destinationStyle = .dated(field: .modified, granularity: .month)
        #expect(await written.save())
        let saved = try #require(store.customRules.first)

        let reopened = try #require(RuleEditorViewModel(editing: saved, store: store), "\(name) does not open")
        #expect(reopened.conditions.map(\.kind) == clauses.map(\.kind), "\(name)")
        #expect(await reopened.save())

        #expect(store.updates == [saved], "\(name) changed on the way back")
    }

    @Test("\"Any of these\" survives the trip too")
    func anyOfRoundTrip() async throws {
        let store = EditorStore()
        let written = makeEditor([draft(.fileKind, fileKind: .font), draft(.fileExtension, text: "woff, woff2")], store: store)
        written.matchesAny = true
        #expect(await written.save())
        let saved = try #require(store.customRules.first)

        let reopened = try #require(RuleEditorViewModel(editing: saved, store: store))
        #expect(reopened.matchesAny)
        #expect(await reopened.save())

        #expect(store.updates == [saved])
    }
}

/// Stored rules the editor must refuse to open, because opening and saving
/// them would quietly change what they match.
@Suite("RuleRoundTrip — a stored rule saving would rewrite is not opened")
struct RuleRoundTripEdgeTests {
    private func opens(_ condition: FileCondition, destination: String = "Finance") -> Bool {
        RuleRoundTrip.editableForm(for: customRule("x", destination: destination, condition: condition)) != nil
    }

    @Test(
        "Text that saving would trim, lowercase or undot is refused",
        arguments: [
            FileCondition.nameContains(" invoice "),
            .nameBeginsWith("Scan "),
            .hasTag(" Red"),
            .nameMatchesGlob(" IMG_*"),
            .pathExtensionIn(["PDF"]),
            .pathExtensionIn([".pdf"]),
            .pathExtensionIn(["tar gz"])
        ]
    )
    func rewrittenTextIsRefused(condition: FileCondition) {
        #expect(!opens(condition))
    }

    @Test(
        "A clause the editor would read as unfinished is refused",
        arguments: [
            FileCondition.nameContains(""),
            .hasTag(""),
            .pathExtensionIn([]),
            .olderThan(days: 0, field: .modified),
            .newerThan(days: -3, field: .added),
            .largerThan(bytes: 0),
            .smallerThan(bytes: -1_048_576)
        ]
    )
    func unfinishedIsRefused(condition: FileCondition) {
        #expect(!opens(condition))
    }

    @Test("A list of one clause is refused: saving would unwrap it")
    func listOfOneIsRefused() {
        #expect(!opens(.all([.nameContains("a")])))
        #expect(!opens(.any([.nameContains("a")])))
    }

    @Test("The largest whole number of megabytes a size can hold opens")
    func largestSizeOpens() {
        #expect(opens(.largerThan(bytes: 8_796_093_022_207 * 1_048_576)))
        #expect(!opens(.largerThan(bytes: .max)))
    }

    @Test("A pattern listed twice opens, and comes back listed twice")
    func repeatedPattern() throws {
        let rule = customRule("x", destination: "X", condition: .any([.nameMatchesGlob("a*"), .nameMatchesGlob("a*")]))
        let drafts = try #require(RuleRoundTrip.editableDrafts(for: rule))

        #expect(drafts.map(\.text) == ["a*, a*"])
    }

    @Test("A name in decomposed Unicode opens as it is stored")
    func decomposedName() {
        #expect(opens(.nameContains("Zdje\u{0328}cie")))
    }

    @Test("A folder that saving would tidy up, or no folder at all, is refused", arguments: ["", "Finance/", "/Finance"])
    func untidyFolderIsRefused(destination: String) {
        #expect(!opens(.nameContains("a"), destination: destination))
    }
}

/// A rule made from picked files is for those files: every clause the seed
/// drafts has to hold for every one of them, however their names are cased,
/// composed or tagged.
@Suite("RuleSeed — the draft takes every file it was made from")
struct RuleSeedEdgeTests {
    private static let image = FileTypeDescriptor(identifier: "public.jpeg", conformsTo: ["public.image", "public.data"])

    static let picks: [(String, [FileCandidate])] = [
        ("cased apart", [
            FileCandidate(relativePath: "IMG_4404.JPG", type: image),
            FileCandidate(relativePath: "img_4409.jpg", type: image)
        ]),
        ("composed apart", [
            FileCandidate(relativePath: "Zdjęcie 1.png"),
            FileCandidate(relativePath: "Zdje\u{0328}cie 2.png")
        ]),
        ("tagged apart", [
            FileCandidate(relativePath: "a.pdf", tags: ["Taxes"]),
            FileCandidate(relativePath: "b.pdf", tags: ["taxes", "Red"])
        ]),
        ("extensions cased apart", [
            FileCandidate(relativePath: "Report.PDF"),
            FileCandidate(relativePath: "summary.pdf")
        ]),
        ("double extensions", [
            FileCandidate(relativePath: "logs.tar.gz"),
            FileCandidate(relativePath: "site.tgz")
        ]),
        ("in subfolders", [
            FileCandidate(relativePath: "2025/Invoice-01.pdf"),
            FileCandidate(relativePath: "2026/Q1/Invoice-02.pdf")
        ])
    ]

    @Test("Every picked file fits the drafted rule", arguments: picks.indices)
    func everyPickFits(index: Int) throws {
        let (name, files) = Self.picks[index]
        let drafts = RuleSeed.drafts(for: files)
        let condition = try #require(RuleRoundTrip.condition(from: drafts), "\(name) drafted nothing")

        for file in files {
            #expect(condition.evaluate(file, now: Date(timeIntervalSince1970: 0)), "\(name): \(file.relativePath) is left out")
        }
    }

    @Test("Files with nothing in common the editor can say draft no clause at all")
    func nothingInCommon() {
        #expect(RuleSeed.drafts(for: [FileCandidate(relativePath: "README"), FileCandidate(relativePath: "LICENSE")]).isEmpty)
        #expect(RuleSeed.drafts(for: [FileCandidate(relativePath: ".bashrc"), FileCandidate(relativePath: ".zshrc")]).isEmpty)
        #expect(RuleSeed.drafts(for: []).isEmpty)
    }
}
