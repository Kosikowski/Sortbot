import Foundation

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
