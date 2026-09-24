import Foundation
import Testing
@testable import TidyApplication
import TidyDomain
@testable import TidyUI
import UniformTypeIdentifiers

private struct SuggesterStub: RuleSuggesting {
    var availability: IntelligenceAvailability = .available
    var result: Result<RuleSuggestion, RuleSuggestionError> = .success(RuleSuggestion())

    func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
        try result.get()
    }
}

@MainActor
@Suite("Describing a rule in words")
struct RuleSuggestionEditorTests {
    private func editor(
        _ suggester: (any RuleSuggesting)?
    ) -> (RuleEditorViewModel, SuggestionStoreSpy) {
        let store = SuggestionStoreSpy()
        return (RuleEditorViewModel(store: store, suggester: suggester), store)
    }

    @Test("The field is absent when there is no suggester at all")
    func hiddenWithoutSuggester() {
        let (editor, _) = editor(nil)

        #expect(!editor.canDescribeInWords)
        #expect(editor.unavailableExplanation == nil)
    }

    @Test("An unavailable model hides the field and says why")
    func explainsUnavailability() {
        let (editor, _) = editor(SuggesterStub(availability: .deviceNotEligible))

        #expect(!editor.canDescribeInWords)
        #expect(editor.unavailableExplanation != nil)
    }

    @Test("Nothing is asked of the model until something has been typed")
    func needsADescription() async {
        let (editor, _) = editor(
            SuggesterStub(result: .success(RuleSuggestion(fileKind: "image", destination: "Shots")))
        )

        #expect(!editor.canSuggest)
        await editor.suggestFromDescription()
        #expect(editor.conditions.count == 1)
        #expect(editor.destination.isEmpty)
    }

    @Test("A suggestion becomes editable clauses, a destination, and a name")
    func fillsInTheDraft() async {
        let (editor, _) = editor(
            SuggesterStub(
                result: .success(
                    RuleSuggestion(
                        nameContains: "invoice",
                        olderThanDays: 30,
                        destination: "Finance"
                    )
                )
            )
        )
        editor.spokenDescription = "put invoices older than a month in Finance"

        await editor.suggestFromDescription()

        #expect(editor.destination == "Finance")
        #expect(editor.name == "Finance")
        #expect(editor.conditions.map(\.kind) == [.nameContains, .olderThan])
        #expect(editor.conditions[0].text == "invoice")
        #expect(editor.conditions[1].number == 30)
        #expect(editor.canSave)
        #expect(editor.suggestionMessage == nil)
    }

    @Test("The filled-in rule reads back as the sentence the user checks")
    func showsTheSentence() async {
        let (editor, _) = editor(
            SuggesterStub(
                result: .success(RuleSuggestion(fileKind: "image", destination: "Shots"))
            )
        )
        editor.spokenDescription = "move screenshots into Shots"

        await editor.suggestFromDescription()

        #expect(editor.sentence == "Move images to Shots")
    }

    @Test("A suggestion's clauses all hold, whatever the picker said before")
    func suggestionResetsAnyOf() async {
        let (editor, _) = editor(
            SuggesterStub(
                result: .success(
                    RuleSuggestion(fileKind: "pdf", largerThanMegabytes: 10, destination: "Big PDFs")
                )
            )
        )
        editor.matchesAny = true
        editor.spokenDescription = "PDFs larger than 10 MB into Big PDFs"

        await editor.suggestFromDescription()

        #expect(editor.matchesAny == false)
    }

    @Test("A name the user already chose is left alone")
    func keepsAName() async {
        let (editor, _) = editor(
            SuggesterStub(
                result: .success(RuleSuggestion(fileKind: "image", destination: "Shots"))
            )
        )
        editor.name = "My rule"
        editor.spokenDescription = "move screenshots into Shots"

        await editor.suggestFromDescription()

        #expect(editor.name == "My rule")
    }

    @Test("A suggestion replaces the clauses rather than adding to them")
    func replacesRatherThanMerges() async {
        let (editor, _) = editor(
            SuggesterStub(
                result: .success(RuleSuggestion(fileKind: "audio", destination: "Music"))
            )
        )
        editor.addCondition()
        editor.addCondition()
        editor.spokenDescription = "music goes to Music"

        await editor.suggestFromDescription()

        #expect(editor.conditions.count == 1)
        #expect(editor.conditions[0].fileKind == .audio)
    }

    @Test("A destination climbing out of the folder is not accepted")
    func refusesEscapingDestination() async {
        let (editor, _) = editor(
            SuggesterStub(
                result: .success(
                    RuleSuggestion(fileKind: "image", destination: "../Elsewhere")
                )
            )
        )
        editor.spokenDescription = "images go up a level"

        await editor.suggestFromDescription()

        #expect(editor.destination.isEmpty)
        #expect(!editor.canSave)
    }

    @Test("A suggestion with no conditions is refused rather than shown as a rule")
    func refusesEmptySuggestion() async {
        let (editor, _) = editor(
            SuggesterStub(result: .success(RuleSuggestion(destination: "Finance")))
        )
        editor.spokenDescription = "something vague"

        await editor.suggestFromDescription()

        #expect(editor.suggestionMessage != nil)
        #expect(editor.destination.isEmpty)
    }

