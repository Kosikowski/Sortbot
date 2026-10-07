import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

extension [TidyRule] {
    /// Where a settings store puts a rule it is told to add.
    mutating func place(_ rule: TidyRule, _ placement: RulePlacement) {
        switch placement {
        case .last: append(rule)
        case .first: insert(rule, at: 0)
        }
    }
}

/// A settings store that keeps what it is told, for the rule-from-files tests.
final class RecordingSettingsStore: SettingsStoring, @unchecked Sendable {
    private let lock = NSLock()
    var customRules: [TidyRule] = []
    /// Every reorder asked for, so a test can tell one write from two.
    private(set) var reorders = 0

    func snapshot() async -> SettingsSnapshot {
        lock.withLock {
            SettingsSnapshot(options: .standard, exclusions: .standard, customRules: customRules, folders: [], loginItem: .off)
        }
    }
    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {}
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {}
    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {}
    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {}
    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws { lock.withLock { customRules.place(rule, placement) } }
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {
        lock.withLock {
            reorders += 1
            customRules = ids.compactMap { id in customRules.first { $0.id == id } }
        }
    }
    func deleteCustomRule(id: RuleID) async throws {}
    func updateCustomRule(_ rule: TidyRule) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {}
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
        let folder = FolderID()
        let editor = seededEditor(checksFirst: false, store: RecordingSettingsStore(), folder: folder)

        #expect(editor.conditions.map(\.text) == ["Invoice-"])
        #expect(editor.spokenDescription == "Files like “Invoice-1.pdf”")
        // Made in a folder's plan, it starts given to that folder alone.
        #expect(editor.scope == .folders([folder]))
        #expect(!editor.appliesToEveryFolder)
    }

    @Test("A rule for files another rule has is put first in the list, for every folder")
    func checksFirstGlobally() async {
        let store = RecordingSettingsStore()
        store.customRules = [rule("a"), rule("b")]
        let editor = seededEditor(checksFirst: true, store: store, folder: FolderID())
        editor.appliesToEveryFolder = true

        #expect(await editor.save())

        #expect(store.customRules.count == 3)
        #expect(store.customRules.first?.destinationSubpath == "Finance")
        #expect(store.customRules.first?.scope == .allFolders)
        // Put there as it is added: a move after the add could fail with the
        // rule already saved, and saving again would make a second one.
        #expect(store.reorders == 0)
    }

    @Test("A rule for files another rule has is put first, given to the folder")
    func checksFirstInTheFolder() async {
        let store = RecordingSettingsStore()
        let folder = FolderID()
        store.customRules = [rule("a")]
        let editor = seededEditor(checksFirst: true, store: store, folder: folder)

        #expect(await editor.save())

        #expect(store.customRules.map(\.destinationSubpath) == ["Finance", "a"])
        #expect(store.customRules.first?.scope == .folders([folder]))
        #expect(store.reorders == 0)
    }

    /// At the end of the list, the kinds would take the files first and the
    /// rule would do nothing in the very folder it was written for.
    @Test("A rule for one folder goes first even when no rule had its files")
    func folderRuleGoesFirstEvenUnplaced() async {
        let store = RecordingSettingsStore()
        let folder = FolderID()
        store.customRules = KindRules.editableRules
        let editor = seededEditor(checksFirst: false, store: store, folder: folder)

        #expect(await editor.save())

        #expect(store.customRules.first?.destinationSubpath == "Finance")
        #expect(store.customRules.first?.scope == .folders([folder]))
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
    private static let megabyte: Int64 = 1_000_000

    /// Three files no kind covers, so the seed is their extensions.
    private func editor(byteSizes: [Int64] = [1, 1, 1]) -> RuleEditorViewModel {
        let names = ["Qwen3.gguf", "SPS.icon", "Temp.code-off-snippet"]
        let files = zip(names, byteSizes).map { FileCandidate(relativePath: $0, byteSize: $1) }
        return editor(RuleSeed.from(files, checksFirst: false))
    }

    private func editor(_ seed: RuleSeed) -> RuleEditorViewModel {
        RuleEditorViewModel(seed: seed, store: RecordingSettingsStore(), folderID: FolderID(), folderName: "Downloads")
    }

    @Test("The model adds to the files' own clauses; it does not replace them")
    func suggestionIsMerged() {
        let big = 200 * Self.megabyte
        let editor = editor(byteSizes: [big, big, big])

        editor.apply(RuleSuggestion(fileExtensions: ["gguf", "bin"], largerThanMegabytes: 100, destination: "Models"))

        #expect(editor.conditions.map(\.kind) == [.fileExtension, .largerThan])
        #expect(editor.conditions[0].text == "code-off-snippet, gguf, icon, bin")
        #expect(editor.destination == "Models")
    }

    @Test("A clause one picked file does not fit is left out, so the rule still takes them all")
    func clauseNotEveryFileFitsIsLeftOut() {
        let editor = editor(byteSizes: [200 * Self.megabyte, 200 * Self.megabyte, 1])

        // "code" is in the description, as one file's extension; none of the
        // files is source code, and none is named with it.
        editor.apply(RuleSuggestion(
            fileKind: "code", nameContains: "code", largerThanMegabytes: 100, destination: "Models"
        ))

        #expect(editor.conditions.map(\.kind) == [.fileExtension])
        #expect(editor.conditions[0].text == "code-off-snippet, gguf, icon")
        #expect(editor.destination == "Models")
    }

    @Test("Over a kind the files share, an extension list is not added")
    func noExtensionsOverAKind() {
        let jpeg = FileTypeDescriptor(identifier: "public.jpeg", conformsTo: ["public.jpeg", "public.image", "public.data"])
        let png = FileTypeDescriptor(identifier: "public.png", conformsTo: ["public.png", "public.image", "public.data"])
        let editor = editor(RuleSeed.from(
            [FileCandidate(relativePath: "a.jpg", type: jpeg), FileCandidate(relativePath: "b.png", type: png)],
            checksFirst: false
        ))

        editor.apply(RuleSuggestion(fileExtensions: ["jpg"], destination: "Photos"))

        #expect(editor.conditions.map(\.kind) == [.fileKind])
        #expect(editor.conditions[0].fileKind == .image)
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
