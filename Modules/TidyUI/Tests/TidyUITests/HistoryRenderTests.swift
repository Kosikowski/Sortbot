import AppKit
import Foundation
import SwiftUI
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// History's workflow, whose reads of the journal can be held open so a test
/// can look at the sheet while one is under way.
private final class GatedHistoryWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    enum Failure: Error { case notInHistory }

    private let lock = NSLock()
    private var records: [TidyRecord]
    private var gate: AsyncStream<Void>?
    private var opening: AsyncStream<Void>.Continuation?
    private var undoneRecords: [UUID] = []

    init(records: [TidyRecord] = []) {
        self.records = records
    }

    var undone: [UUID] { lock.withLock { undoneRecords } }

    /// Holds every read of the history until `release`.
    func hold() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock {
            gate = stream
            opening = continuation
        }
    }

    func release() {
        let continuation = lock.withLock { () -> AsyncStream<Void>.Continuation? in
            defer {
                gate = nil
                opening = nil
            }
            return opening
        }
        continuation?.finish()
    }

    func history() async throws -> [TidyRecord] {
        if let gate = lock.withLock({ gate }) {
            for await _ in gate { break }
        }
        return lock.withLock { records }
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        let restored = try lock.withLock { () throws -> Int in
            guard let index = records.firstIndex(where: { $0.id == recordID }) else { throw Failure.notInHistory }
            undoneRecords.append(recordID)
            let count = records[index].fileCount
            records[index] = records[index].markingAllUndone()
            return count
        }
        return UndoReceipt(recordID: recordID, restoredCount: restored, failures: [], state: .fullyUndone)
    }

    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    func historyWasLost() async -> Bool { false }
    func clearHistory() async throws { lock.withLock { records.removeAll() } }
    func showInFinder(folderID: FolderID) async -> Bool { true }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview { throw Failure.notInHistory }
    func openRecentFolder(id: FolderID) async throws -> FolderPreview { throw Failure.notInHistory }
    func execute(plan: TidyPlan, folder: FolderReference, filing: PreviewedFiling) async throws -> TidyReceipt {
        throw Failure.notInHistory
    }
    func canSuggestCategories() async -> Bool { false }
    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] { [] }
    func reopenFolder(id: FolderID, acceptingSuggestions accepted: [String: String]) async throws -> FolderPreview {
        throw Failure.notInHistory
    }
    func recentFolders() async -> [RecentFolder] { [] }
    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { .unlocked }
}

private extension TidyRecord {
    /// The same tidy, with every move put back.
    func markingAllUndone() -> TidyRecord {
        var copy = self
        copy.entries = entries.map { entry in
            var undone = entry
            undone.isUndone = true
            return undone
        }
        return copy
    }
}

private func record(_ folder: String, files: Int = 3) -> TidyRecord {
    TidyRecord(
        performedAt: Date(timeIntervalSince1970: 1_800_000_000),
        sourceFolderID: FolderID(),
        destinationFolderID: FolderID(),
        sourceFolderName: folder,
        entries: (0 ..< files).map { index in
            TidyRecordEntry(
                sourceRelativePath: "file\(index).png",
                destinationRelativePath: "Images/file\(index).png",
                strategy: .move
            )
        },
        appVersion: "1.0"
    )
}

@MainActor
private func historyStage(_ workflow: GatedHistoryWorkflow) -> (SmokeStage, HistoryViewModel) {
    let viewModel = HistoryViewModel(workflow: workflow)
    let stage = SmokeStage(
        HistoryView(viewModel: viewModel, dismiss: {}),
        size: CGSize(width: 520, height: 420)
    )
    return (stage, viewModel)
}

private func isSpinner(_ node: SmokeStage.Node) -> Bool {
    node.role == NSAccessibility.Role.progressIndicator.rawValue || node.role == NSAccessibility.Role.busyIndicator.rawValue
}

