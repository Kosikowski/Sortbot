import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// A settings store with one switch per kind of write, so a test can refuse
/// exactly the write it is about and let the rest through.
private final class SettingsEdgeStore: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    private var stored: SettingsSnapshot
    private var ownRules: [FolderID: [TidyRule]] = [:]
    private var overrides: [FolderID: [RuleID: RuleSetting]] = [:]
    private var destinations: [FolderID: DestinationSetting?] = [:]
    private var _orders: [[RuleID]] = []
    private var _deleted: [RuleID] = []

    var access: TidyAccess = .free(remaining: 2)
    var failing: Set<String> = []
    var loginItemThrows = false

    init(rules: [TidyRule] = [], folders: [FolderSummary] = []) {
        stored = SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: rules,
            folders: folders,
            loginItem: .off
        )
    }

    var orders: [[RuleID]] { lock.withLock { _orders } }
    var deleted: [RuleID] { lock.withLock { _deleted } }
    var customRules: [TidyRule] { lock.withLock { stored.customRules } }
    var folders: [FolderSummary] { lock.withLock { stored.folders } }

    func setOwnRules(_ rules: [TidyRule], for id: FolderID) { lock.withLock { ownRules[id] = rules } }
    func setOverride(_ setting: RuleSetting, for id: FolderID) {
        lock.withLock { overrides[id, default: [:]][setting.id] = setting }
    }

    private func check(_ write: String) throws {
        if failing.contains(write) { throw Failure.scripted }
    }

    func snapshot() async -> SettingsSnapshot { lock.withLock { stored } }
    func tidyAccess() async -> TidyAccess { access }

    func setOptions(_ options: TidyOptions) async throws {
        try check("options")
        lock.withLock { stored.options = options }
    }

    func setExclusions(_ exclusions: ExclusionPolicy) async throws {
        try check("exclusions")
        lock.withLock { stored.exclusions = exclusions }
    }

    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        try check("addCustomRule")
        lock.withLock {
            switch placement {
            case .last: stored.customRules.append(rule)
            case .first: stored.customRules.insert(rule, at: 0)
            }
        }
    }

    func setCustomRuleOrder(_ ids: [RuleID]) async throws {
        try check("order")
        lock.withLock {
            _orders.append(ids)
            stored.customRules = ids.compactMap { id in stored.customRules.first { $0.id == id } }
        }
    }

    func updateCustomRule(_ rule: TidyRule) async throws {
        try check("updateCustomRule")
        lock.withLock {
            guard let index = stored.customRules.firstIndex(where: { $0.id == rule.id }) else { return }
            stored.customRules[index] = rule
        }
    }

    func deleteCustomRule(id: RuleID) async throws {
        try check("deleteCustomRule")
        lock.withLock {
            _deleted.append(id)
            stored.customRules.removeAll { $0.id == id }
        }
    }

    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {
        try check("enabled")
        lock.withLock {
            guard let index = stored.customRules.firstIndex(where: { $0.id == id }) else { return }
            stored.customRules[index].isEnabled = isEnabled
        }
    }

    func resetRulesToShipped() async throws { try check("reset") }
    func setDestinationInPlace() async throws { try check("destination") }
    func setDestinationFolder(at url: URL) async throws { try check("destination") }
    func setDestinationIsDated(_ isDated: Bool) async throws { try check("destination") }

    func forgetFolder(id: FolderID) async throws {
        try check("forget")
        lock.withLock { stored.folders.removeAll { $0.id == id } }
    }

    func folderRules(for id: FolderID) async -> [TidyRule] { lock.withLock { ownRules[id] ?? [] } }

    func folderRuleSettings(for id: FolderID) async -> [FolderRuleSetting] {
        lock.withLock {
            let changed = overrides[id] ?? [:]
            return stored.customRules.map { rule in
                let global = RuleSetting(
                    id: rule.id,
                    name: rule.name,
                    isEnabled: rule.isEnabled,
                    destinationSubpath: rule.destinationSubpath
                )
                return FolderRuleSetting(setting: changed[rule.id] ?? global, isOverridden: changed[rule.id] != nil)
            }
        }
    }

    func setFolderRuleSetting(_ setting: RuleSetting, for id: FolderID) async throws {
        try check("ruleSetting")
        lock.withLock { overrides[id, default: [:]][setting.id] = setting }
    }

    func clearFolderRuleSetting(_ ruleID: RuleID, for id: FolderID) async throws {
        try check("ruleSetting")
        lock.withLock { overrides[id]?[ruleID] = nil }
    }

    func addFolderRule(_ rule: TidyRule, to id: FolderID, at placement: RulePlacement) async throws {
        try check("folderRule")
        lock.withLock { ownRules[id, default: []].append(rule) }
    }

    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {
        try check("folderRule")
        lock.withLock {
            guard let index = ownRules[id]?.firstIndex(where: { $0.id == rule.id }) else { return }
            ownRules[id]?[index] = rule
        }
    }

    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {
        try check("folderRule")
        lock.withLock { ownRules[id]?.removeAll { $0.id == ruleID } }
    }

    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {
        try check("folderRule")
        lock.withLock {
            let rules = ownRules[id] ?? []
            ownRules[id] = ids.compactMap { wanted in rules.first { $0.id == wanted } }
        }
    }

    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws { try check("watch") }
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws { try check("schedule") }

    func folderDestination(for id: FolderID) async -> FolderDestination {
        lock.withLock {
            guard let setting = destinations[id] else { return .followingGlobal }
            return FolderDestination(setting: setting)
        }
    }

    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {
        try check("folderDestination")
        lock.withLock { destinations[id] = .some(setting) }
    }

    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {
        try check("folderDestination")
        lock.withLock { destinations[id] = .some(.folder(id: FolderID(), isDated: false)) }
    }

    func reminderHint() async -> String? { nil }

    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState {
        if loginItemThrows { throw Failure.scripted }
        return LoginItemState(isOn: isEnabled)
    }
}

