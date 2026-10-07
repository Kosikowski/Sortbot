import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyPersistence

/// A real directory, removed when the test finishes.
private final class JournalTempDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyPersistence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    var journal: URL { url.appending(path: "journal.json") }

    func damagedCopies() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0.contains("damaged") }
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

private enum JournalSample {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func intent(id: UUID = UUID(), folder: String = "Downloads") -> TidyIntent {
        TidyIntent(
            id: id,
            startedAt: now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: folder,
            plannedMoves: [PlannedMove(sourceRelativePath: "a.pdf", destinationRelativePath: "PDFs/a.pdf")],
            appVersion: "1.0"
        )
    }

    static func record(id: UUID = UUID(), folder: String = "Downloads", source: String = "a.pdf") -> TidyRecord {
        TidyRecord(
            id: id,
            performedAt: now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: folder,
            entries: [
                TidyRecordEntry(
                    sourceRelativePath: source,
                    destinationRelativePath: "Sorted/\(source)",
                    strategy: .move
                )
            ],
            appVersion: "1.0"
        )
    }
}

@Suite("JournalStore — a tidy written down before it moves anything")
struct JournalIntentTests {
    @Test("An intent written down is still there after a relaunch")
    func intentSurvivesRelaunch() async throws {
        let directory = try JournalTempDirectory()
        let intent = JournalSample.intent()

        try await JournalStore(directory: directory.url).beginIntent(intent)

        // A crash between the first move and the record is the whole reason
        // the intent exists, so it has to be on disk, not only in memory.
        #expect(try await JournalStore(directory: directory.url).unfinalisedIntents() == [intent])
    }

    @Test("Beginning the same tidy twice files it once, as it was said the second time")
    func rebeginningReplaces() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        let id = UUID()

        try await store.beginIntent(JournalSample.intent(id: id, folder: "First"))
        try await store.beginIntent(JournalSample.intent(id: id, folder: "Second"))

        #expect(try await store.unfinalisedIntents().map(\.sourceFolderName) == ["Second"])
    }

    @Test("A finished tidy retires its own intent and nobody else's")
    func appendRetiresOnlyItsIntent() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        let finished = JournalSample.intent()
        let stillRunning = JournalSample.intent()
        try await store.beginIntent(finished)
        try await store.beginIntent(stillRunning)

        try await store.append(JournalSample.record(id: finished.id))

        let reopened = JournalStore(directory: directory.url)
        #expect(try await reopened.unfinalisedIntents().map(\.id) == [stillRunning.id])
        #expect(try await reopened.allRecords().map(\.id) == [finished.id])
    }

    @Test("A record with no intent on file is still recorded")
    func recordWithoutIntent() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        let pending = JournalSample.intent()
        try await store.beginIntent(pending)

        // The history was cleared while this tidy was in flight.
        let record = JournalSample.record()
        try await store.append(record)

        #expect(try await store.allRecords() == [record])
        #expect(try await store.unfinalisedIntents() == [pending])
    }

    @Test("Appending a tidy already on record keeps one row for it, the latest")
    func appendIsIdempotent() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        let id = UUID()
        try await store.append(JournalSample.record(id: id, source: "a.pdf"))

        // A retry of a write that could not be confirmed.
        let again = JournalSample.record(id: id, source: "b.pdf")
        try await store.append(again)

        #expect(try await store.allRecords() == [again])
        #expect(try await JournalStore(directory: directory.url).allRecords() == [again])
    }

    @Test("Clearing the history clears unfinished tidies too")
    func deleteAllClearsIntents() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        try await store.beginIntent(JournalSample.intent())
        try await store.append(JournalSample.record())

        try await store.deleteAll()

        let reopened = JournalStore(directory: directory.url)
        #expect(try await reopened.unfinalisedIntents().isEmpty)
        #expect(try await reopened.allRecords().isEmpty)
    }

    @Test("Replacing a record keeps the intents that were waiting")
    func replaceKeepsIntents() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        var record = JournalSample.record()
        try await store.append(record)
        let pending = JournalSample.intent()
        try await store.beginIntent(pending)

        record.markUndone(by: record.undoOperations())
        try await store.replace(record)

        // Every write rewrites the whole file, so a records-only rewrite would
        // retire every unfinished tidy without anybody asking.
        #expect(try await JournalStore(directory: directory.url).unfinalisedIntents() == [pending])
    }
}

@Suite("JournalStore — the file as another build left it")
struct JournalFileShapeTests {
    @Test("A journal written before intents existed reads with none, and gains them on the next write")
    func journalWithoutIntents() async throws {
        let directory = try JournalTempDirectory()
        let recordID = UUID()
        let folderID = UUID()
        // Only the keys a record has always had: every later field defaults.
        try Data("""
        {"schemaVersion": 1, "records": [{"id": "\(recordID)", \
        "performedAt": "2027-01-15T08:00:00Z", "sourceFolderID": {"rawValue": "\(folderID)"}, \
        "entries": [{"sourceRelativePath": "a.pdf", "destinationRelativePath": "PDFs/a.pdf"}]}]}
        """.utf8).write(to: directory.journal)
        let store = JournalStore(directory: directory.url)

        let record = try #require(try await store.allRecords().first)
        #expect(record.id == recordID)
        #expect(record.destinationFolderID == FolderID(rawValue: folderID))
        #expect(record.entries.first?.strategy == .move)
        #expect(try await store.unfinalisedIntents().isEmpty)
        #expect(!(await store.hasLostItsHistory()))

        let intent = JournalSample.intent()
        try await store.beginIntent(intent)
        let reopened = JournalStore(directory: directory.url)
        #expect(try await reopened.allRecords().map(\.id) == [recordID])
        #expect(try await reopened.unfinalisedIntents() == [intent])
    }

