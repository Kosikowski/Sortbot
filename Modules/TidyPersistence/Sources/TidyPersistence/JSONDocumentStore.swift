public import Foundation

/// Reads and writes one JSON document atomically.
///
/// A schema-versioned document rather than a database: the data is small, and a
/// plain file keeps migration and debugging trivial — you can read a user's
/// state in a text editor when diagnosing a report.
public struct JSONDocumentStore<Document: Codable & Sendable>: Sendable {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    public var fileURL: URL { url }

    public func load() throws -> Document? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // Nothing written yet. Asking first and reading after would answer
            // the same question twice and still race with anything that removed
            // the file in between; a read that says "not there" is the answer.
            return nil
        }
        guard !data.isEmpty else { return nil }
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
        let data = try Self.encoder.encode(document)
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

    public func delete() throws {
        let fileManager = FileManager()
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

public enum DocumentStoreError: Error, Equatable, Sendable {
    /// A document that could not be read could not be moved aside either, so it
    /// was left exactly where it is. Starting fresh over the top of it would
    /// destroy the only copy of whatever it still holds.
    case damagedFileNotPreserved(URL)
}

public enum ApplicationSupportLocation {
    /// `~/Library/Application Support/<bundle id>` — inside the sandbox container
    /// when sandboxed, which is where this app's state belongs.
    public static func directory(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "TidyFolder"
    ) -> URL {
        let base = FileManager().urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appending(path: bundleIdentifier, directoryHint: .isDirectory)
    }
}