private func rule(_ name: String, to destination: String? = nil) -> TidyRule {
    TidyRule(
        id: RuleID("custom.\(name)"),
        name: name,
        destinationSubpath: destination ?? name,
        condition: .nameContains(name)
    )
}

private func downloads(_ id: FolderID = FolderID()) -> FolderSummary {
    FolderSummary(id: id, displayName: "Downloads", path: "/Users/tester/Downloads", hasLostAccess: false)
}

@MainActor
private func settings(_ store: SettingsEdgeStore) async -> SettingsViewModel {
    SettingsViewModel(store: store, snapshot: await store.snapshot())
}

@MainActor
@Suite("SettingsViewModel — the rule list at its ends")
struct SettingsRuleListEdgeTests {
    private let rules = [rule("a"), rule("b"), rule("c")]

    @Test("The first rule dragged to the end becomes the last to be checked")
    func firstToLast() async {
        let store = SettingsEdgeStore(rules: rules)
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet(integer: 0), toOffset: 3)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["b", "c", "a"])
        #expect(store.orders == [[RuleID("custom.b"), RuleID("custom.c"), RuleID("custom.a")]])
    }

    @Test("The last rule dragged to the top is checked first")
    func lastToFirst() async {
        let store = SettingsEdgeStore(rules: rules)
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet(integer: 2), toOffset: 0)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["c", "a", "b"])
        #expect(store.customRules.map(\.name) == ["c", "a", "b"])
    }

    @Test("Several rules dragged together keep their order among themselves")
    func severalTogether() async {
        let store = SettingsEdgeStore(rules: rules + [rule("d")])
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet([0, 2]), toOffset: 4)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["b", "d", "a", "c"])
    }

    @Test("A reorder the store refuses shows the order it kept, and says so")
    func refusedReorder() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["order"]
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet(integer: 0), toOffset: 3)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["a", "b", "c"])
        #expect(viewModel.warning?.hasPrefix("That change could not be saved") == true)
    }

    @Test("Deleting the last rule leaves an empty list, here and in the store")
    func deleteTheLastRule() async {
        let store = SettingsEdgeStore(rules: [rule("only")])
        let viewModel = await settings(store)

        await viewModel.deleteCustomRule(id: RuleID("custom.only"))

        #expect(viewModel.snapshot.customRules.isEmpty)
        #expect(store.customRules.isEmpty)
        #expect(viewModel.knownFolders.isEmpty)
        #expect(viewModel.warning == nil)
    }

    @Test("A delete the store refuses puts the rule back, and says so")
    func refusedDelete() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["deleteCustomRule"]
        let viewModel = await settings(store)

        await viewModel.deleteCustomRule(id: RuleID("custom.b"))

        #expect(viewModel.snapshot.customRules.map(\.name) == ["a", "b", "c"])
        #expect(viewModel.warning != nil)
    }

    @Test("Switching on a rule that is not in the list writes nothing")
    func enableUnknownRule() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["enabled"]
        let viewModel = await settings(store)

        await viewModel.setCustomRuleEnabled(true, id: RuleID("custom.gone"))

        // A write would have been refused, and said so.
        #expect(viewModel.warning == nil)
    }

    @Test("A restore the store refuses says so, and shows the list it still has")
    func refusedRestore() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["reset"]
        let viewModel = await settings(store)

        await viewModel.resetRulesToShipped()

        #expect(viewModel.warning != nil)
        #expect(viewModel.snapshot.customRules.map(\.name) == ["a", "b", "c"])
    }
}