    @Test("A key this version does not know is read past, not taken for damage")
    func unknownKeysAreIgnored() async throws {
        let directory = try JournalTempDirectory()
        let recordID = UUID()
        try Data("""
        {"schemaVersion": 2, "compactedAt": "2027-01-01T00:00:00Z", "records": [{"id": "\(recordID)", \
        "performedAt": "2027-01-15T08:00:00Z", "sourceFolderID": {"rawValue": "\(UUID())"}, "colour": "blue", \
        "entries": [{"sourceRelativePath": "a.pdf", "destinationRelativePath": "PDFs/a.pdf", \
        "checksum": "abc"}]}], "intents": []}
        """.utf8).write(to: directory.journal)
        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().map(\.id) == [recordID])
        #expect(!(await store.hasLostItsHistory()))
        #expect(try directory.damagedCopies().isEmpty)
    }

    @Test(
        "Anything that is not a journal is set aside and a new one started",
        arguments: ["null", "[]", "{\"schemaVersion\": 2}", "{\"schemaVersion\": \"2\", \"records\": []}"]
    )
    func notAJournal(contents: String) async throws {
        let directory = try JournalTempDirectory()
        try Data(contents.utf8).write(to: directory.journal)
        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().isEmpty)
        #expect(await store.hasLostItsHistory())
        #expect(try directory.damagedCopies().count == 1)
    }

    @Test("A newer journal this version cannot decode is refused by number and kept, every undo in it")
    func newerUndecodableJournalIsKept() async throws {
        let directory = try JournalTempDirectory()
        let future = JournalStore.currentSchemaVersion + 1
        let written = Data(#"{"schemaVersion": \#(future), "records": [{"from": "the future"}], "intents": 3}"#.utf8)
        try written.write(to: directory.journal)
        let store = JournalStore(directory: directory.url)

        await #expect(throws: RecordStoreError.unsupportedSchema(found: future, supported: JournalStore.currentSchemaVersion)) {
            _ = try await store.allRecords()
        }
        #expect(!(await store.hasLostItsHistory()))
        #expect(try Data(contentsOf: directory.journal) == written)
        #expect(try directory.damagedCopies().isEmpty)
    }

    @Test("The journal is written compactly: one line, no indentation")
    func journalIsCompact() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        try await store.append(JournalSample.record())

        let text = try String(contentsOf: directory.journal, encoding: .utf8)
        #expect(!text.contains("\n  "))
        #expect(try await JournalStore(directory: directory.url).allRecords().count == 1)
    }

    @Test("A zero-byte journal is a journal with nothing in it yet, not a lost one")
    func emptyFileIsNotDamage() async throws {
        let directory = try JournalTempDirectory()
        try Data().write(to: directory.journal)
        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().isEmpty)
        #expect(!(await store.hasLostItsHistory()))
        #expect(try directory.damagedCopies().isEmpty)
    }

    @Test("A journal written by a newer version is not written over by anything this one does")
    func newerJournalIsNeverRewritten() async throws {
        let directory = try JournalTempDirectory()
        let future = JournalStore.currentSchemaVersion + 1
        let written = Data("{\"schemaVersion\": \(future), \"records\": [], \"intents\": []}".utf8)
        try written.write(to: directory.journal)
        let store = JournalStore(directory: directory.url)

        await #expect(throws: RecordStoreError.unsupportedSchema(
            found: future, supported: JournalStore.currentSchemaVersion
        )) {
            try await store.beginIntent(JournalSample.intent())
        }
        await #expect(throws: RecordStoreError.self) {
            try await store.append(JournalSample.record())
        }
        await #expect(throws: RecordStoreError.self) {
            try await store.replace(JournalSample.record())
        }
        await #expect(throws: RecordStoreError.self) {
            _ = try await store.unfinalisedIntents()
        }

        // Stamped with this version's number, it would be read back by the newer
        // build as a journal that never had whatever that build added.
        #expect(try Data(contentsOf: directory.journal) == written)
        #expect(!(await store.hasLostItsHistory()))
    }
}