extension DrawnWindows {
    @Suite("History, drawn", .serialized)
    @MainActor
    struct HistoryRenderTests {
        /// Before the first read nothing about the list is known, not even
        /// that it is empty, and "No tidies yet" over a history of forty tidies
        /// is a claim the app cannot stand behind.
        @Test("Until the list has been read, History shows a spinner, never “No tidies yet” or Clear History")
        func beforeTheFirstRead() async {
            let workflow = GatedHistoryWorkflow(records: [record("Downloads")])
            workflow.hold()
            let (stage, viewModel) = historyStage(workflow)
            defer {
                workflow.release()
                stage.close()
            }
            await stage.settle(until: { viewModel.isLoading })

            #expect(!viewModel.hasLoaded)
            #expect(!stage.shows("No tidies yet"))
            #expect(!stage.read().texts.contains("Clear History…"))
            #expect(stage.count(where: isSpinner) == 1)

            workflow.release()
            await stage.settle(until: { stage.shows("Downloads") })

            #expect(stage.shows("Downloads"))
            #expect(stage.read().texts.contains("Clear History…"))
            #expect(stage.count(where: isSpinner) == 0)
        }

        @Test("An empty history says so once it has been read, and offers nothing to clear")
        func emptyOnceRead() async {
            let workflow = GatedHistoryWorkflow()
            let (stage, _) = historyStage(workflow)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("No tidies yet") })

            #expect(stage.shows("No tidies yet"))
            #expect(!stage.read().texts.contains("Clear History…"))
        }

        /// The fault this closes: every reload, and there is one after each
        /// undo, swapped the list for a spinner and back, which threw away the
        /// reader's place in it.
        @Test("A reload keeps the rows on screen while it reads")
        func reloadKeepsTheRows() async {
            let workflow = GatedHistoryWorkflow(records: [record("Downloads"), record("Desktop")])
            let (stage, viewModel) = historyStage(workflow)
            defer {
                workflow.release()
                stage.close()
            }
            await stage.settle(until: { stage.shows("Desktop") })

            workflow.hold()
            let reload = Task { await viewModel.load() }
            await stage.settle(until: { viewModel.isLoading })

            #expect(viewModel.isLoading)
            #expect(stage.shows("Downloads"))
            #expect(stage.shows("Desktop"))
            #expect(stage.count(where: isSpinner) == 0)

            workflow.release()
            await reload.value
            await stage.settle()
            #expect(stage.shows("Desktop"))
        }

        /// VoiceOver reads a row's buttons out of the row, and "Undo, Undo,
        /// Undo" said nothing about which tidy each would put back — nor does
        /// the folder alone, when the same folder was tidied twice.
        @Test("Each row's Undo and Show in Finder name the tidy they act on, and Undo acts on that one")
        func rowActionsNameTheirTidy() async throws {
            let downloads = record("Downloads")
            let desktop = record("Desktop")
            let workflow = GatedHistoryWorkflow(records: [downloads, desktop])
            let (stage, _) = historyStage(workflow)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Desktop") })

            let when = desktop.performedAt.formatted(.relative(presentation: .named))
            for name in ["Downloads", "Desktop"] {
                #expect(stage.count { $0.label == "Undo the tidy of “\(name)” (\(when))" } == 1, "\(name)")
                #expect(stage.count { $0.label == "Show “\(name)” in Finder" } == 1, "\(name)")
            }
            #expect(stage.count { $0.label == "Undo" } == 0)
            #expect(stage.count { $0.label == "Show in Finder" } == 0)

            #expect(await stage.press("Undo the tidy of “Desktop” (\(when))"))
            await stage.settle(until: { !workflow.undone.isEmpty })
            #expect(workflow.undone == [desktop.id])
        }

        /// A tidy whose last files an undo found gone from where it put them
        /// has nothing more to try, and was called "Undone" though they never
        /// came back.
        @Test("A tidy settled with files left out says there is nothing more to put back, not that it is undone")
        func settledWithFilesLeft() async throws {
            func back(_ index: Int) -> FileOperation {
                FileOperation(sourceRelativePath: "Images/file\(index).png", destinationRelativePath: "file\(index).png", resolution: .skip)
            }
            var settled = record("Downloads")
            settled.markUndone(by: [back(0)])
            settled.markLeft(by: [back(1), back(2)])
            var undone = record("Desktop")
            undone.markUndone(by: [back(0), back(1), back(2)])
            let workflow = GatedHistoryWorkflow(records: [settled, undone])
            let (stage, _) = historyStage(workflow)
            defer { stage.close() }
            await stage.settle(until: { stage.shows("Desktop") })

            #expect(stage.shows("Nothing more to put back"))
            #expect(stage.count { $0.label == "Undone" || $0.value == "Undone" } == 1)
            #expect(stage.count { $0.label?.hasPrefix("Undo the tidy of") == true } == 0)
        }
    }
}