@MainActor
@Suite("SettingsViewModel — the editors it hands out")
struct SettingsEditorFactoryTests {
    @Test("A new rule's editor offers the folders in use, and its save shows in the list")
    func newRuleEditor() async {
        let store = SettingsEdgeStore(rules: [rule("a", to: "Finance"), rule("b", to: "finance")])
        let viewModel = await settings(store)

        let editor = viewModel.makeRuleEditor()
        #expect(editor.knownFolders == ["Finance"])
        #expect(!editor.canChooseScope)

        editor.destination = "Photos"
        editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .fileKind))
        #expect(await editor.save())

        #expect(viewModel.snapshot.customRules.map(\.destinationSubpath) == ["Finance", "finance", "Photos"])
    }

    @Test("An existing rule's editor knows the rules sharing its folder, and its save shows in the list")
    func existingRuleEditor() async throws {
        let invoices = rule("invoices", to: "Finance")
        let receipts = rule("receipts", to: "Finance")
        let store = SettingsEdgeStore(rules: [invoices, receipts])
        let viewModel = await settings(store)

        let editor = try #require(viewModel.makeRuleEditor(editing: invoices))
        editor.destination = "Money"
        #expect(editor.rulesLeftBehind.map(\.id) == [receipts.id])

        #expect(await editor.save())
        #expect(viewModel.snapshot.customRules.first?.destinationSubpath == "Money")
    }

    @Test("A rule the editor cannot hold gets no editor")
    func unholdableRule() async {
        let odd = TidyRule(id: RuleID("custom.odd"), name: "Odd", destinationSubpath: "Odd", condition: .isPackage)
        let viewModel = await settings(SettingsEdgeStore(rules: [odd]))

        #expect(viewModel.makeRuleEditor(editing: odd) == nil)
    }

    @Test("A folder's settings open on that folder and its rule, and a change there shows here")
    func profileEditor() async throws {
        let id = FolderID()
        let store = SettingsEdgeStore(folders: [downloads(id)])
        let viewModel = await settings(store)
        let own = rule("local")
        store.setOwnRules([own], for: id)

        let profile = viewModel.makeProfileEditor(for: downloads(id), opening: own.id)
        #expect(profile.id == id)
        #expect(profile.displayName == "Downloads")
        await profile.load()
        #expect(profile.takeRuleToOpen()?.isEditing == true)

        // Changed behind the window's back, and picked up because the
        // folder's settings changed something and the window reloaded.
        try await store.addCustomRule(rule("added elsewhere"))
        await profile.setWatching(true)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["added elsewhere"])
    }

    @Test("What the free tidies stand at is unknown until asked, then what the store says")
    func tidyAccess() async {
        let store = SettingsEdgeStore()
        let viewModel = await settings(store)
        #expect(viewModel.tidyAccess == nil)

        await viewModel.refreshTidyAccess()
        #expect(viewModel.tidyAccess == .free(remaining: 2))

        store.access = .exhausted
        await viewModel.refreshTidyAccess()
        #expect(viewModel.tidyAccess == .exhausted)
    }
}