@Suite("JournalStore — a journal it cannot set aside")
struct UnpreservableJournalTests {
    @Test("A damaged journal that cannot be moved aside is refused and left exactly as it is")
    func damagedJournalIsNotOverwritten() async throws {
        let directory = try JournalTempDirectory()
        let contents = Data("{ this is not valid json".utf8)
        try contents.write(to: directory.journal)
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: directory.journal.path)
        }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: directory.journal.path)
        let store = JournalStore(directory: directory.url)

        await #expect(throws: RecordStoreError.damagedFileNotPreserved(directory.journal)) {
            _ = try await store.allRecords()
        }
        await #expect(throws: RecordStoreError.self) {
            try await store.append(JournalSample.record())
        }

        #expect(try Data(contentsOf: directory.journal) == contents)
        #expect(try directory.damagedCopies().isEmpty)
    }

    @Test("Once the damaged journal can be moved aside, the next read recovers")
    func recoversOnceItCanMoveTheFile() async throws {
        let directory = try JournalTempDirectory()
        try Data("{ this is not valid json".utf8).write(to: directory.journal)
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: directory.journal.path)
        }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: directory.journal.path)
        let store = JournalStore(directory: directory.url)
        await #expect(throws: RecordStoreError.self) {
            _ = try await store.allRecords()
        }

        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: directory.journal.path)

        // A failure that was not remembered as an empty journal: the next
        // read tries again rather than carrying on as if nothing was there.
        #expect(try await store.allRecords().isEmpty)
        #expect(await store.hasLostItsHistory())
        #expect(try directory.damagedCopies().count == 1)
    }
}

@Suite("JournalStore — losing its history")
struct JournalLostHistoryTests {
    @Test("Asked first thing, a store over a damaged journal says its history is gone")
    func answersWithoutBeingReadFirst() async throws {
        let directory = try JournalTempDirectory()
        try Data("{ truncated".utf8).write(to: directory.journal)

        // The launch asks this before anything has listed the records, so the
        // answer has to come from the file rather than from an earlier read.
        #expect(await JournalStore(directory: directory.url).hasLostItsHistory())
    }

    @Test("A readable journal, or none at all, has lost nothing")
    func intactJournalHasLostNothing() async throws {
        let directory = try JournalTempDirectory()
        #expect(!(await JournalStore(directory: directory.url).hasLostItsHistory()))

        try await JournalStore(directory: directory.url).append(JournalSample.record())
        #expect(!(await JournalStore(directory: directory.url).hasLostItsHistory()))
    }

    @Test("Clearing a recovered journal does not make the loss go unreported")
    func clearingKeepsTheFlag() async throws {
        let directory = try JournalTempDirectory()
        try Data("{ truncated".utf8).write(to: directory.journal)
        let store = JournalStore(directory: directory.url)
        #expect(await store.hasLostItsHistory())

        try await store.deleteAll()

        #expect(await store.hasLostItsHistory())
    }
}

@Suite("JournalStore — what goes in comes back out")
struct JournalRoundTripTests {
    @Test(
        "A file's name comes back spelled exactly as it went in",
        arguments: [
            "e\u{301}te\u{301}.png",
            "\u{E9}t\u{E9}.png",
            "日本語の書類.pdf",
            "🗂️ Folder/📄.txt",
            "quote\"d \\ back\\slash.txt",
            "line\nbreak.txt",
            "tab\there.txt",
            "colon:name.txt",
            ".hidden",
            "no-extension",
            String(repeating: "ä", count: 120) + ".txt",
        ]
    )
    func namesRoundTripExactly(name: String) async throws {
        let directory = try JournalTempDirectory()
        let record = JournalSample.record(source: name)
        try await JournalStore(directory: directory.url).append(record)

        let entry = try #require(try await JournalStore(directory: directory.url).allRecords().first?.entries.first)

        // Compared scalar by scalar: `String ==` would call a composed and a
        // decomposed accent equal, and undo puts the file back under exactly
        // this name.
        #expect(Array(entry.sourceRelativePath.unicodeScalars) == Array(name.unicodeScalars))
        #expect(Array(entry.destinationRelativePath.unicodeScalars) == Array("Sorted/\(name)".unicodeScalars))
    }

    @Test("Tidies recorded at the same moment are all kept")
    func concurrentAppendsAreAllKept() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        let records = (0 ..< 40).map { JournalSample.record(folder: "Folder \($0)") }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for record in records {
                group.addTask { try await store.append(record) }
            }
            try await group.waitForAll()
        }

        // One lost among them would be a tidy nobody can undo.
        let reopened = JournalStore(directory: directory.url)
        #expect(Set(try await reopened.allRecords().map(\.id)) == Set(records.map(\.id)))
    }

    @Test("Intents and records written at the same moment all land")
    func concurrentIntentsAndRecords() async throws {
        let directory = try JournalTempDirectory()
        let store = JournalStore(directory: directory.url)
        let intents = (0 ..< 20).map { _ in JournalSample.intent() }
        let finishing = intents.prefix(10)

        for intent in intents {
            try await store.beginIntent(intent)
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for intent in finishing {
                group.addTask { try await store.append(JournalSample.record(id: intent.id)) }
            }
            try await group.waitForAll()
        }

        let reopened = JournalStore(directory: directory.url)
        #expect(Set(try await reopened.unfinalisedIntents().map(\.id)) == Set(intents.dropFirst(10).map(\.id)))
        #expect(Set(try await reopened.allRecords().map(\.id)) == Set(finishing.map(\.id)))
    }
}
