import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

@Suite("Scanning the top of a drive")
struct DriveRootScanTests {
    private func scan(_ directory: TempDirectory, isVolumeRoot: Bool, skipsHidden: Bool = true) async throws -> [String] {
        let scanner = FileSystemScanner(
            measure: ImageSizeReader.measure,
            isVolumeRoot: { _ in isVolumeRoot }
        )
        var exclusions = ExclusionPolicy.standard
        exclusions.skipsHiddenFiles = skipsHidden
        return try await scanner.scan(ScanRequest(
            sourceRoot: directory.url,
            options: .standard,
            readsPixelSizes: false,
            exclusions: exclusions
        )).candidates.map(\.relativePath)
    }

    private func makeDrive(bootable: Bool) throws -> TempDirectory {
        let drive = try TempDirectory()
        try drive.makeFile("photo.png")
        try drive.makeFile(".fseventsd/log")
        try drive.makeFile("Library/notes.txt")
        if bootable { try drive.makeFile("System/Library/CoreServices/SystemVersion.plist") }
        return drive
    }

    @Test("What macOS keeps on a drive is skipped, even with hidden files switched on")
    func housekeepingIsSkipped() async throws {
        let paths = try await scan(makeDrive(bootable: false), isVolumeRoot: true, skipsHidden: false)
        #expect(paths.contains("photo.png"))
        #expect(!paths.contains { $0.hasPrefix(".fseventsd") })
    }

    @Test("On a data drive, Library is just a folder")
    func dataDriveKeepsLibrary() async throws {
        let paths = try await scan(makeDrive(bootable: false), isVolumeRoot: true)
        #expect(paths.contains("Library"))
    }

    @Test("On a bootable drive, its system is left alone and the rest is sorted")
    func bootableDrive() async throws {
        let paths = try await scan(makeDrive(bootable: true), isVolumeRoot: true)
        #expect(paths.contains("photo.png"))
        #expect(!paths.contains { $0.hasPrefix("Library") || $0.hasPrefix("System") })
    }

    @Test("An ordinary folder that looks like a system is not treated as a drive")
    func ordinaryFolder() async throws {
        let paths = try await scan(makeDrive(bootable: true), isVolumeRoot: false)
        #expect(paths.contains("Library"))
        #expect(paths.contains("System"))
    }

    @Test("A folder that refuses to be listed says so, rather than reading as empty", .enabled(if: getuid() != 0))
    func refusedFolder() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("a.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: directory.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.url.path) }

        await #expect(throws: ScanError.accessDenied(directory.url)) {
            try await scan(directory, isVolumeRoot: false)
        }
        #expect(ScanError.accessDenied(directory.url).localizedDescription.contains("System Settings"))
    }

    @Test("A read-only drive is reported, and a folder here is not")
    func readOnly() throws {
        let directory = try TempDirectory()
        #expect(!FileSystemScanner().isOnReadOnlyDrive(directory.url))
        let scanner = FileSystemScanner(measure: ImageSizeReader.measure, isReadOnly: { _ in true })
        #expect(scanner.isOnReadOnlyDrive(directory.url))
    }
}
