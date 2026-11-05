import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

/// Outside the sandbox a rename keeps the flag anyway, so these pin the route
/// taken. docs/05 has what the sandbox does to each route.
@Suite("Moving quarantined files")
struct QuarantineMoveTests {
    private static let flag = "0083;66000000;Safari;ABCD"

    private func setFlag(_ url: URL) throws {
        let result = setxattr(url.path, "com.apple.quarantine", Self.flag, Self.flag.utf8.count, 0, 0)
        try #require(result == 0)
    }

    private func flagValue(_ url: URL) -> String? {
        var buffer = [UInt8](repeating: 0, count: 128)
        let count = getxattr(url.path, "com.apple.quarantine", &buffer, buffer.count, 0, 0)
        return count < 0 ? nil : String(decoding: buffer[0..<count], as: UTF8.self)
    }

    private func move(_ source: String, _ destination: String, in directory: TempDirectory) async throws -> MoveOutcome {
        try await FileSystemMover().perform(
            MoveRequest(
                operations: [
                    FileOperation(
                        sourceRelativePath: source,
                        destinationRelativePath: destination,
                        resolution: .keepBoth
                    )
                ],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )
    }

    @Test("A clean file is renamed")
    func cleanFileIsRenamed() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("tool.sh")

        let outcome = try await move("tool.sh", "Code/tool.sh", in: directory)

        #expect(outcome.completed.first?.strategy == .move)
    }

    @Test("A flagged file is copied on the same volume, and keeps its flag and permissions")
    func flaggedFileIsCopied() async throws {
        let directory = try TempDirectory()
        let source = try directory.makeFile("tool.sh")
        try FileManager().setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
        try setFlag(source)

        let outcome = try await move("tool.sh", "Code/tool.sh", in: directory)

        let moved = directory.url.appending(path: "Code/tool.sh")
        #expect(outcome.failures.isEmpty)
        #expect(outcome.completed.first?.strategy == .copyThenDelete)
        #expect(flagValue(moved) == Self.flag)
        #expect(!FileManager().fileExists(atPath: source.path))
        let permissions = try FileManager().attributesOfItem(atPath: moved.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o755)
    }

    @Test("A package flagged at its top is copied")
    func flaggedPackage() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Tool.app/Contents/Info.plist")
        try setFlag(directory.url.appending(path: "Tool.app"))

        let outcome = try await move("Tool.app", "Apps/Tool.app", in: directory)

        #expect(outcome.completed.first?.strategy == .copyThenDelete)
        // Copying a folder rewrites its flag, so only that it has one is pinned.
        #expect(flagValue(directory.url.appending(path: "Apps/Tool.app")) != nil)
    }

    @Test("A folder with a flagged file inside is copied, and the file keeps its flag")
    func flaggedInsideFolder() async throws {
        let directory = try TempDirectory()
        let inner = try directory.makeFile("Kit/bin/tool")
        try setFlag(inner)

        let outcome = try await move("Kit", "Sorted/Kit", in: directory)

        #expect(outcome.completed.first?.strategy == .copyThenDelete)
        #expect(flagValue(directory.url.appending(path: "Sorted/Kit/bin/tool")) == Self.flag)
    }

    @Test("A flag is seen on a link itself, and a link's target is not looked at")
    func linksAreNotFollowed() throws {
        let directory = try TempDirectory()
        let target = try directory.makeFile("target")
        try setFlag(target)
        let link = directory.url.appending(path: "link")
        try FileManager().createSymbolicLink(at: link, withDestinationURL: target)

        #expect(!FileSystemMover.carriesQuarantine(link, fileManager: FileManager()))
    }
}
