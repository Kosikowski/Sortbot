import Foundation
import Testing
@testable import TidyApplication
import TidyDomain

private func intent() -> TidyIntent {
    TidyIntent(
        startedAt: TestFixture.now,
        sourceFolderID: FolderID(),
        destinationFolderID: FolderID(),
        sourceFolderName: "Pobrane — Zdjęcia",
        plannedMoves: [
            PlannedMove(sourceRelativePath: "a.png", destinationRelativePath: "Images/a.png"),
            PlannedMove(sourceRelativePath: "b c.pdf", destinationRelativePath: "PDFs/b c.pdf")
        ],
        appVersion: "1.2"
    )
}

/// The intent as the journal would hold it, with some keys taken out.
private func encoded(_ intent: TidyIntent, without keys: [String]) throws -> Data {
    let full = try JSONEncoder().encode(intent)
    var object = try #require(try JSONSerialization.jsonObject(with: full) as? [String: Any])
    for key in keys { object[key] = nil }
    return try JSONSerialization.data(withJSONObject: object)
}

@Suite("A tidy written down before it happens, read back")
struct TidyIntentCodingTests {
    @Test("An intent survives being written down and read back")
    func roundTrip() throws {
        let original = intent()

        let decoded = try JSONDecoder().decode(TidyIntent.self, from: JSONEncoder().encode(original))

        #expect(decoded == original)
    }

    @Test("An intent written before the later fields existed still reads, with honest defaults")
    func olderIntentsDefault() throws {
        let original = intent()
        let data = try encoded(
            original,
            without: ["destinationFolderID", "sourceFolderName", "plannedMoves", "appVersion"]
        )

        let decoded = try JSONDecoder().decode(TidyIntent.self, from: data)

        #expect(decoded.id == original.id)
        #expect(decoded.startedAt == original.startedAt)
        // No destination written means the tidy filed into the folder it read.
        #expect(decoded.destinationFolderID == original.sourceFolderID)
        #expect(decoded.sourceFolderName.isEmpty)
        #expect(decoded.plannedMoves.isEmpty)
        #expect(decoded.appVersion.isEmpty)
    }

    @Test("An intent missing what identifies it is refused rather than guessed at", arguments: [
        "id", "startedAt", "sourceFolderID"
    ])
    func essentialFieldsAreRequired(missing key: String) throws {
        let data = try encoded(intent(), without: [key])

        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(TidyIntent.self, from: data)
        }
    }
}

@Suite("What a watch event and a folder reference say about themselves")
struct PortDescriptionTests {
    @Test(
        "Only a watch pointed at a folder that has gone needs rebuilding",
        arguments: [
            ([], false),
            ([.eventsDropped], false),
            ([.rootChanged], true),
            ([.volumeUnmounted], true),
            ([.eventsDropped, .rootChanged], true)
        ] as [(Set<FolderWatchDisruption>, Bool)]
    )
    func needsFreshWatch(disruptions: Set<FolderWatchDisruption>, needsFreshWatch: Bool) {
        let event = FolderWatchEvent(
            change: FolderChange(watchedPath: "/Users/tester/Downloads", observedAt: TestFixture.now),
            disruptions: disruptions
        )

        #expect(event.needsFreshWatch == needsFreshWatch)
    }

    @Test(
        "A folder is named by the last part of its path",
        arguments: [
            ("/Users/tester/Downloads", "Downloads"),
            ("/Users/tester/Downloads/", "Downloads"),
            ("/Users/tester/Zdjęcia z wakacji", "Zdjęcia z wakacji"),
            ("/Volumes/Backup/.hidden", ".hidden")
        ]
    )
    func displayName(path: String, name: String) {
        let folder = FolderReference(id: FolderID(), url: URL(fileURLWithPath: path))

        #expect(folder.displayName == name)
    }
}

@Suite("The words that mean a kind of file")
struct KindVocabularyTests {
    @Test(
        "English is recognised whatever the region",
        arguments: ["en", "en_GB", "en-US", "en_AU"]
    )
    func englishInAnyRegion(identifier: String) {
        #expect(KindVocabulary.forLanguage(Locale(identifier: identifier)) == .english)
    }