@MainActor
@Suite("SettingsViewModel — folders, exclusions and switches")
struct SettingsFolderEdgeTests {
    @Test("Forgetting a folder that is not where tidies go needs no reload")
    func forgetOrdinaryFolder() async {
        let kept = downloads()
        let forgotten = FolderSummary(id: FolderID(), displayName: "Desktop", path: "/Users/tester/Desktop", hasLostAccess: false)
        let store = SettingsEdgeStore(folders: [kept, forgotten])
        let viewModel = await settings(store)

        await viewModel.forgetFolder(id: forgotten.id)

        #expect(viewModel.snapshot.folders == [kept])
        #expect(store.folders == [kept])
    }

    @Test("A forget the store refuses puts the folder back, and says so")
    func refusedForget() async {
        let folder = downloads()
        let store = SettingsEdgeStore(folders: [folder])
        store.failing = ["forget"]
        let viewModel = await settings(store)

        await viewModel.forgetFolder(id: folder.id)

        #expect(viewModel.snapshot.folders == [folder])
        #expect(viewModel.warning != nil)
    }

    @Test("A switch the store refuses snaps back, and the next that works clears the warning")
    func refusedSwitchThenAccepted() async {
        let store = SettingsEdgeStore()
        store.failing = ["options"]
        let viewModel = await settings(store)

        await viewModel.setRemovesEmptiedFolders(true)
        #expect(!viewModel.snapshot.options.removesEmptiedFolders)
        #expect(viewModel.warning != nil)

        store.failing = []
        await viewModel.setRemovesEmptiedFolders(true)
        #expect(viewModel.snapshot.options.removesEmptiedFolders)
        #expect(viewModel.warning == nil)
    }

    @Test("A pinned tag is kept without the spaces around it")
    func pinnedTagIsTrimmed() async {
        let viewModel = await settings(SettingsEdgeStore())

        await viewModel.setPinnedTag("  Keep \n")

        #expect(viewModel.snapshot.exclusions.pinnedTag == "Keep")
    }

    @Test("A pattern typed with spaces around it is the same pattern as without")
    func patternIsTrimmed() async {
        let viewModel = await settings(SettingsEdgeStore())

        await viewModel.addIgnoredPattern("*.tmp")
        await viewModel.addIgnoredPattern("  *.tmp  ")

        #expect(viewModel.snapshot.exclusions.ignoredNameGlobs == ["*.tmp"])
    }

