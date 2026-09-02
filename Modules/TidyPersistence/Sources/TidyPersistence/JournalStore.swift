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

    public init(directory: URL) {
        self.store = JSONDocumentStore(
            url: directory.appending(path: "journal.json", directoryHint: .notDirectory)
        )
    }

    public func allRecords() async throws -> [TidyRecord] {
        if let cache { return cache }
        let records = try store.load()?.records ?? []
        cache = records
        return records
    }

    public func append(_ record: TidyRecord) async throws {
        var records = try await allRecords()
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
        var records = try await allRecords()
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        records[index] = record
        try persist(records)
    }

    public func deleteAll() async throws {
        try persist([])
    }

    private func persist(_ records: [TidyRecord]) throws {
        try store.save(Document(schemaVersion: Self.currentSchemaVersion, records: records))
        cache = records
    }
}
