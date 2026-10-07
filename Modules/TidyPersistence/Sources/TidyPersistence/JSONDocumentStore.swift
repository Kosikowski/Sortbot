public import Foundation
internal import TidyApplication

/// Reads and writes one JSON document atomically.
///
/// A schema-versioned document rather than a database: the data is small, and a
/// plain file keeps migration and debugging trivial — you can read a user's
/// state in a text editor when diagnosing a report.
public struct JSONDocumentStore<Document: Codable & Sendable>: Sendable {
    private let url: URL
    private let isPrettyPrinted: Bool

    /// - Parameter isPrettyPrinted: laid out for a person to read. The state is,
    ///   because it is small and read when diagnosing a report; the journal is
    ///   not, because it holds a line for every file ever moved and is written
    ///   whole on every tidy and undo, and indentation roughly doubled that.
    public init(url: URL, isPrettyPrinted: Bool = true) {
        self.url = url
        self.isPrettyPrinted = isPrettyPrinted
    }

    public var fileURL: URL { url }

    /// The number a document is stamped with, read on its own before the rest.
    private struct Header: Decodable {
        let schemaVersion: Int?
    }

    /// Reads the document, refusing one written by a newer version.
    ///
    /// Throws:
    /// - `RecordStoreError.unsupportedSchema` for a document stamped with a
    ///   number above `newestSchema`, judged from the number alone. A newer
    ///   document that this version cannot decode used to fail the decode
    ///   first, and a failed decode is how damage is recognised — so going back
    ///   to an older build set the newer build's settings and history aside as
    ///   damaged and started again from nothing.
    /// - `RecordStoreError.unreadable` when reading the file failed in a way
    ///   that passes — the disk did not answer, the read timed out. Nothing
    ///   about the contents is known, so it is no reason to set the file
    ///   aside, and the next read may well work.
    /// - Anything else for a document that will not read as it stands — not
    ///   JSON this version can make sense of, no permission to read it, a
    ///   folder where the file should be: damage, which the caller sets aside
    ///   so the app can start at all.
    public func load(newestSchema: Int) throws -> Document? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // Nothing written yet. Asking first and reading after would answer
            // the same question twice and still race with anything that removed
            // the file in between; a read that says "not there" is the answer.
            return nil
        } catch where Self.isPassing(error) {
            throw RecordStoreError.unreadable(url)
        }
        guard !data.isEmpty else { return nil }
        if let version = (try? Self.decoder.decode(Header.self, from: data))?.schemaVersion,
           version > newestSchema {
            throw RecordStoreError.unsupportedSchema(found: version, supported: newestSchema)
        }
        return try Self.decoder.decode(Document.self, from: data)
    }

    /// Atomic so a crash mid-write can never leave a truncated file that would
    /// lose the user's rules or, worse, their undo history.
    public func save(_ document: Document) throws {
        let fileManager = FileManager()
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try encoder.encode(document)
        try data.write(to: url, options: .atomic)
    }

    /// Moves an unreadable document aside instead of letting the next write
    /// overwrite it. Whatever it held may still be recoverable by hand.
    ///
    /// Returns where it was put, or `nil` when there was nothing to preserve.
    @discardableResult
    public func preserveDamagedFile() throws -> URL? {
        let fileManager = FileManager()
        guard fileManager.fileExists(atPath: url.path) else { return nil }

        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let base = url.deletingLastPathComponent()
            .appending(path: "\(url.lastPathComponent).damaged-\(stamp)")

        // The stamp is only good to the second, and two failures can fall inside
        // one: a fixed name would overwrite the copy taken moments ago, which is
        // the copy the user may still be recovering from.
        var backup = base
        var attempt = 2
        while fileManager.fileExists(atPath: backup.path) {
            backup = URL(fileURLWithPath: "\(base.path)-\(attempt)")
            attempt += 1
        }

        try fileManager.moveItem(at: url, to: backup)
        return backup
    }

    /// The errors that say the disk let the read down this time rather than
    /// that the file is wrong: an I/O error, a timeout, a busy or vanished
    /// device. Set aside on one of those, a whole history would be lost to a
    /// moment's trouble.
    static func isPassing(_ error: any Error) -> Bool {
        let underlying = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError) ?? (error as NSError)
        guard underlying.domain == NSPOSIXErrorDomain else { return false }
        let passing: Set<Int32> = [EIO, EAGAIN, EINTR, EBUSY, ETIMEDOUT, ENXIO, ENETDOWN, ENETUNREACH, EHOSTDOWN, EHOSTUNREACH]
        return passing.contains(Int32(underlying.code))
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = isPrettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

public enum ApplicationSupportLocation {
    /// `~/Library/Application Support/<bundle id>` — inside the sandbox container
    /// when sandboxed, which is where this app's state belongs.
    public static func directory(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "Sortbot"
    ) -> URL {
        let base = FileManager().urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appending(path: bundleIdentifier, directoryHint: .isDirectory)
    }
}