    @Test("A path of spaces is never added: it would stop every tidy")
    func blankPath() async {
        let store = SettingsEdgeStore()
        let viewModel = await settings(store)

        await viewModel.addIgnoredPath(" \n ")

        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths.isEmpty)
    }

    private func folder(_ path: String) -> FolderSummary {
        FolderSummary(id: FolderID(), displayName: URL(filePath: path).lastPathComponent, path: path, hasLostAccess: false)
    }

    @Test("A folder whose name only begins the same is not the folder the file is in")
    func sharedPrefixIsNotInside() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Downloads/a.pdf"),
            in: [folder("/Users/tester/Down")]
        )

        #expect(path == "a.pdf")
    }

    @Test("A remembered folder dropped in whole is kept by its name")
    func knownFolderItself() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Downloads"),
            in: [folder("/Users/tester/Downloads")]
        )

        #expect(path == "Downloads")
    }

    @Test("A path with dots in it is measured once they are resolved")
    func dottedPath() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Downloads/Taxes/../Receipts/r.pdf"),
            in: [folder("/Users/tester/Downloads/")]
        )

        #expect(path == "Receipts/r.pdf")
    }

    @Test("A folder named in another script finds the files inside it")
    func unicodeFolder() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Zdjęcia/Wakacje/plaża.jpg"),
            in: [folder("/Users/tester/Zdjęcia")]
        )

        #expect(path == "Wakacje/plaża.jpg")
    }

    @Test("The dated folder is named for the day where the reader is, across a year's end")
    func datedExampleFollowsTheTimeZone() throws {
        // 23:30 on New Year's Eve in London is already New Year's Day in Auckland.
        let instant = try Date("2026-12-31T23:30:00Z", strategy: .iso8601)
        var london = Calendar(identifier: .gregorian)
        london.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        var auckland = Calendar(identifier: .gregorian)
        auckland.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))

        #expect(SettingsViewModel.datedFolderExample(now: instant, calendar: london) == "Tidied 2026-12-31")
        #expect(SettingsViewModel.datedFolderExample(now: instant, calendar: auckland) == "Tidied 2027-01-01")
    }
}

@MainActor
@Suite("FolderProfileViewModel — writes refused, and rules that are not there")
struct FolderProfileEdgeTests {
    private let id = FolderID()

    private func profile(
        _ store: SettingsEdgeStore,
        onChange: @escaping @MainActor () async -> Void = {}
    ) async -> FolderProfileViewModel {
        let viewModel = FolderProfileViewModel(folder: downloads(id), store: store, onChange: onChange)
        await viewModel.load()
        return viewModel
    }

    @Test("A folder with rules of its own and changes to the main list says both")
    func summaryWithBoth() async {
        let store = SettingsEdgeStore(rules: [rule("pdfs")])
        store.setOwnRules([rule("a"), rule("b")], for: id)
        store.setOverride(RuleSetting(id: RuleID("custom.pdfs"), name: "pdfs", isEnabled: false, destinationSubpath: "pdfs"), for: id)
        let viewModel = await profile(store)

        #expect(viewModel.summary == "Downloads adds 2 rules of its own and changes 1 rule from the main list.")
    }

    @Test("One rule of its own and one change reads in the singular, both times")
    func summaryWithOneOfEach() async {
        let store = SettingsEdgeStore(rules: [rule("pdfs")])
        store.setOwnRules([rule("a")], for: id)
        store.setOverride(RuleSetting(id: RuleID("custom.pdfs"), name: "pdfs", isEnabled: false, destinationSubpath: "pdfs"), for: id)
        let viewModel = await profile(store)

        #expect(viewModel.summary == "Downloads adds 1 rule of its own and changes 1 rule from the main list.")
    }

    @Test("A rule that is not in the main list is neither switched nor pointed anywhere")
    func unknownMainListRule() async {
        let store = SettingsEdgeStore(rules: [rule("pdfs")])
        store.failing = ["ruleSetting"]
        var changes = 0
        let viewModel = await profile(store) { changes += 1 }

        await viewModel.setRuleEnabled(false, id: RuleID("custom.gone"))
        await viewModel.setRuleDestination("Elsewhere", id: RuleID("custom.gone"))

        #expect(viewModel.message == nil)
        #expect(changes == 0)
        #expect(viewModel.destination(forRule: RuleID("custom.gone")) == nil)
    }

    @Test("A folder typed with spaces and a trailing slash is stored tidied up")
    func ruleDestinationIsTidied() async {
        let store = SettingsEdgeStore(rules: [rule("pdfs")])
        let viewModel = await profile(store)

        await viewModel.setRuleDestination("  Docs/PDFs/ ", id: RuleID("custom.pdfs"))

        #expect(viewModel.destination(forRule: RuleID("custom.pdfs")) == "Docs/PDFs")
        #expect(viewModel.overriddenRuleCount == 1)
    }

