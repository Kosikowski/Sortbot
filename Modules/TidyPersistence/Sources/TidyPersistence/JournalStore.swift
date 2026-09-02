public import Foundation
public import TidyApplication
public import TidyDomain

/// The undo journal on disk.
///
/// Undo is the feature users say they bought the app for, so the journal is kept
/// deliberately dull: an append-only document, written atomically, never pruned
/// behind the user's back.
public actor JournalStore: JournalStoring {
    struct Document: Codable, Sendable {
        var schemaVersion: Int
        var records: [TidyRecord]
    }

    static let currentSchemaVersion = 1

    private let store: JSONDocumentStore<Document>
    private var cache: [TidyRecord]?

    /// Set when the journal on disk could not be read, so the app can tell the
    /// user their undo history is gone rather than showing an empty list as if
    /// they had never tidied anything.
    public private(set) var recoveredFromDamagedJournal = false

    public init(directory: URL) {
        self.store = JSONDocumentStore(
            url: directory.appending(path: "journal.json", directoryHint: .notDirectory)
        )
    }

    public func allRecords() async throws -> [TidyRecord] {
        try loadedRecords()
    }

    public func append(_ record: TidyRecord) async throws {
        var records = try loadedRecords()
        records.append(record)
        try persist(records)
    }

    /// Updating a record that is no longer there is not an error: the only way
    /// that happens is the history being cleared while an undo was in flight,
    /// and there is then nothing left to update.
    ///
    /// This is safe *because* `deleteAll` is the only removal path. If a
    /// per-record delete is ever added, this silent return becomes a lost write
    /// and must be revisited.
    public func replace(_ record: TidyRecord) async throws {
        var records = try loadedRecords()
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        records[index] = record
        try persist(records)
    }

    public func deleteAll() async throws {
        try persist([])
    }

    /// The journal, read once and then held.
    ///
    /// Synchronous on purpose. `append` and `replace` read, change and write,
    /// and an `await` between the read and the write is a point where a second
    /// call could run in between on this actor — two appends interleaved there
    /// would leave one of the two tidies unrecorded, and unrecorded means
    /// un-undoable.
    private func loadedRecords() throws -> [TidyRecord] {
        if let cache { return cache }

        let document: Document?
        do {
            document = try store.load()
        } catch {
            // Every append reads the journal first, so an unreadable file does
            // not fail once: it fails every time, and undo silently stops
            // recording for good. The file is moved aside — it may still be
            // readable by hand — and a new journal started in its place.
            do {
                try store.preserveDamagedFile()
            } catch {
                // Without that copy, the next append would write straight over
                // history the user may still need.
                throw DocumentStoreError.damagedFileNotPreserved(store.fileURL)
            }
            recoveredFromDamagedJournal = true
            cache = []
            return []
        }

        guard let document else {
            cache = []
            return []
        }

        guard document.schemaVersion <= Self.currentSchemaVersion else {
            // Written by a newer build. Refuse rather than read it as this
            // version understands it: an undo built from fields we silently
            // dropped would put files somewhere they never were.
            throw JournalStoreError.unsupportedSchema(
                found: document.schemaVersion,
                supported: Self.currentSchemaVersion
            )
        }

        // An older journal has the shape this version reads, so it is taken as
        // it stands; the next write stamps it with the current number.
        cache = document.records
        return document.records
    }

    private func persist(_ records: [TidyRecord]) throws {
        try store.save(Document(schemaVersion: Self.currentSchemaVersion, records: records))
        cache = records
    }
}

public enum JournalStoreError: Error, Equatable, Sendable {
    /// The journal was written by a newer build, whose fields this version has
    /// no way to keep. Undo is the feature this file exists for, so it is
    /// refused rather than read approximately.
    case unsupportedSchema(found: Int, supported: Int)
}