    @Test("For picked files, an answer of only a folder is taken through Fill In")
    func folderOnlyForPickedFiles() async {
        let editor = RuleEditorViewModel(
            seed: RuleSeed.from(
                [FileCandidate(relativePath: "a.gguf"), FileCandidate(relativePath: "b.gguf")],
                checksFirst: false
            ),
            store: SuggestionStoreSpy(),
            suggester: SuggesterStub(result: .success(RuleSuggestion(destination: "Models"))),
            folderID: FolderID(),
            folderName: "Downloads"
        )

        await editor.suggestFromDescription()

        #expect(editor.suggestionMessage == nil)
        #expect(editor.destination == "Models")
        #expect(editor.conditions.map(\.text) == ["gguf"])
    }

    @Test("A model that did not understand says so without changing the draft")
    func reportsNotUnderstood() async {
        let (editor, _) = editor(SuggesterStub(result: .failure(.notUnderstood)))
        editor.spokenDescription = "asdfgh"

        await editor.suggestFromDescription()

        #expect(editor.suggestionMessage != nil)
        #expect(editor.conditions.count == 1)
    }

    @Test("A model that became unavailable mid-edit explains itself")
    func reportsUnavailability() async {
        let (editor, _) = editor(
            SuggesterStub(result: .failure(.unavailable(.modelNotReady)))
        )
        editor.spokenDescription = "invoices to Finance"

        await editor.suggestFromDescription()

        #expect(editor.suggestionMessage == IntelligenceAvailability.modelNotReady.explanation)
    }

    @Test("Every kind the model may return maps to a clause the editor can show")
    func mapsEveryOfferedKind() {
        for kind in ["image", "video", "audio", "pdf", "text", "archive", "font", "code", "script", "app"] {
            #expect(RuleSuggestion.editorKind(for: kind) != nil, "unmapped kind \(kind)")
        }
        #expect(RuleSuggestion.editorKind(for: "spreadsheet") == nil)
    }

    @Test("Extensions arrive as the comma-separated text the editor expects")
    func mapsExtensions() {
        let drafts = RuleSuggestion(fileExtensions: ["psd", "ai"], destination: "Design")
            .conditionDrafts

        #expect(drafts.count == 1)
        #expect(drafts[0].kind == .fileExtension)
        #expect(drafts[0].text == "psd, ai")
        #expect(drafts[0].makeCondition() == .pathExtensionIn(["psd", "ai"]))
    }

    @Test("A kind the named extensions are not is dropped, so the rule can still match them")
    func kindTheExtensionsAreNotIsDropped() {
        let fonts = RuleSuggestion(fileKind: "font", fileExtensions: ["woff"], destination: "Fonts")
        let pages = RuleSuggestion(fileKind: "code", fileExtensions: ["html", "swift"], destination: "Web")

        #expect(fonts.conditionDrafts.map(\.kind) == [.fileExtension])
        #expect(pages.conditionDrafts.map(\.kind) == [.fileExtension])
    }

    @Test("A kind the named extensions all are is kept beside them")
    func kindTheExtensionsAreIsKept() {
        let drafts = RuleSuggestion(fileKind: "image", fileExtensions: ["png", "jpg"], destination: "Pictures")
            .conditionDrafts

        #expect(drafts.map(\.kind) == [.fileKind, .fileExtension])
    }

    /// The vocabulary is what lets a kind the model named be kept. A word for
    /// it that is also an extension its files are not would keep the kind for
    /// a request about exactly those files. Ordinary words that happen to be
    /// an extension too — "docs", "notes" — mean the kind, not the extension.
    @Test("No word the vocabulary counts for a kind is an extension macOS files as something else")
    func vocabularyExtensionsAreTheirKind() throws {
        let ordinaryWords: Set<String> = ["doc", "note"]
        for (kind, words) in KindVocabulary.english.wordsByKind {
            let editorKind = try #require(RuleSuggestion.editorKind(for: kind))
            for word in words.subtracting(ordinaryWords) {
                guard let type = UTType(filenameExtension: word), type.isDeclared else { continue }
                #expect(
                    RuleSuggestion.kind(editorKind, covers: [word]),
                    "“\(word)” counts for \(kind), but a .\(word) file is \(type.identifier)"
                )
            }
        }
    }
}

private final class SuggestionStoreSpy: SettingsStoring, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var addedRules: [TidyRule] = []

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
        lock.withLock { addedRules.place(rule, placement) }
    }

    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}

    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    func deleteCustomRule(id: RuleID) async throws {}
    func updateCustomRule(_ rule: TidyRule) async throws {}
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func folderRules(for id: FolderID) async -> [TidyRule] { [] }
    func addFolderRule(_ rule: TidyRule, to id: FolderID, at placement: RulePlacement) async throws {}
    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {}
    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {}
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


    // MARK: Where one folder files
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
}

extension SuggestionStoreSpy {
    func tidyAccess() async -> TidyAccess { .unlocked }
}
