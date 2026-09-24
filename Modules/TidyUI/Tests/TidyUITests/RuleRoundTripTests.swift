import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// Records what an edit wrote back, so a round trip can be checked end to end
/// rather than only at the decomposition.
private final class RoundTripStoreSpy: SettingsStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var updated: [TidyRule] = []
    private var added: [TidyRule] = []

    var updatedRules: [TidyRule] { lock.withLock { updated } }
    var addedRules: [TidyRule] { lock.withLock { added } }

    func snapshot() async -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: lock.withLock { updated + added },
            folders: [],
            loginItem: .off
        )
    }

    func updateCustomRule(_ rule: TidyRule) async throws { lock.withLock { updated.append(rule) } }
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {
        lock.withLock { updated.append(rule) }
    }
    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws { lock.withLock { added.place(rule, placement) } }
    func addFolderRule(_ rule: TidyRule, to id: FolderID, at placement: RulePlacement) async throws {
        lock.withLock { added.place(rule, placement) }
    }

    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}
    func deleteCustomRule(id: RuleID) async throws {}
    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}
    func resetRulesToShipped() async throws {}
    func setDestinationInPlace() async throws {}
    func setDestinationFolder(at url: URL) async throws {}
    func setDestinationIsDated(_ isDated: Bool) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func folderRules(for id: FolderID) async -> [TidyRule] { [] }
    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {}
    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {}
    func folderRuleSettings(for id: FolderID) async -> [FolderRuleSetting] { [] }
    func setFolderRuleSetting(_ setting: RuleSetting, for id: FolderID) async throws {}
    func clearFolderRuleSetting(_ ruleID: RuleID, for id: FolderID) async throws {}
    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {}
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {}
    func reminderHint() async -> String? { nil }
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { .off }

    // MARK: Where one folder files
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
}

/// The gate that makes editing a saved rule safe.
///
/// The decomposition is allowed to be imperfect; the equality check is not.
/// Every case below is either "this rule comes back exactly" or "this rule is
/// refused" — there is deliberately no third answer, because the third answer is
/// a rule that quietly changed when someone opened it.
@Suite("A rule the sentence builder can hold exactly")
struct RuleRoundTripTests {
    private func rule(
        _ condition: FileCondition,
        destination: String = "Finance",
        renameStyle: RenameStyle = .keepOriginal,
        destinationStyle: DestinationStyle = .fixed,
        isBuiltIn: Bool = false,
        isEnabled: Bool = true
    ) -> TidyRule {
        TidyRule(
            id: RuleID("custom.test"),
            name: "Test",
            destinationSubpath: destination,
            condition: condition,
            isEnabled: isEnabled,
            isBuiltIn: isBuiltIn,
            renameStyle: renameStyle,
            destinationStyle: destinationStyle
        )
    }