    @Test(
        "A language nobody has written the words down for has no vocabulary",
        arguments: ["pl", "pl_PL", "de", "ja", ""]
    )
    func noVocabularyElsewhere(identifier: String) {
        #expect(KindVocabulary.forLanguage(Locale(identifier: identifier)) == nil)
    }

    @Test("A kind with no words written down is never said")
    func unknownKindIsNeverMentioned() {
        #expect(!KindVocabulary.english.request("move every spreadsheet", mentions: "spreadsheet"))
    }

    @Test("An empty request says nothing about any kind")
    func emptyRequestMentionsNothing() {
        #expect(!KindVocabulary.english.request("", mentions: "image"))
    }

    @Test(
        "Words are found whatever their case and whatever surrounds them",
        arguments: [
            ("Move my PDFs, please.", "pdf"),
            ("PHOTOS!", "image"),
            ("mp3s → Music", "audio"),
            ("przenieś pliki pdf-y do Dokumentów", "pdf"),
            ("fonts/typefaces go to Type", "font")
        ]
    )
    func foundDespiteCaseAndPunctuation(request: String, kind: String) {
        #expect(KindVocabulary.english.request(request, mentions: kind))
    }

    @Test(
        "A plural counts, but another ending of the word does not",
        arguments: [
            ("old zips", "archive", true),
            ("the archives", "archive", true),
            ("everything I zipped", "archive", false),
            ("my photographs", "image", false)
        ]
    )
    func onlyPluralsAreStemmed(request: String, kind: String, mentions: Bool) {
        #expect(KindVocabulary.english.request(request, mentions: kind) == mentions)
    }

    @Test("A word in another language does not stand in for the English one")
    func otherLanguagesAreNotGuessed() {
        #expect(!KindVocabulary.english.request("przenieś zdjęcia do Obrazy", mentions: "image"))
    }

    @Test("A made-up vocabulary is matched exactly as written")
    func customVocabulary() {
        let vocabulary = KindVocabulary(languageCode: "xx", wordsByKind: ["image": ["bild"]])

        #expect(vocabulary.request("alle Bilder", mentions: "image") == false)
        #expect(vocabulary.request("jedes Bild", mentions: "image"))
        #expect(vocabulary.languageCode == "xx")
    }
}

@Suite("What the app is prepared to say a file looks like")
struct DocumentCategoryTests {
    @Test("Every kind but unknown earns a suggestion, worded and filed", arguments: DocumentCategory.allCases)
    func suggestionsFollowTheCategory(category: DocumentCategory) throws {
        let suggestion = CategorySuggestion(relativePath: "scans/doc.pdf", category: category)

        guard category != .unknown else {
            // Saying nothing is the whole point of `.unknown`: a blank row in
            // the preview would be worse than no row.
            #expect(suggestion == nil)
            #expect(category.destination == nil)
            #expect(category.reading == nil)
            return
        }
        let made = try #require(suggestion)
        #expect(made.id == "scans/doc.pdf")
        #expect(made.destination == category.destination)
        #expect(made.reading == category.reading)
        #expect(!made.reading.isEmpty)
    }

    @Test("Every suggested folder stays inside the folder being tidied", arguments: DocumentCategory.allCases)
    func destinationsAreSafe(category: DocumentCategory) {
        guard let destination = category.destination else { return }

        #expect(RelativePath.sanitisedDirectory(destination) == destination)
    }

    @Test("No two kinds of document are filed into the same folder")
    func destinationsAreDistinct() {
        let destinations = DocumentCategory.allCases.compactMap(\.destination)

        #expect(Set(destinations).count == destinations.count)
    }

    @Test("A file summary is known by its path")
    func summaryIdentity() {
        let summary = FileSummary(relativePath: "a/b.pdf", fileName: "b.pdf", pathExtension: "pdf")

        #expect(summary.id == "a/b.pdf")
        #expect(summary.extractedText == nil)
    }
}
