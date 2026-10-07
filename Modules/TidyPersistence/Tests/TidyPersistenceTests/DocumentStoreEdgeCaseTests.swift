import Foundation
import Testing
import TidyApplication
@testable import TidyPersistence

/// A real directory, removed when the test finishes — permissions put back
/// first, so a test that locked it can still be cleaned up after.
private final class DocumentTempDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyPersistence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func lock() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: url.path)
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }
}

private struct DocumentSample: Codable, Sendable, Equatable {
    var name: String
    var value: Double = 1
    var when: Date?
}

@Suite("JSONDocumentStore — a write that fails")
struct DocumentStoreFailedWriteTests {
    @Test("A document that cannot be encoded leaves the one on disk as it was")
    func encodingFailureKeepsTheOldFile() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        let store = JSONDocumentStore<DocumentSample>(url: url)
        try store.save(DocumentSample(name: "before"))
        let before = try Data(contentsOf: url)

        // JSON has no NaN, so this fails after the file is chosen but before
        // anything is written.
        #expect(throws: EncodingError.self) {
            try store.save(DocumentSample(name: "after", value: .nan))
        }

        #expect(try Data(contentsOf: url) == before)
    }

    @Test("A folder it cannot write into leaves the document on disk readable and unchanged")
    func readOnlyFolderKeepsTheOldFile() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        let store = JSONDocumentStore<DocumentSample>(url: url)
        try store.save(DocumentSample(name: "before"))
        try directory.lock()

        #expect(throws: (any Error).self) {
            try store.save(DocumentSample(name: "after"))
        }

        #expect(try store.load(newestSchema: 1) == DocumentSample(name: "before"))
    }

    @Test("A save replaces the file whole rather than rewriting it in place")
    func saveReplacesRatherThanTruncates() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        let store = JSONDocumentStore<DocumentSample>(url: url)
        try store.save(DocumentSample(name: "before"))
        let before = try Data(contentsOf: url)
        let witness = directory.url.appending(path: "witness.json")
        try FileManager.default.linkItem(at: url, to: witness)

        try store.save(DocumentSample(name: "after"))

        // A second name for the old file still holds the old bytes: the new
        // document went in beside it and was swapped in, so there was never a
        // moment when the only copy was half written.
        #expect(try Data(contentsOf: witness) == before)
        #expect(try store.load(newestSchema: 1) == DocumentSample(name: "after"))
    }

    @Test("Saves racing each other leave one whole document, never a mixture")
    func concurrentSavesLeaveOneWholeDocument() async throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        let names = (0 ..< 24).map { "writer \($0) " + String(repeating: "x", count: $0 * 200) }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for name in names {
                group.addTask { try JSONDocumentStore<DocumentSample>(url: url).save(DocumentSample(name: name)) }
            }
            try await group.waitForAll()
        }

        let survivor = try #require(try JSONDocumentStore<DocumentSample>(url: url).load(newestSchema: 1))
        #expect(names.contains(survivor.name))
    }
}

@Suite("JSONDocumentStore — the file a person might open")
struct DocumentStoreFormatTests {
    @Test("Dates are written as ISO 8601 text and read back from it")
    func datesAreISO8601() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        let store = JSONDocumentStore<DocumentSample>(url: url)
        let when = Date(timeIntervalSince1970: 1_800_000_000)

        try store.save(DocumentSample(name: "dated", when: when))

        #expect(try String(contentsOf: url, encoding: .utf8).contains("\"2027-01-15T08:00:00Z\""))
        #expect(try store.load(newestSchema: 1)?.when == when)
    }

    @Test("A time is kept to the whole second")
    func subsecondsAreDropped() throws {
        let directory = try DocumentTempDirectory()
        let store = JSONDocumentStore<DocumentSample>(url: directory.url.appending(path: "doc.json"))

        try store.save(DocumentSample(name: "dated", when: Date(timeIntervalSince1970: 1_800_000_000.75)))

        #expect(try store.load(newestSchema: 1)?.when == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test("Keys are written in a stable order, one per line")
    func outputIsSortedAndReadable() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")

        try JSONDocumentStore<DocumentSample>(url: url).save(DocumentSample(name: "tidy", value: 2))

        // Two saves of the same state are the same bytes, so a diff of the
        // file shows what changed and nothing else.
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        #expect(lines == ["{", "\"name\" : \"tidy\",", "\"value\" : 2", "}"])
    }

    @Test("Keys it does not know are read past")
    func unknownKeysAreIgnored() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        try Data("{\"name\": \"tidy\", \"value\": 3, \"addedLater\": [1, 2]}".utf8).write(to: url)

        #expect(try JSONDocumentStore<DocumentSample>(url: url).load(newestSchema: 1) == DocumentSample(name: "tidy", value: 3))
    }

    @Test("A document missing a key it needs is an error, not an empty document")
    func missingRequiredKeyThrows() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        try Data("{\"value\": 3}".utf8).write(to: url)

        #expect(throws: DecodingError.self) {
            _ = try JSONDocumentStore<DocumentSample>(url: url).load(newestSchema: 1)
        }
    }

    @Test("A document in a folder named in any script round-trips")
    func unicodeFolderRoundTrips() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "Zaz\u{301}o\u{301}łc\u{301} ĝęślą 日本/doc.json")
        let store = JSONDocumentStore<DocumentSample>(url: url)

        try store.save(DocumentSample(name: "żółw"))

        #expect(try store.load(newestSchema: 1) == DocumentSample(name: "żółw"))
        #expect(store.fileURL == url)
    }
}