    /// The property the whole design rests on: decompose, recompile, and the
    /// condition is the one you started with.
    private func expectRoundTrip(_ condition: FileCondition, _ comment: Comment? = nil) {
        guard let form = RuleRoundTrip.editableForm(for: rule(condition)) else {
            Issue.record("refused a rule it should hold: \(condition)")
            return
        }
        #expect(
            RuleRoundTrip.condition(from: form.drafts, matchesAny: form.matchesAny) == condition,
            comment
        )
    }

    private func expectRefused(_ rule: TidyRule, _ comment: Comment? = nil) {
        #expect(RuleRoundTrip.editableDrafts(for: rule) == nil, comment)
    }

    // MARK: Every clause the builder offers comes back

    @Test("Each kind of file survives a round trip", arguments: RuleFileKind.allCases)
    func everyFileKindRoundTrips(kind: RuleFileKind) {
        expectRoundTrip(.conformsToType(kind.typeIdentifier))
    }

    @Test("Each name clause survives a round trip")
    func nameClausesRoundTrip() {
        expectRoundTrip(.nameContains("invoice"))
        expectRoundTrip(.nameBeginsWith("Scan"))
        expectRoundTrip(.nameEndsWith("-final.pdf"))
    }

    @Test("Each date clause keeps the field it was measuring", arguments: DateField.allCases)
    func dateClausesKeepTheirField(field: DateField) {
        expectRoundTrip(.olderThan(days: 90, field: field))
        expectRoundTrip(.newerThan(days: 7, field: field))
    }

    @Test("Each size clause survives when it is a whole number of megabytes")
    func sizeClausesRoundTrip() {
        expectRoundTrip(.largerThan(bytes: 100 * 1_048_576))
        expectRoundTrip(.smallerThan(bytes: 5 * 1_048_576))
    }

    @Test("A tag and an extension list survive a round trip")
    func tagAndExtensionsRoundTrip() {
        expectRoundTrip(.hasTag("Review"))
        expectRoundTrip(.pathExtensionIn(["dmg", "pkg"]))
    }

    @Test("An extension list reads the same way every time it is opened")
    func extensionOrderIsStable() {
        // A `Set` enumerates in whatever order it likes, and the text field is
        // what the user sees. Sorting is cosmetic — `Set` equality is unmoved by
        // it, so the check above passes either way — but a field that reshuffled
        // between two openings of one rule would look like a change.
        let first = RuleRoundTrip.editableDrafts(for: rule(.pathExtensionIn(["pkg", "dmg", "iso"])))
        let second = RuleRoundTrip.editableDrafts(for: rule(.pathExtensionIn(["iso", "dmg", "pkg"])))

        #expect(first?.first?.text == "dmg, iso, pkg")
        #expect(first?.first?.text == second?.first?.text)
    }

    @Test("A flat conjunction of clauses survives whole")
    func aConjunctionRoundTrips() {
        expectRoundTrip(.all([
            .conformsToType("com.adobe.pdf"),
            .nameContains("invoice"),
            .olderThan(days: 30, field: .added)
        ]))
    }

    @Test("Everything else a rule carries survives too")
    func theWholeRuleRoundTrips() async {
        let original = rule(.nameContains("invoice"), renameStyle: .datePrefix(field: .created))
        let store = RoundTripStoreSpy()
        let editor = await RuleEditorViewModel(editing: original, store: store)
        #expect(editor != nil)

        #expect(await editor?.save() == true)

        let saved = store.updatedRules.last
        #expect(saved == original, "an untouched edit changed the rule")
    }

    // MARK: What it refuses, and why

    @Test("A name pattern survives a round trip, alone or as a list")
    func patternsRoundTrip() {
        expectRoundTrip(.nameMatchesGlob("IMG_*"))
        expectRoundTrip(.any([.nameMatchesGlob("Screenshot*"), .nameMatchesGlob("Screen Shot*")]))
        expectRoundTrip(.all([
            .conformsToType("public.image"),
            .any([.nameMatchesGlob("a*"), .nameMatchesGlob("b*")])
        ]))
    }

    @Test("A pattern with a comma in it is refused — it would come back as two")
    func aCommaInAPatternIsRefused() {
        expectRefused(rule(.nameMatchesGlob("a,b*")))
    }

    @Test("A nested condition is refused — the clause list is flat")
    func nestingIsRefused() {
        expectRefused(rule(.all([.conformsToType("public.image"), .any([.nameContains("a")])])))
        expectRefused(rule(.any([.nameMatchesGlob("a*")])))
        expectRefused(rule(.not(.nameContains("draft"))))
    }

    @Test("A uniform type the builder has no word for is refused")
    func anUnofferedTypeIsRefused() {
        // `public.data` is true of nearly every file, and the sentence builder
        // has no word for it.
        expectRefused(rule(.conformsToType("public.data")))
    }

    @Test("`isPackage` has no clause, so the rule is refused")
    func isPackageIsRefused() {
        expectRefused(rule(.isPackage))
    }

    @Test("A size that is not a whole number of megabytes is refused")
    func anAwkwardByteCountIsRefused() {
        // The number field means megabytes. 1,000,000,000 bytes comes back as
        // 953 MB — 999,292,928 bytes — so 707,072 bytes' worth of files would
        // newly match. The decomposition does not guard against this; the
        // equality check catches it, which is the whole point of the design.
        expectRefused(rule(.largerThan(bytes: 1_000_000_000)))
        expectRefused(rule(.smallerThan(bytes: 1_500_000)))
    }

    @Test("A condition matching everything is refused, not read as no conditions")
    func matchEverythingIsRefused() {
        // `.all([])` decomposes to zero clauses. Shown in the editor that is its
        // default clause, and saving would turn a sweep-everything rule into one
        // about images.
        expectRefused(rule(.all([])))
    }

    @Test(
        "A dated destination opens, whatever it dates by",
        arguments: DateField.allCases, DateGranularity.allCases
    )
    func aDatedDestinationOpens(field: DateField, granularity: DateGranularity) {
        let dated = rule(
            .nameContains("screenshot"),
            destinationStyle: .dated(field: field, granularity: granularity)
        )
        #expect(RuleRoundTrip.editableDrafts(for: dated) != nil)
    }

    @Test("\"Any of these\" survives a round trip, a pattern list inside it too")
    func anyOfRoundTrips() {
        expectRoundTrip(.any([
            .conformsToType("public.font"),
            .pathExtensionIn(["ttf", "woff"])
        ]))
        expectRoundTrip(.any([.nameContains("a"), .nameContains("b")]))
        expectRoundTrip(.any([
            .nameContains("invoice"),
            .any([.nameMatchesGlob("INV-*"), .nameMatchesGlob("BILL-*")])
        ]))
    }

    @Test("An \"any\" rule opens as one, and is saved back as one")
    func anyOfIsSavedAsAny() async {
        let original = rule(.any([.conformsToType("public.source-code"), .pathExtensionIn(["json"])]))
        let store = RoundTripStoreSpy()
        let editor = await RuleEditorViewModel(editing: original, store: store)

        #expect(await editor?.matchesAny == true)
        #expect(await editor?.save() == true)
        #expect(store.updatedRules.last == original)
    }

    @Test("Every rule the list ships with opens in the editor", arguments: ShippedRules.all)
    func everyShippedRuleOpens(rule: TidyRule) {
        #expect(RuleRoundTrip.editableDrafts(for: rule) != nil, "\(rule.id.rawValue) does not open")
    }

    @Test("A dated destination is saved back as it was")
    func aDatedDestinationSurvivesSaving() async {
        let original = rule(
            .nameContains("screenshot"),
            destinationStyle: .dated(field: .added, granularity: .year)
        )
        let store = RoundTripStoreSpy()
        let editor = await RuleEditorViewModel(editing: original, store: store)

        #expect(await editor?.save() == true)
        #expect(store.updatedRules.last == original)
    }

    @Test("A renaming style the picker cannot show is refused")
    func anUnofferedRenameStyleIsRefused() {
        // The picker's tags are `offeredRenameStyles`. A selection with no
        // matching tag shows nothing, and saving would silently pick the first.
        #expect(!RuleEditorViewModel.offeredRenameStyles.contains(.datePrefix(field: .modified)))
        expectRefused(rule(.nameContains("a"), renameStyle: .datePrefix(field: .modified)))
    }

    @Test("A destination that saving would rewrite is refused")
    func aDestinationSavingWouldChangeIsRefused() {
        // `save()` sanitises, so a stored form that differs from its sanitised
        // form would be changed by the act of opening and saving.
        expectRefused(rule(.nameContains("a"), destination: "Finance/../Elsewhere"))
        expectRefused(rule(.nameContains("a"), destination: " Finance / Invoices "))
    }

    @Test("A built-in's conditions are fixed, so it is never editable")
    func aBuiltInIsRefused() {
        expectRefused(rule(.nameContains("a"), isBuiltIn: true))
    }

    // MARK: The rules this app actually ships

    @Test("Every example rule is editable")
    func everyExampleIsOffered() {
        for rule in ExampleRules.all {
            #expect(
                RuleRoundTrip.editableDrafts(for: rule) != nil,
                "\(rule.id.rawValue) should be editable"
            )
        }
    }

    @Test("The archive sweep is refused, which is the case that would have hurt most")
    func theArchiveSweepIsRefused() {
        // It is added to a folder profile by a toggle and renders in the same
        // list the Edit button sits on. Its condition matches everything.
        expectRefused(KindRules.desktopArchive())
    }

    @Test("The fixed rules planners and previews use are never editable")
    func noBuiltInCategoryIsEditable() {
        for rule in KindRules.defaultRules {
            #expect(
                RuleRoundTrip.editableDrafts(for: rule) == nil,
                "\(rule.id.rawValue) should not be editable"
            )
        }
    }
}

