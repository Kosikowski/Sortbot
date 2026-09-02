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
        guard FileManager().fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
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
    public func preserveDamagedFile() throws {
        let fileManager = FileManager()
        guard fileManager.fileExists(atPath: url.path) else { return }

        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let backup = url.deletingLastPathComponent()
            .appending(path: "\(url.lastPathComponent).damaged-\(stamp)")
        try? fileManager.removeItem(at: backup)
        try fileManager.moveItem(at: url, to: backup)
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