@Suite("JSONDocumentStore — setting a damaged file aside")
struct DocumentStorePreserveTests {
    @Test("Three failures inside a second keep three copies")
    func threeCopiesStayApart() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "state.json")
        let store = JSONDocumentStore<DocumentSample>(url: url)
        var copies: [URL] = []

        for contents in ["first", "second", "third"] {
            try Data(contents.utf8).write(to: url)
            copies.append(try #require(try store.preserveDamagedFile()))
        }

        #expect(Set(copies).count == 3)
        #expect(try copies.map { try String(contentsOf: $0, encoding: .utf8) } == ["first", "second", "third"])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("A copy is named for the file it came from, beside it, with no colons in the name")
    func copyIsNamedForItsOriginal() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "state.json")
        try Data("x".utf8).write(to: url)

        let copy = try #require(try JSONDocumentStore<DocumentSample>(url: url).preserveDamagedFile())

        #expect(copy.deletingLastPathComponent().standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL)
        #expect(copy.lastPathComponent.hasPrefix("state.json.damaged-"))
        // Finder shows a colon as a slash, and a person has to find this file.
        #expect(!copy.lastPathComponent.contains(":"))
    }
}

@Suite("Application Support location")
struct ApplicationSupportLocationTests {
    @Test("State lives in the user's Application Support, in a folder named for the app")
    func namedForTheApp() throws {
        let base = try #require(
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        )

        let directory = ApplicationSupportLocation.directory(bundleIdentifier: "com.example.Tidy")

        #expect(directory.lastPathComponent == "com.example.Tidy")
        #expect(directory.deletingLastPathComponent().standardizedFileURL == base.standardizedFileURL)
        #expect(directory.hasDirectoryPath)
    }

    @Test("Without a bundle identifier to go on, it still names a folder inside Application Support")
    func defaultIsInsideApplicationSupport() throws {
        let base = try #require(
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        )

        let directory = ApplicationSupportLocation.directory()

        #expect(directory.deletingLastPathComponent().standardizedFileURL == base.standardizedFileURL)
        #expect(!directory.lastPathComponent.isEmpty)
    }
}

@Suite("JSONDocumentStore — a read that fails")
struct DocumentStoreFailedReadTests {
    private func cocoa(posix code: Int32) -> any Error {
        CocoaError(.fileReadUnknown, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))])
    }

    @Test("A disk that did not answer, or a read that timed out, is a moment's trouble", arguments: [EIO, ETIMEDOUT, EAGAIN, ENXIO, EBUSY])
    func passingErrors(code: Int32) {
        #expect(JSONDocumentStore<DocumentSample>.isPassing(cocoa(posix: code)))
        #expect(JSONDocumentStore<DocumentSample>.isPassing(NSError(domain: NSPOSIXErrorDomain, code: Int(code))))
    }

    @Test("No permission, or a folder where the file should be, is not", arguments: [EACCES, EPERM, EISDIR])
    func lastingErrors(code: Int32) {
        #expect(!JSONDocumentStore<DocumentSample>.isPassing(cocoa(posix: code)))
    }

    @Test("An error that is not the file system's is not taken for a passing one")
    func foreignError() {
        struct Other: Error {}
        #expect(!JSONDocumentStore<DocumentSample>.isPassing(Other()))
        #expect(!JSONDocumentStore<DocumentSample>.isPassing(CocoaError(.fileReadCorruptFile)))
    }

    @Test("A document stamped newer than this version reads is refused before it is decoded")
    func newerDocumentRefused() throws {
        let directory = try DocumentTempDirectory()
        let url = directory.url.appending(path: "doc.json")
        try Data(#"{"schemaVersion": 9, "name": 42}"#.utf8).write(to: url)

        #expect(throws: RecordStoreError.unsupportedSchema(found: 9, supported: 1)) {
            _ = try JSONDocumentStore<DocumentSample>(url: url).load(newestSchema: 1)
        }
    }
}

