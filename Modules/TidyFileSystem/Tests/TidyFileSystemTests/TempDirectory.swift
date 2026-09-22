import Foundation
import TidyFileSystem

/// A real directory in the system temp area, removed when the test finishes.
///
/// The file-moving code is worth testing against a real file system: volume
/// semantics, name collisions and permission errors are exactly what a fake
/// would paper over.
final class TempDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyFolderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func makeFile(_ relativePath: String, contents: String = "x") throws -> URL {
        let fileURL = url.appending(path: relativePath, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(contents.utf8).write(to: fileURL)
        return fileURL
    }

    @discardableResult
    func makeDirectory(_ relativePath: String) throws -> URL {
        let directoryURL = url.appending(path: relativePath, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL
    }

    func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(
            atPath: url.appending(path: relativePath).path
        )
    }

    func contents(of relativePath: String) throws -> String {
        let data = try Data(contentsOf: url.appending(path: relativePath))
        return String(decoding: data, as: UTF8.self)
    }

    func names(in relativePath: String = "") throws -> Set<String> {
        let directory = relativePath.isEmpty
            ? url
            : url.appending(path: relativePath, directoryHint: .isDirectory)
        return Set(
            try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ).map(\.lastPathComponent)
        )
    }
}

/// A Trash of the test's own, so a test that replaces a file does not fill the
/// one in the developer's Dock.
final class TestTrash {
    let directory: TempDirectory

    init() throws {
        directory = try TempDirectory()
    }

    var trash: FileSystemMover.Trash {
        let root = directory.url
        return { url in
            let trashed = root.appending(
                path: "\(UUID().uuidString)-\(url.lastPathComponent)",
                directoryHint: .notDirectory
            )
            try FileManager().moveItem(at: url, to: trashed)
            return trashed
        }
    }

    /// Stands in for a volume with no Trash, where nothing can be sent to one.
    static let refusing: FileSystemMover.Trash = { _ in
        throw CocoaError(.fileWriteNoPermission)
    }

    /// The bytes of everything in this Trash, as text.
    func trashedContents() throws -> Set<String> {
        Set(try directory.names().map { try directory.contents(of: $0) })
    }
}