@MainActor
@Suite("Editing a rule that already exists")
struct RuleEditingTests {
    private let existing = TidyRule(
        id: RuleID("custom.invoices"),
        name: "Invoices",
        destinationSubpath: "Finance/Invoices",
        condition: .all([
            .conformsToType("com.adobe.pdf"),
            .nameContains("invoice")
        ]),
        isEnabled: false,
        renameStyle: .datePrefix(field: .created)
    )

    private func openEditor(
        _ rule: TidyRule,
        store: RoundTripStoreSpy = RoundTripStoreSpy()
    ) -> (RuleEditorViewModel, RoundTripStoreSpy)? {
        guard let opened = RuleEditorViewModel(editing: rule, store: store) else { return nil }
        return (opened, store)
    }

    @Test("The editor opens showing the rule that is there")
    func opensOnTheStoredRule() throws {
        let (editor, _) = try #require(openEditor(existing))

        #expect(editor.isEditing)
        #expect(editor.destination == "Finance/Invoices")
        #expect(editor.name == "Invoices")
        #expect(editor.renameStyle == .datePrefix(field: .created))
        #expect(editor.conditions.count == 2)
        #expect(editor.conditions[0].kind == .fileKind)
        #expect(editor.conditions[0].fileKind == .pdf)
        #expect(editor.conditions[1].kind == .nameContains)
        #expect(editor.conditions[1].text == "invoice")
    }