    @Test("A reset the store refuses says so, and the rule stays as this folder had it")
    func refusedReset() async {
        let store = SettingsEdgeStore(rules: [rule("pdfs")])
        store.setOverride(RuleSetting(id: RuleID("custom.pdfs"), name: "pdfs", isEnabled: false, destinationSubpath: "pdfs"), for: id)
        store.failing = ["ruleSetting"]
        let viewModel = await profile(store)

        await viewModel.resetRule(id: RuleID("custom.pdfs"))

        #expect(viewModel.message?.hasPrefix("That rule could not be changed") == true)
        #expect(viewModel.overriddenRuleCount == 1)
    }

    @Test("A destination folder the store refuses says so, and the folder goes on following the global setting")
    func refusedDestinationFolder() async {
        let store = SettingsEdgeStore()
        store.failing = ["folderDestination"]
        var changes = 0
        let viewModel = await profile(store) { changes += 1 }

        await viewModel.setDestinationFolder(at: URL(filePath: "/Users/tester/Sorted"))

        #expect(viewModel.message?.hasPrefix("That folder could not be set as the destination") == true)
        #expect(viewModel.destination.followsGlobal)
        #expect(changes == 1)
    }

    @Test("A folder that follows the global setting, or files in place, has no wrapper to date")
    func datingWithNoFolder() async {
        let store = SettingsEdgeStore()
        store.failing = ["folderDestination"]
        let viewModel = await profile(store)

        await viewModel.setDestinationIsDated(true)
        #expect(viewModel.message == nil)

        store.failing = []
        await viewModel.setDestinationInPlace()
        store.failing = ["folderDestination"]
        await viewModel.setDestinationIsDated(true)
        #expect(viewModel.message == nil)
        #expect(viewModel.destination.setting == .inPlace)
    }

    @Test("Switching an own rule the store refuses says so and shows it as stored")
    func refusedOwnRuleSwitch() async {
        let store = SettingsEdgeStore()
        store.setOwnRules([rule("a")], for: id)
        store.failing = ["folderRule"]
        let viewModel = await profile(store)

        await viewModel.setOwnRuleEnabled(false, id: RuleID("custom.a"))

        #expect(viewModel.message?.hasPrefix("That rule could not be changed") == true)
        #expect(viewModel.rules.first?.isEnabled == true)
    }

    @Test("Switching an own rule that is not there writes nothing")
    func unknownOwnRule() async {
        let store = SettingsEdgeStore()
        store.failing = ["folderRule"]
        var changes = 0
        let viewModel = await profile(store) { changes += 1 }

        await viewModel.setOwnRuleEnabled(false, id: RuleID("custom.gone"))

        #expect(viewModel.message == nil)
        #expect(changes == 0)
    }

