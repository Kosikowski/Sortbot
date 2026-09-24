import Foundation
import Testing
import TidyApplication
@testable import TidyFileSystem

@Suite("CloudFileMaterializer — files that are not in the cloud")
struct CloudMaterializerLocalTests {
    private let materializer = CloudFileMaterializer(pollInterval: .milliseconds(10))

    @Test("Folders, links to local files and names spelt either way are already here")
    func localItemsAreAlreadyHere() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Projects")
        let target = try directory.makeFile("Elsewhere/report.pdf")
        try FileManager.default.createSymbolicLink(at: directory.url.appending(path: "report link"), withDestinationURL: target)
        try directory.makeFile("Cafe\u{301}.txt")

        let downloaded = await materializer.materialize(
            ["Projects", "report link", "Caf\u{E9}.txt"],
            under: directory.url,
            timeout: .seconds(1)
        )

        // Answered in the caller's spelling, which is the one it will look up.
        #expect(downloaded == ["Projects", "report link", "Caf\u{E9}.txt"])
    }

    @Test("A file that is not there is never waited for, and does not hold up the rest")
    func missingFilesAreNotWaitedFor() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("here.txt")
        try FileManager.default.createSymbolicLink(
            at: directory.url.appending(path: "dangling"),
            withDestinationURL: directory.url.appending(path: "never-existed")
        )
        let started = ContinuousClock.now

        let downloaded = await materializer.materialize(
            ["here.txt", "gone.txt", "dangling"],
            under: directory.url,
            timeout: .seconds(60)
        )

        #expect(downloaded == ["here.txt"])
        // Nothing was asked for, so there is nothing to wait out the timeout on.
        #expect(ContinuousClock.now - started < .seconds(60))
    }

    @Test(
        "A file in a folder it cannot look into is not reported as downloaded",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func fileBehindAnUnreadableFolder() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Locked/inside.txt")
        let locked = directory.url.appending(path: "Locked", directoryHint: .isDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let downloaded = await materializer.materialize(["Locked/inside.txt"], under: directory.url, timeout: .seconds(1))

        #expect(downloaded.isEmpty)
    }

    @Test("A file asked for twice is answered once")
    func duplicatesCollapse() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("a.txt")

        let downloaded = await materializer.materialize(["a.txt", "a.txt"], under: directory.url, timeout: .seconds(1))

        #expect(downloaded == ["a.txt"])
    }

    @Test("Asked by a task already cancelled, it still says what is already here")
    func cancelledCallerStillHearsWhatIsLocal() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("a.txt")
        let root = directory.url
        let materializer = materializer

        let task = Task {
            await materializer.materialize(["a.txt", "gone.txt"], under: root, timeout: .seconds(60))
        }
        task.cancel()

        #expect(await task.value == ["a.txt"])
    }
}
