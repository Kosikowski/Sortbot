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

/// Fails as the real suggester does when the editor it was asked from has
/// gone away.
private struct CancelledSuggester: RuleSuggesting {
    var availability: IntelligenceAvailability { .available }

    func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
        throw CancellationError()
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

    /// Every failure used to read "That didn't come through", so a
    /// description that was only too long, or a model that was only busy,
    /// sent the person off to reword a sentence that was fine.
    @Test(
        "Each way a suggestion can fail is told in its own words, and leaves the draft alone",
        arguments: [
            (RuleSuggestionError.tooLong, "shorter description"),
            (.declined, "safety checks"),
            (.unsupportedLanguage, "can't read that language"),
            (.busy, "Try again in a moment")
        ]
    )
    func reportsEachFailure(failure: RuleSuggestionError, saying words: String) async throws {
        let (editor, _) = editor(SuggesterStub(result: .failure(failure)))
        editor.spokenDescription = "invoices to Finance"

        await editor.suggestFromDescription()

        let message = try #require(editor.suggestionMessage)
        #expect(message.contains(words))
        #expect(!message.contains("didn't come through"))
        #expect(editor.conditions.count == 1)
        #expect(editor.destination.isEmpty)
        #expect(!editor.isSuggesting)
    }

    @Test("No two failures share their wording, and none borrows the misunderstood one")
    func failureWordingIsDistinct() {
        let failures: [RuleSuggestionError] = [.notUnderstood, .tooLong, .declined, .unsupportedLanguage, .busy]
        let messages = failures.compactMap { RuleEditorViewModel.message(for: $0) }

        #expect(messages.count == failures.count)
        #expect(Set(messages).count == failures.count)
    }