    @Test("Saving without touching anything leaves the rule exactly as it was")
    func anUntouchedEditChangesNothing() async throws {
        let (editor, store) = try #require(openEditor(existing))

        #expect(await editor.save())

        #expect(store.updatedRules == [existing])
        #expect(store.addedRules.isEmpty, "an edit must not add a second rule")
    }

    @Test("An edited rule keeps its identity, so it keeps its priority")
    func identityIsPreserved() async throws {
        let (editor, store) = try #require(openEditor(existing))
        editor.destination = "Finance/Bills"

        #expect(await editor.save())

        // Order is priority. A fresh id would send the rule to the end of the
        // list and quietly change which of two rules claims a file.
        #expect(store.updatedRules.last?.id == existing.id)
        #expect(store.updatedRules.last?.destinationSubpath == "Finance/Bills")
    }

    @Test("A rule that was switched off stays switched off")
    func enablementIsPreserved() async throws {
        let (editor, store) = try #require(openEditor(existing))
        editor.destination = "Finance/Bills"

        #expect(await editor.save())

        // Nothing on this screen says whether a rule is on. A rule that switched
        // itself on because it was edited would be the app deciding something
        // nobody asked it to.
        #expect(store.updatedRules.last?.isEnabled == false)
    }

    @Test("Changing the clauses changes the rule's condition and nothing else")
    func clausesCanBeChanged() async throws {
        let (editor, store) = try #require(openEditor(existing))
        var clause = editor.conditions[1]
        clause.kind = .nameBeginsWith
        clause.text = "INV-"
        editor.update(clause)

        #expect(await editor.save())

        let saved = try #require(store.updatedRules.last)
        #expect(saved.condition == .all([
            .conformsToType("com.adobe.pdf"),
            .nameBeginsWith("INV-")
        ]))
        #expect(saved.name == existing.name)
        #expect(saved.renameStyle == existing.renameStyle)
    }

    @Test("A name that only echoed the destination follows the destination again")
    func aDefaultedNameStaysDefaulted() async throws {
        let named = TidyRule(
            id: RuleID("custom.a"),
            name: "Finance",
            destinationSubpath: "Finance",
            condition: .nameContains("invoice")
        )
        let (editor, store) = try #require(openEditor(named))

        // It was never a name the user typed — it was the placeholder's promise
        // that the name defaults to the folder. Editing the folder should carry
        // it, not strand the old one.
        #expect(editor.name.isEmpty)
        editor.destination = "Legal"
        #expect(await editor.save())

        #expect(store.updatedRules.last?.name == "Legal")
    }

    @Test("A name the user actually typed is kept as it is")
    func aRealNameSurvives() async throws {
        let (editor, store) = try #require(openEditor(existing))
        editor.destination = "Legal"

        #expect(await editor.save())

        #expect(store.updatedRules.last?.name == "Invoices")
    }

    @Test("The same validation applies to an edit as to a new rule")
    func validationStillApplies() async throws {
        let (editor, store) = try #require(openEditor(existing))
        editor.destination = "../Elsewhere"

        #expect(await editor.save() == false)

        #expect(editor.validationMessage != nil)
        #expect(store.updatedRules.isEmpty, "a refused edit must write nothing")
    }

    @Test("Clearing every clause is refused, as it would claim every file")
    func anEmptyRuleIsRefused() async throws {
        let (editor, store) = try #require(openEditor(existing))
        for clause in editor.conditions {
            var emptied = clause
            emptied.kind = .nameContains
            emptied.text = ""
            editor.update(emptied)
        }

        #expect(await editor.save() == false)
        #expect(store.updatedRules.isEmpty)
    }

    @Test("A rule the builder cannot hold cannot be opened at all")
    func anUnrepresentableRuleHasNoEditor() {
        // Failable rather than lenient: there is no way to construct an editor
        // that would try to write one of these back.
        #expect(openEditor(KindRules.desktopArchive()) == nil)
        #expect(openEditor(KindRules.images) == nil)
    }

    @Test("Moving a rule's folder names the rules left sharing the old one")
    func movingAFolderFindsNeighbours() async throws {
        let pdfs = KindRules.editableRules.first { $0.id == KindRules.pdfs.id }!
        let invoices = TidyRule(
            id: RuleID("custom.invoices"),
            name: "Invoices",
            destinationSubpath: "pdfs",
            condition: .nameContains("invoice")
        )
        let unrelated = TidyRule(
            id: RuleID("custom.other"),
            name: "Other",
            destinationSubpath: "Elsewhere",
            condition: .nameContains("other")
        )
        let store = RoundTripStoreSpy()
        let editor = try #require(
            RuleEditorViewModel(editing: pdfs, store: store, neighbours: [pdfs, invoices, unrelated])
        )

        #expect(editor.rulesLeftBehind.isEmpty, "nothing moves until the folder changes")
        editor.destination = "Docs/PDF"
        #expect(editor.rulesLeftBehind.map(\.id) == [invoices.id])

        #expect(await editor.saveTakingAlong(editor.rulesLeftBehind))
        #expect(store.updatedRules.map(\.destinationSubpath) == ["Docs/PDF", "Docs/PDF"])
        #expect(store.updatedRules.last?.name == "Invoices")
    }

    /// In English every kind is named what its folder is called. That is the
    /// kind's name, not a default the folder filled in, so moving the folder
    /// must not rename it.
    @Test("A kind keeps its name when its folder moves")
    func aKindKeepsItsName() async throws {
        var images = try #require(KindRules.editableRules.first { $0.id == KindRules.images.id })
        images.name = "Images"
        let store = RoundTripStoreSpy()
        let editor = try #require(RuleEditorViewModel(editing: images, store: store))

        #expect(editor.name == "Images")
        editor.destination = "Media/Pictures"
        #expect(await editor.save())
        #expect(store.updatedRules.last?.name == "Images")
    }

    @Test("A new rule is still added rather than updated")
    func writingANewRuleIsUnchanged() async {
        let store = RoundTripStoreSpy()
        let editor = RuleEditorViewModel(store: store)
        editor.destination = "Finance"
        var clause = editor.conditions[0]
        clause.kind = .nameContains
        clause.text = "invoice"
        editor.update(clause)

        #expect(await editor.save())

        #expect(!editor.isEditing)
        #expect(store.addedRules.count == 1)
        #expect(store.updatedRules.isEmpty)
    }

    @Test("A folder's own rule is updated in that folder, not globally")
    func aFolderRuleIsUpdatedInPlace() async throws {
        let store = RoundTripStoreSpy()
        let editor = try #require(
            RuleEditorViewModel(
                editing: existing,
                store: store,
                folderID: FolderID(),
                folderName: "Downloads"
            )
        )
        editor.destination = "Finance/Bills"

        #expect(await editor.save())

        #expect(store.updatedRules.count == 1)
        #expect(store.addedRules.isEmpty)
        #expect(editor.scopeDescription.contains("Downloads"))
    }
}

extension RoundTripStoreSpy {
    func tidyAccess() async -> TidyAccess { .unlocked }
}
