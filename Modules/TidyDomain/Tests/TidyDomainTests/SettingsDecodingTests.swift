import Foundation
import Testing
@testable import TidyDomain

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: Data(json.utf8))
}

/// What a settings file written by an earlier or later version decodes to.
///
/// A type that fails to decode fails the whole settings file, and a file that
/// fails to decode is set aside as damaged with every folder and rule in it —
/// so each of these has to take a missing key as its default.
@Suite("Settings read from a file written by another version")
struct SettingsDecodingTests {
    @Test("Options with no keys at all read as the standard options")
    func emptyOptions() throws {
        #expect(try decode(TidyOptions.self, "{}") == .standard)
    }

    @Test("Options keep what they have and default what they lack")
    func partialOptions() throws {
        let options = try decode(TidyOptions.self, #"{"includesSubfolders": true}"#)
        #expect(options.includesSubfolders)
        #expect(options.defaultConflictResolution == .keepBoth)
        #expect(options.destinationPrefix.isEmpty)
    }

    @Test("A conflict resolution or cloud policy this version does not know reads as the default")
    func unknownOptionValues() throws {
        let options = try decode(
            TidyOptions.self,
            #"{"defaultConflictResolution": "merge", "datalessPolicy": "stream", "movesFolders": true}"#
        )
        #expect(options.defaultConflictResolution == .keepBoth)
        #expect(options.datalessPolicy == .skip)
        #expect(options.movesFolders)
    }

    @Test("Options round-trip unchanged")
    func optionsRoundTrip() throws {
        let options = TidyOptions(
            includesSubfolders: true,
            movesFolders: true,
            removesEmptiedFolders: true,
            defaultConflictResolution: .skip,
            datalessPolicy: .download,
            destinationPrefix: "Tidied 2027-01-01"
        )
        let data = try JSONEncoder().encode(options)
        #expect(try JSONDecoder().decode(TidyOptions.self, from: data) == options)
    }

    @Test("Exclusions with no keys read as the standard exclusions, hidden files skipped")
    func emptyExclusions() throws {
        let exclusions = try decode(ExclusionPolicy.self, "{}")
        #expect(exclusions == .standard)
        #expect(exclusions.skipsHiddenFiles)
    }

    @Test("Exclusions keep their lists when a later key is missing")
    func partialExclusions() throws {
        let exclusions = try decode(
            ExclusionPolicy.self,
            #"{"ignoredRelativePaths": ["taxes.pdf"], "ignoredNameGlobs": ["*.tmp"]}"#
        )
        #expect(exclusions.ignoredRelativePaths == ["taxes.pdf"])
        #expect(exclusions.ignoredNameGlobs == ["*.tmp"])
        #expect(exclusions.pinnedTag == nil)
        #expect(exclusions.skipsSymbolicLinks)
    }

    @Test("A watch written before files could be forgotten reads with none forgotten")
    func watchWithoutForgottenReturns() throws {
        let policy = try decode(
            WatchPolicy.self,
            #"{"isEnabled": true, "gracePeriodSeconds": 3600, "learnedExceptions": ["a.png"]}"#
        )
        #expect(policy.isEnabled)
        #expect(policy.gracePeriodSeconds == 3_600)
        #expect(policy.learnedExceptions == ["a.png"])
        #expect(policy.forgottenReturns.isEmpty)
    }

    @Test("A watch with no keys reads as watching off")
    func emptyWatch() throws {
        #expect(try decode(WatchPolicy.self, "{}") == .disabled)
    }

    @Test("A watch round-trips with its forgotten files")
    func watchRoundTrip() throws {
        var policy = WatchPolicy(isEnabled: true, learnedExceptions: ["a.png", "b.png"])
        policy.forgetException("a.png", at: Date(timeIntervalSince1970: 1_800_000_000))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let read = try decoder.decode(WatchPolicy.self, from: try encoder.encode(policy))

        #expect(read == policy)
        #expect(read.forgottenReturns["a.png"] == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test("A journal entry moved by a way this version does not know reads as a move")
    func unknownStrategy() throws {
        let entry = try decode(
            TidyRecordEntry.self,
            #"{"sourceRelativePath": "a.pdf", "destinationRelativePath": "PDFs/a.pdf", "strategy": "teleport"}"#
        )
        #expect(entry.strategy == .move)
        #expect(entry.sourceRelativePath == "a.pdf")
    }

    @Test("Where a folder files, and which folders a rule is for, read back as written")
    func destinationAndScopeGolden() throws {
        let id = try #require(UUID(uuidString: "6B2E1C4A-0D1F-4E2B-9A55-0C7E8D6F1A23"))
        let setting = DestinationSetting.folder(id: FolderID(rawValue: id), isDated: true)
        let data = try JSONEncoder().encode(setting)
        #expect(try JSONDecoder().decode(DestinationSetting.self, from: data) == setting)
        #expect(try JSONDecoder().decode(DestinationSetting.self, from: JSONEncoder().encode(DestinationSetting.inPlace)) == .inPlace)

        let scope = RuleScope.folders([FolderID(rawValue: id)])
        #expect(try JSONDecoder().decode(RuleScope.self, from: JSONEncoder().encode(scope)) == scope)
        #expect(try JSONDecoder().decode(RuleScope.self, from: JSONEncoder().encode(RuleScope.allFolders)) == .allFolders)
    }
}

@Suite("A file moved back, forgotten")
struct ForgottenReturnTests {
    private let downloads = FolderID()
    private let before = Date(timeIntervalSince1970: 1_800_000_000)
    private var forgotten: Date { before.addingTimeInterval(60) }
    private var after: Date { before.addingTimeInterval(120) }

    private func record(at moment: Date) -> TidyRecord {
        TidyRecord(
            performedAt: moment,
            sourceFolderID: downloads,
            destinationFolderID: downloads,
            sourceFolderName: "Downloads",
            entries: [TidyRecordEntry(
                sourceRelativePath: "x.pdf",
                destinationRelativePath: "PDFs/x.pdf",
                strategy: .move
            )],
            appVersion: "1.0"
        )
    }

    @Test("Forgetting lets the file be tidied again and stamps when")
    func forgetStamps() {
        var policy = WatchPolicy(isEnabled: true, learnedExceptions: ["x.pdf"])
        policy.forgetException("x.pdf", at: forgotten)

        #expect(!policy.learnedExceptions.contains("x.pdf"))
        #expect(policy.forgottenReturns["x.pdf"] == forgotten)
        #expect(!policy.countsAsEvidence("x.pdf", performedAt: before))
        #expect(!policy.countsAsEvidence("x.pdf", performedAt: forgotten))
        #expect(policy.countsAsEvidence("x.pdf", performedAt: after))
        #expect(policy.countsAsEvidence("other.pdf", performedAt: before))
    }

    @Test("Forgetting again later moves the line forward, never back")
    func forgetAgain() {
        var policy = WatchPolicy(isEnabled: true, learnedExceptions: ["x.pdf"])
        policy.forgetException("x.pdf", at: after)
        policy.learnException("x.pdf")
        policy.forgetException("x.pdf", at: before)

        #expect(policy.forgottenReturns["x.pdf"] == after)
    }

    @Test("The tidies before a Forget no longer say the file was moved back; one after it does")
    func detectorSkipsForgottenEvidence() {
        var policy = WatchPolicy(isEnabled: true, learnedExceptions: ["x.pdf"])
        policy.forgetException("x.pdf", at: forgotten)
        let counts: (TidyRecord, String) -> Bool = { policy.countsAsEvidence($1, performedAt: $0.performedAt) }

        let old = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("x.pdf")],
            records: [record(at: before)],
            counts: counts,
            filing: { _, _ in .gone }
        )
        #expect(old.isEmpty)

        let new = RescuedFileDetector.rescuedPaths(
            candidates: [Fixture.file("x.pdf")],
            records: [record(at: before), record(at: after)],
            counts: counts,
            filing: { _, _ in .gone }
        )
        #expect(new == ["x.pdf"])
    }
}