    @Test("Own rules dragged from one end to the other are checked in that order")
    func ownRulesToTheEnds() async {
        let store = SettingsEdgeStore()
        store.setOwnRules([rule("a"), rule("b"), rule("c")], for: id)
        let viewModel = await profile(store)

        await viewModel.moveOwnRules(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(viewModel.rules.map(\.name) == ["b", "c", "a"])

        await viewModel.moveOwnRules(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(viewModel.rules.map(\.name) == ["a", "b", "c"])
    }

    @Test("A reorder the store refuses shows the order it kept, and says so")
    func refusedOwnReorder() async {
        let store = SettingsEdgeStore()
        store.setOwnRules([rule("a"), rule("b")], for: id)
        store.failing = ["folderRule"]
        let viewModel = await profile(store)

        await viewModel.moveOwnRules(fromOffsets: IndexSet(integer: 0), toOffset: 2)

        #expect(viewModel.rules.map(\.name) == ["a", "b"])
        #expect(viewModel.message?.hasPrefix("That rule could not be changed") == true)
    }

    @Test("Deleting its last own rule leaves the folder on the global rules")
    func deleteLastOwnRule() async {
        let store = SettingsEdgeStore()
        store.setOwnRules([rule("a")], for: id)
        let viewModel = await profile(store)

        await viewModel.deleteRule(RuleID("custom.a"))

        #expect(viewModel.hasNoOwnRules)
        #expect(viewModel.summary == "Downloads uses the global rules.")
    }

    @Test("A sweep the store refuses says so and stays as it was")
    func refusedSweep() async {
        let store = SettingsEdgeStore()
        store.failing = ["folderRule"]
        let viewModel = await profile(store)

        await viewModel.setArchiveSweep(true)

        #expect(!viewModel.hasArchiveSweep)
        #expect(viewModel.message?.hasPrefix("The archive sweep could not be changed") == true)
    }

    @Test("Taking up the login offer when the system refuses outright says so")
    func loginOfferThrows() async {
        let store = SettingsEdgeStore()
        store.loginItemThrows = true
        let viewModel = await profile(store)
        await viewModel.setWatching(true)
        #expect(viewModel.launchAtLoginOffer != nil)

        await viewModel.acceptLaunchAtLoginOffer()

        #expect(viewModel.launchAtLoginOffer == nil)
        #expect(viewModel.message?.hasPrefix("Could not change the login item") == true)
    }

    @Test("A rule asked for that this folder has nowhere opens nothing and says nothing")
    func ruleToOpenIsGone() async {
        let store = SettingsEdgeStore()
        let viewModel = FolderProfileViewModel(folder: downloads(id), store: store, opening: RuleID("custom.gone"))
        await viewModel.load()

        #expect(viewModel.takeRuleToOpen() == nil)
        #expect(viewModel.message == nil)
        #expect(viewModel.highlightedRule == nil)
    }

    @Test("An own rule edited here is saved to this folder, and the folder reloads")
    func editingAnOwnRule() async throws {
        let store = SettingsEdgeStore(rules: [rule("pdfs", to: "PDFs")])
        store.setOwnRules([rule("a", to: "Local")], for: id)
        var changes = 0
        let viewModel = await profile(store) { changes += 1 }

        let own = try #require(viewModel.rules.first)
        let editor = try #require(viewModel.makeRuleEditor(editing: own))
        #expect(editor.knownFolders == ["Local", "PDFs"])
        #expect(editor.appliesToFolderOnly)
        editor.destination = "Elsewhere"

        #expect(await editor.save())

        #expect(viewModel.rules.first?.destinationSubpath == "Elsewhere")
        #expect(changes == 1)
    }

    @Test("A reminder off reads as none set, whatever time it holds")
    func reminderOff() async {
        let store = SettingsEdgeStore()
        let viewModel = await profile(store)

        await viewModel.setScheduleTime(hour: 3, minute: 15)

        #expect(viewModel.scheduleDescription == "No reminder set")
    }

    private var american: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test(
        "A reminder at either end of the day and the week reads as that time and day",
        arguments: [
            (TidySchedule.Cadence.weekly(weekday: 1), 0, 0, "Sunday", "12:00"),
            (.weekly(weekday: 7), 23, 59, "Saturday", "11:59"),
            (.daily, 12, 0, "day", "12:00")
        ]
    )
    func reminderAtTheEnds(cadence: TidySchedule.Cadence, hour: Int, minute: Int, day: String, time: String) {
        let schedule = TidySchedule(isEnabled: true, cadence: cadence, hour: hour, minute: minute)
        let sentence = FolderProfileViewModel.describe(schedule, calendar: american)

        #expect(sentence.hasPrefix("Every \(day) at "))
        #expect(sentence.contains(time))
    }

    /// A weekday no week has is clamped into the week by the schedule itself,
    /// so the sentence names a real day rather than falling back.
    @Test("A weekday outside the week reads as the nearest day in it", arguments: [(0, "Sunday"), (8, "Saturday")])
    func weekdayClamped(weekday: Int, day: String) {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: weekday), hour: 9, minute: 0)

        #expect(FolderProfileViewModel.describe(schedule, calendar: american).hasPrefix("Every \(day) at "))
    }
}
