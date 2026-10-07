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
        /// Absent from journals written before a tidy wrote down what it was
        /// about to do; optional so those still decode as they always did.
        var intents: [TidyIntent]?
    }

    /// The journal as this version works with it.
    ///
    /// Held together rather than as two caches: every write rewrites the whole
    /// file, and a records-only write that forgot the intents would retire them
    /// all without anybody asking.
    private struct Contents {
        var records: [TidyRecord] = []
        var intents: [TidyIntent] = []
    }

    /// 2 added the intents a tidy writes before it moves anything. A journal
    /// carrying them must not be read by a build that would drop them on its
    /// next write, which is what the version guard below is for.
    static let currentSchemaVersion = 2

    private let store: JSONDocumentStore<Document>
    private var cache: Contents?

    /// Set when the journal on disk could not be read, so the app can tell the
    /// user their undo history is gone rather than showing an empty list as if
    /// they had never tidied anything.
    public private(set) var recoveredFromDamagedJournal = false

    public init(directory: URL) {
        self.store = JSONDocumentStore(
            url: directory.appending(path: "journal.json", directoryHint: .notDirectory),
            isPrettyPrinted: false
        )
    }

    /// Reads the file if it has not been read yet, so the answer is about the
    /// journal on disk rather than about whether anyone has asked for it.
    public func hasLostItsHistory() async -> Bool {
        _ = try? loadedContents()
        return recoveredFromDamagedJournal
    }

    public func allRecords() async throws -> [TidyRecord] {
        try loadedContents().records
    }

    public func unfinalisedIntents() async throws -> [TidyIntent] {
        try loadedContents().intents
    }

    /// Writes down a tidy that is about to happen.
    ///
    /// Persisted on its own, before the caller moves a file, so the window
    /// between the first move and the record is one the journal can account
    /// for. Re-beginning an id that is already down replaces it rather than
    /// filing it twice.
    public func beginIntent(_ intent: TidyIntent) async throws {
        var contents = try loadedContents()
        contents.intents.removeAll { $0.id == intent.id }
        contents.intents.append(intent)
        try persist(contents)
    }

    /// Records a finished tidy and retires the intent that preceded it.
    ///
    /// One write, not two: a record stored and an intent retired separately
    /// could be interrupted in between, leaving a finished tidy still flagged
    /// as one that may have half happened.
    ///
    /// Appending an id that is already down replaces it rather than recording
    /// one tidy twice, so a caller that retries a write it could not confirm
    /// cannot leave two rows for the same files.
    public func append(_ record: TidyRecord) async throws {
        var contents = try loadedContents()
        contents.records.removeAll { $0.id == record.id }
        contents.records.append(record)
        contents.intents.removeAll { $0.id == record.id }
        try persist(contents)
    }

    /// Updating a record that is no longer there is not an error: the only way
    /// that happens is the history being cleared while an undo was in flight,
    /// and there is then nothing left to update.
    ///
    /// This is safe *because* `deleteAll` is the only removal path. If a
    /// per-record delete is ever added, this silent return becomes a lost write
    /// and must be revisited.
    public func replace(_ record: TidyRecord) async throws {
        var contents = try loadedContents()
        guard let index = contents.records.firstIndex(where: { $0.id == record.id }) else { return }
        contents.records[index] = record
        try persist(contents)
    }

    public func deleteAll() async throws {
        try persist(Contents())
    }

    /// The journal, read once and then held.
    ///
    /// Synchronous on purpose. `append`, `beginIntent` and `replace` read,
    /// change and write, and an `await` between the read and the write is a
    /// point where a second call could run in between on this actor — two
    /// appends interleaved there would leave one of the two tidies unrecorded,
    /// and unrecorded means un-undoable.
    private func loadedContents() throws -> Contents {
        if let cache { return cache }

        let document: Document?
        do {
            document = try store.load(newestSchema: Self.currentSchemaVersion)
        } catch let refusal as RecordStoreError {
            // Written by a newer build, or not readable just now. Neither says
            // the file is damaged, and setting it aside would take every undo
            // with it: it is refused and left exactly as it is, and asked
            // again next time.
            throw refusal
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
                throw RecordStoreError.damagedFileNotPreserved(store.fileURL)
            }
            recoveredFromDamagedJournal = true
            cache = Contents()
            return Contents()
        }

        guard let document else {
            cache = Contents()
            return Contents()
        }

        guard document.schemaVersion <= Self.currentSchemaVersion else {
            // Written by a newer build. Refuse rather than read it as this
            // version understands it: an undo built from fields we silently
            // dropped would put files somewhere they never were.
            throw RecordStoreError.unsupportedSchema(
                found: document.schemaVersion,
                supported: Self.currentSchemaVersion
            )
        }

        // An older journal has the shape this version reads, so it is taken as
        // it stands; the next write stamps it with the current number. One
        // written before intents existed simply has none, which is the truth:
        // nothing it recorded was ever left half done without saying so.
        let contents = Contents(records: document.records, intents: document.intents ?? [])
        cache = contents
        return contents
    }

    private func persist(_ contents: Contents) throws {
        try store.save(
            Document(
                schemaVersion: Self.currentSchemaVersion,
                records: contents.records,
                intents: contents.intents
            )
        )
        cache = contents
    }
}
