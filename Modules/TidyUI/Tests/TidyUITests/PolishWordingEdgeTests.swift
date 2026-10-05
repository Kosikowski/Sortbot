import Foundation
import Testing
@testable import TidyUI

/// A sentence as the Polish catalogue writes it, from arguments that may be
/// Polish sentences themselves — the way the view models nest a counted noun
/// inside a sentence.
private func polish(_ key: String, _ arguments: any CVarArg...) throws -> String {
    let bundle = try #require(
        Bundle.module.url(forResource: "pl", withExtension: "lproj").flatMap(Bundle.init(url:))
    )
    let template = bundle.localizedString(forKey: key, value: nil, table: nil)
    return String(format: template, locale: Locale(identifier: "pl"), arguments: arguments)
}

/// Polish has three counted forms where English has two — 1 plik, 2 pliki,
/// 5 plików — and 12 to 14 take the third while 22 to 24 take the second.
/// These are the sentences the view models build around a count, read in
/// Polish at each of those numbers.
@Suite("Sentences built around a count read correctly in Polish")
struct PolishWordingEdgeTests {
    @Test(
        "The Tidy button names the files in the right form",
        arguments: [
            (1, "Uporządkuj 1 plik"), (3, "Uporządkuj 3 pliki"), (5, "Uporządkuj 5 plików"),
            (12, "Uporządkuj 12 plików"), (22, "Uporządkuj 22 pliki")
        ]
    )
    func tidyButton(count: Int, expected: String) throws {
        #expect(try polish("Tidy %lld Files", count) == expected)
    }

    /// Bare numbers, so "1 z 5", "2 z 5" and "5 z 5" all read right without a
    /// plural form for one count and a case for the other.
    @Test(
        "How many rules a folder uses reads the same at every count",
        arguments: [
            (1, 5, "Reguły używane przez folder Pobrane: 1 z 5."),
            (2, 5, "Reguły używane przez folder Pobrane: 2 z 5."),
            (0, 22, "Reguły używane przez folder Pobrane: 0 z 22.")
        ]
    )
    func rulesUsed(applied: Int, listed: Int, expected: String) throws {
        #expect(try polish("Rules %@ uses: %lld of %lld.", "Pobrane" as NSString, applied, listed) == expected)
    }

    @Test(
        "An undo says how many files came back",
        arguments: [(1, "Przywrócono 1 plik."), (4, "Przywrócono 4 pliki."), (11, "Przywrócono 11 plików.")]
    )
    func restored(count: Int, expected: String) throws {
        let files = try polish("%lld files", count)

        #expect(try polish("Restored %@.", files as NSString) == expected)
    }

    @Test(
        "A watched folder's row agrees with its count, ready or settling",
        arguments: [
            ("%lld files ready", 1, "1 plik gotowy"),
            ("%lld files ready", 2, "2 pliki gotowe"),
            ("%lld files ready", 5, "5 plików gotowych"),
            ("%lld files still settling", 1, "1 plik jeszcze się ustala"),
            ("%lld files still settling", 3, "3 pliki jeszcze się ustalają"),
            ("%lld files still settling", 14, "14 plików jeszcze się ustala")
        ]
    )
    func watchedRow(key: String, count: Int, expected: String) throws {
        #expect(try polish(key, count) == expected)
    }

    @Test("A rule's folders are named without declining them")
    func scopeNamesFolders() throws {
        #expect(try polish("Applies to %@.", "Pobrane i Biurko" as NSString) == "Dotyczy folderów: Pobrane i Biurko.")
        #expect(try polish("It goes from %@.", "Pobrane i Biurko" as NSString) == "Zniknie z: Pobrane i Biurko.")
    }

    @Test(
        "An age clause puts its date word first and counts the days after it",
        arguments: [(1, "utworzone ponad 1 dzień temu"), (2, "utworzone ponad 2 dni temu"), (30, "utworzone ponad 30 dni temu")]
    )
    func olderThan(days: Int, expected: String) throws {
        let word = try polish("created")

        #expect(try polish("%@ more than %lld days ago", word as NSString, days) == expected)
    }
}
