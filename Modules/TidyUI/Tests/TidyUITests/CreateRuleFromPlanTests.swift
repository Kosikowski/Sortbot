import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// A settings store that keeps what it is told, for the rule-from-files tests.
final class RecordingSettingsStore: SettingsStoring, @unchecked Sendable {
    private let lock = NSLock()
    var customRules: [TidyRule] = []
    var folderRulesByFolder: [FolderID: [TidyRule]] = [:]

    func snapshot() async -> SettingsSnapshot {
        lock.withLock {
            SettingsSnapshot(options: .standard, exclusions: .standard, customRules: customRules, folders: [], loginItem: .off)
        }
    }
    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    func addCustomRule(_ rule: TidyRule) async throws { lock.withLock { customRules.append(rule) } }
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {
        lock.withLock { customRules = ids.compactMap { id in customRules.first { $0.id == id } } }
    }
    func deleteCustomRule(id: RuleID) async throws {}
    func updateCustomRule(_ rule: TidyRule) async throws {}
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func folderRules(for id: FolderID) async -> [TidyRule] { lock.withLock { folderRulesByFolder[id] ?? [] } }
    func addFolderRule(_ rule: TidyRule, to id: FolderID) async throws {
        lock.withLock { folderRulesByFolder[id, default: []].append(rule) }
    }
    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {}
    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {
        lock.withLock {
            let rules = folderRulesByFolder[id] ?? []
            folderRulesByFolder[id] = ids.compactMap { wanted in rules.first { $0.id == wanted } }
        }
    }
    func folderRuleSettings(for id: FolderID) async -> [FolderRuleSetting] { [] }
    func setFolderRuleSetting(_ setting: RuleSetting, for id: FolderID) async throws {}
    func clearFolderRuleSetting(_ ruleID: RuleID, for id: FolderID) async throws {}
    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {}
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {}
    func reminderHint() async -> String? { nil }
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { .off }
    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}
    func resetRulesToShipped() async throws {}
    func setDestinationInPlace() async throws {}
    func setDestinationFolder(at url: URL) async throws {}
    func setDestinationIsDated(_ isDated: Bool) async throws {}
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
    func tidyAccess() async -> TidyAccess { .unlocked }
}

@MainActor
@Suite("A rule made from files picked in the plan")
struct CreateRuleFromPlanTests {
    private func rule(_ id: String) -> TidyRule {
        TidyRule(id: RuleID(id), name: id, destinationSubpath: id, condition: .nameContains(id))
    }

    private func seededEditor(
        checksFirst: Bool,
        store: RecordingSettingsStore,
        folder: FolderID?
    ) -> RuleEditorViewModel {
        let editor = RuleEditorViewModel(
            seed: RuleSeed(
                drafts: [RuleConditionDraft(kind: .nameBeginsWith, text: "Invoice-")],
                description: "Files like “Invoice-1.pdf”",
                checksFirst: checksFirst
            ),
            store: store,
            folderID: folder,
            folderName: folder == nil ? nil : "Downloads"
        )
        editor.destination = "Finance"
        return editor
    }

    @Test("The editor opens on the seed's clauses and its description")
    func editorStartsFromTheSeed() {
        let editor = seededEditor(checksFirst: false, store: RecordingSettingsStore(), folder: FolderID())

        #expect(editor.conditions.map(\.text) == ["Invoice-"])
        #expect(editor.spokenDescription == "Files like “Invoice-1.pdf”")
        // Made in a folder's plan, it starts as that folder's rule.
        #expect(editor.appliesToFolderOnly)
    }

    @Test("A rule for files another rule has is put first in the main list")
    func checksFirstGlobally() async {
        let store = RecordingSettingsStore()
        store.customRules = [rule("a"), rule("b")]
        let editor = seededEditor(checksFirst: true, store: store, folder: FolderID())
        editor.appliesToFolderOnly = false

        #expect(await editor.save())

        #expect(store.customRules.count == 3)
        #expect(store.customRules.first?.destinationSubpath == "Finance")
    }

    @Test("A rule for files another rule has is put first among the folder's own")
    func checksFirstInTheFolder() async {
        let store = RecordingSettingsStore()
        let folder = FolderID()
        store.folderRulesByFolder[folder] = [rule("local")]
        let editor = seededEditor(checksFirst: true, store: store, folder: folder)

        #expect(await editor.save())

        #expect(store.folderRulesByFolder[folder]?.first?.destinationSubpath == "Finance")
    }

    @Test("A rule for files no rule took goes at the end, where it changes nothing else")
    func unsortedGoesLast() async {
        let store = RecordingSettingsStore()
        store.customRules = [rule("a")]
        let editor = seededEditor(checksFirst: false, store: store, folder: nil)

        #expect(await editor.save())

        #expect(store.customRules.last?.destinationSubpath == "Finance")
    }
}

@MainActor
@Suite("Fill In on a rule drafted from picked files")
struct SeededFillInTests {
    private func editor() -> RuleEditorViewModel {
        RuleEditorViewModel(
            seed: RuleSeed(
                drafts: [RuleConditionDraft(kind: .fileExtension, text: "code-off-snippet, gguf, icon")],
                description: "Files with the extensions code-off-snippet, gguf, icon, named …",
                checksFirst: false
            ),
            store: RecordingSettingsStore(),
            folderID: FolderID(),
            folderName: "Downloads"
        )
    }

    @Test("The model adds to the files' own clauses; it does not replace them")
    func suggestionIsMerged() {
        let editor = editor()

        editor.apply(RuleSuggestion(fileExtensions: ["gguf", "bin"], largerThanMegabytes: 100, destination: "Models"))

        #expect(editor.conditions.map(\.kind) == [.fileExtension, .largerThan])
        #expect(editor.conditions[0].text == "code-off-snippet, gguf, icon, bin")
        #expect(editor.destination == "Models")
    }

    @Test("A suggestion of only a folder fills in the folder")
    func folderOnly() {
        let editor = editor()

        editor.apply(RuleSuggestion(destination: "Tools"))

        #expect(editor.destination == "Tools")
        #expect(editor.conditions[0].text == "code-off-snippet, gguf, icon")
        #expect(editor.suggestionMessage == nil)
    }

    @Test("Once the person has changed the clauses, a suggestion replaces them as usual")
    func changedSeedIsReplaced() {
        let editor = editor()
        var changed = editor.conditions[0]
        changed.text = "gguf"
        editor.update(changed)

        editor.apply(RuleSuggestion(fileKind: "pdf", destination: "Docs"))

        #expect(editor.conditions.map(\.kind) == [.fileKind])
    }
}