    @Test("An error from outside the suggester's own did not come through")
    func foreignErrorIsNotUnderstood() {
        #expect(
            RuleEditorViewModel.message(for: CocoaError(.fileReadUnknown))
                == RuleEditorViewModel.message(for: RuleSuggestionError.notUnderstood)
        )
    }

    @Test("A suggestion cancelled on the way says nothing at all")
    func cancellationSaysNothing() async {
        let (editor, _) = editor(CancelledSuggester())
        editor.spokenDescription = "invoices to Finance"

        await editor.suggestFromDescription()

        #expect(RuleEditorViewModel.message(for: CancellationError()) == nil)
        #expect(editor.suggestionMessage == nil)
        #expect(editor.conditions.count == 1)
        #expect(!editor.isSuggesting)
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
    /// So does "image": the only `.image` files are Squeak and Pharo images,
    /// declared by those apps where they are installed — which made this test
    /// pass or fail by what else was on the Mac running it.
    @Test("No word the vocabulary counts for a kind is an extension macOS files as something else")
    func vocabularyExtensionsAreTheirKind() throws {
        let ordinaryWords: Set<String> = ["doc", "note", "image"]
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

/// Holds its answer until the test lets it go, says when it has been asked,
/// and — when told to honour it — gives up once its task is cancelled, as the
/// real suggester does.
private final class HeldSuggester: RuleSuggesting, @unchecked Sendable {
    let availability = IntelligenceAvailability.available

    private let answer: RuleSuggestion
    private let honoursCancellation: Bool
    private let lock = NSLock()
    private var waiting: CheckedContinuation<Void, Never>?
    private var isReleased = false
    private var asks = 0
    private var cancellations = 0
    private let askedContinuation: AsyncStream<Void>.Continuation
    /// Buffered, so an ask made before the test starts listening is not lost.
    private let asked: AsyncStream<Void>

    init(answer: RuleSuggestion, honoursCancellation: Bool = true) {
        self.answer = answer
        self.honoursCancellation = honoursCancellation
        (asked, askedContinuation) = AsyncStream<Void>.makeStream()
    }

    var askCount: Int { lock.withLock { asks } }
    var sawCancellation: Bool { lock.withLock { cancellations > 0 } }

    func waitUntilAsked() async {
        for await _ in asked { return }
    }

    func release() {
        let held = lock.withLock {
            isReleased = true
            defer { waiting = nil }
            return waiting
        }
        held?.resume()
    }

    func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
        lock.withLock { asks += 1 }
        askedContinuation.yield()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let goesNow = lock.withLock {
                    if isReleased { return true }
                    waiting = continuation
                    return false
                }
                if goesNow { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { cancellations += 1 }
            if honoursCancellation { release() }
        }
        if honoursCancellation { try Task.checkCancellation() }
        return answer
    }
}

/// The model takes seconds, and the editor stays open to edits meanwhile.
@MainActor
@Suite("A suggestion that lands after the rule has changed")
struct LateSuggestionTests {
    private static let answer = RuleSuggestion(fileKind: "pdf", destination: "Papers")

    private func asking(_ suggester: HeldSuggester) async -> RuleEditorViewModel {
        let editor = RuleEditorViewModel(store: SuggestionStoreSpy(), suggester: suggester)
        editor.spokenDescription = "PDFs into Papers"
        editor.requestSuggestion()
        await suggester.waitUntilAsked()
        return editor
    }

    /// Each of these is something the answer would have replaced.
    enum Edit: String, CaseIterable, Sendable {
        case destination, name, clause, addedClause, anyOrAll, description

        @MainActor
        func make(in editor: RuleEditorViewModel) {
            switch self {
            case .destination: editor.destination = "Mine"
            case .name: editor.name = "My rule"
            case .clause:
                editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .nameContains, text: "invoice"))
            case .addedClause: editor.addCondition()
            case .anyOrAll: editor.matchesAny = true
            case .description: editor.spokenDescription = "images into Pictures"
            }
        }
    }

    @Test("An answer that lands after an edit is set aside, and says so", arguments: Edit.allCases)
    func editMadeWhileAskingIsKept(edit: Edit) async {
        let suggester = HeldSuggester(answer: Self.answer)
        let editor = await asking(suggester)

        edit.make(in: editor)
        let edited = (editor.conditions, editor.destination, editor.name, editor.matchesAny)
        suggester.release()
        await editor.suggestionSettled()

        #expect(editor.conditions == edited.0)
        #expect(editor.destination == edited.1)
        #expect(editor.name == edited.2)
        #expect(editor.matchesAny == edited.3)
        #expect(editor.suggestionMessage?.contains("your changes were kept") == true)
        #expect(!editor.isSuggesting)
        #expect(editor.canSuggest, "Fill In is offered again")
    }

    @Test("An answer that lands with the rule as it was is filled in")
    func untouchedDraftIsFilledIn() async {
        let suggester = HeldSuggester(answer: Self.answer)
        let editor = await asking(suggester)

        suggester.release()
        await editor.suggestionSettled()

        #expect(editor.destination == "Papers")
        #expect(editor.conditions.map(\.kind) == [.fileKind])
        #expect(editor.suggestionMessage == nil)
    }

    /// A suggestion leaves these alone, so changing them takes nothing from it.
    @Test("Changing what a suggestion does not touch does not set the answer aside")
    func untouchedPartsDoNotCount() async {
        let suggester = HeldSuggester(answer: Self.answer)
        let editor = await asking(suggester)

        editor.renameStyle = .datePrefix(field: .created)
        editor.destinationStyle = .dated(field: .added, granularity: .month)
        suggester.release()
        await editor.suggestionSettled()

        #expect(editor.destination == "Papers")
        #expect(editor.renameStyle == .datePrefix(field: .created))
        #expect(editor.destinationStyle == .dated(field: .added, granularity: .month))
        #expect(editor.suggestionMessage == nil)
    }

    @Test("Asking again while the model is still working asks it once")
    func askingTwiceAsksOnce() async {
        let suggester = HeldSuggester(answer: Self.answer)
        let editor = await asking(suggester)

        editor.requestSuggestion()
        #expect(!editor.canSuggest)
        suggester.release()
        await editor.suggestFromDescription()

        #expect(suggester.askCount == 1)
        #expect(editor.destination == "Papers")
    }

    @Test("Closing the sheet stops the model, and nothing lands on the editor")
    func closingStopsTheModel() async {
        let suggester = HeldSuggester(answer: Self.answer)
        let editor = await asking(suggester)

        editor.cancelSuggestion()
        await editor.suggestionSettled()

        #expect(suggester.sawCancellation)
        #expect(editor.destination.isEmpty)
        #expect(editor.conditions.count == 1)
        #expect(editor.suggestionMessage == nil)
        #expect(!editor.isSuggesting)
    }

    /// The real suggester gives up when cancelled, but an answer that comes
    /// anyway must not be laid over an editor nobody is looking at.
    @Test("An answer that comes after the sheet closed is dropped all the same")
    func answerAfterClosingIsDropped() async {
        let suggester = HeldSuggester(answer: Self.answer, honoursCancellation: false)
        let editor = await asking(suggester)

        editor.cancelSuggestion()
        suggester.release()
        await editor.suggestionSettled()

        #expect(editor.destination.isEmpty)
        #expect(editor.conditions.count == 1)
        #expect(editor.suggestionMessage == nil)
        #expect(!editor.isSuggesting)
    }

    @Test("Closing with nothing being worked on does nothing")
    func closingIdleDoesNothing() async {
        let editor = RuleEditorViewModel(store: SuggestionStoreSpy(), suggester: HeldSuggester(answer: Self.answer))

        editor.cancelSuggestion()
        await editor.suggestionSettled()

        #expect(!editor.isSuggesting)
        #expect(editor.suggestionMessage == nil)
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

    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {}
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {}
    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {}
    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {}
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


    // MARK: Where one folder files
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
}

extension SuggestionStoreSpy {
    func tidyAccess() async -> TidyAccess { .unlocked }
}
