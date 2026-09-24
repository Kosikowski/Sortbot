import Foundation
import Testing
import TidyFileSystem

@Suite("FolderIdentity")
struct FolderIdentityTests {
    @Test("A folder keeps its identity when renamed, and another folder has its own")
    func survivesRename() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "FolderIdentity-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let before = root.appending(path: "Downloads", directoryHint: .isDirectory)
        let other = root.appending(path: "Desktop", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

        let identity = try #require(FolderIdentity.of(before))
        let after = root.appending(path: "Old Downloads", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: before, to: after)

        #expect(FolderIdentity.of(after) == identity)
        #expect(FolderIdentity.of(other) != identity)
    }

    @Test("Nothing that is not there has an identity")
    func missingFolder() {
        #expect(FolderIdentity.of(URL(fileURLWithPath: "/no/such/\(UUID().uuidString)")) == nil)
    }
}
