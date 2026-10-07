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
        arguments: [(1, "Przywrócono 1 plik"), (4, "Przywrócono 4 pliki"), (11, "Przywrócono 11 plików")]
    )
    func restored(count: Int, expected: String) throws {
        let files = try polish("%lld files", count)

        #expect(try polish("Restored %@", files as NSString) == expected)
    }

    /// "z" takes the genitive: z 1 pliku, z 2 plików, z 5 plików.
    @Test(
        "A partial undo counts what came back out of how many, in the right case",
        arguments: [
            (1, 1, "Przywrócono 1 z 1 pliku"), (2, 3, "Przywrócono 2 z 3 plików"),
            (9, 12, "Przywrócono 9 z 12 plików"), (20, 22, "Przywrócono 20 z 22 plików")
        ]
    )
    func restoredOf(restored: Int, total: Int, expected: String) throws {
        #expect(try polish("Restored %lld of %lld files", restored, total) == expected)
    }

    @Test(
        "What stayed behind after an undo agrees with its count",
        arguments: [
            (1, "1 plik został tam, gdzie jest."), (3, "3 pliki zostały tam, gdzie są."),
            (5, "5 plików zostało tam, gdzie są."), (22, "22 pliki zostały tam, gdzie są.")
        ]
    )
    func stayed(count: Int, expected: String) throws {
        #expect(try polish("%lld files stayed where they are.", count) == expected)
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

    /// The menu bar's sentences, which are also what VoiceOver reads for its
    /// icon. "Ready" and "still settling" take their own count's form; built
    /// around an already-counted "%@" they read "1 plik gotowych".
    @Test(
        "One folder's ready files agree with their count",
        arguments: [
            (1, "1 plik gotowy w folderze Pobrane"),
            (2, "2 pliki gotowe w folderze Pobrane"),
            (4, "4 pliki gotowe w folderze Pobrane"),
            (5, "5 plików gotowych w folderze Pobrane"),
            (12, "12 plików gotowych w folderze Pobrane"),
            (14, "14 plików gotowych w folderze Pobrane"),
            (22, "22 pliki gotowe w folderze Pobrane"),
            (24, "24 pliki gotowe w folderze Pobrane"),
            (25, "25 plików gotowych w folderze Pobrane")
        ]
    )
    func readyInOneFolder(count: Int, expected: String) throws {
        #expect(try polish("%lld files ready in %@", count, "Pobrane" as NSString) == expected)
    }

    @Test(
        "Ready files across several folders agree with their count, and the folders with theirs",
        arguments: [
            (1, 1, "1 plik gotowy w 1 folderze"),
            (2, 2, "2 pliki gotowe w 2 folderach"),
            (4, 3, "4 pliki gotowe w 3 folderach"),
            (5, 2, "5 plików gotowych w 2 folderach"),
            (13, 12, "13 plików gotowych w 12 folderach"),
            (23, 22, "23 pliki gotowe w 22 folderach"),
            (111, 5, "111 plików gotowych w 5 folderach")
        ]
    )
    func readyAcrossFolders(files: Int, folders: Int, expected: String) throws {
        #expect(try polish("%lld files ready across %lld folders", files, folders) == expected)
    }

    @Test(
        "A row with files ready and files settling agrees with each count apart",
        arguments: [
            (1, 1, "1 plik gotowy, 1 jeszcze się ustala"),
            (2, 3, "2 pliki gotowe, 3 jeszcze się ustalają"),
            (5, 4, "5 plików gotowych, 4 jeszcze się ustalają"),
            (12, 14, "12 plików gotowych, 14 jeszcze się ustala"),
            (22, 24, "22 pliki gotowe, 24 jeszcze się ustalają"),
            (24, 25, "24 pliki gotowe, 25 jeszcze się ustala")
        ]
    )
    func readyAndSettling(ready: Int, settling: Int, expected: String) throws {
        #expect(try polish("%lld ready, %lld still settling", ready, settling) == expected)
    }

    /// The verb agrees with the files that move, not with the files counted,
    /// which "z" puts in the genitive: "2 z 10 plików trafią", "5 z 10 plików
    /// trafi", and "z 1 pliku" when there is only one.
    @Test(
        "How many of the files move, and where to, agrees with each count",
        arguments: [
            (1, 1, 1, "1 z 1 pliku trafi do 1 folderu"),
            (1, 10, 1, "1 z 10 plików trafi do 1 folderu"),
            (2, 10, 2, "2 z 10 plików trafią do 2 folderów"),
            (4, 4, 3, "4 z 4 plików trafią do 3 folderów"),
            (5, 10, 5, "5 z 10 plików trafi do 5 folderów"),
            (12, 30, 4, "12 z 30 plików trafi do 4 folderów"),
            (14, 22, 12, "14 z 22 plików trafi do 12 folderów"),
            (22, 40, 2, "22 z 40 plików trafią do 2 folderów"),
            (24, 25, 22, "24 z 25 plików trafią do 22 folderów"),
            (25, 25, 1, "25 z 25 plików trafi do 1 folderu")
        ]
    )
    func someOfTheFilesMove(moving: Int, total: Int, folders: Int, expected: String) throws {
        #expect(try polish("%lld of %lld files will move into %lld folders", moving, total, folders) == expected)
    }

    @Test(
        "The files a tidy skipped are counted in their own form",
        arguments: [
            (1, "Pominięto: 1 plik"), (2, "Pominięto: 2 pliki"), (4, "Pominięto: 4 pliki"),
            (5, "Pominięto: 5 plików"), (12, "Pominięto: 12 plików"), (14, "Pominięto: 14 plików"),
            (22, "Pominięto: 22 pliki"), (24, "Pominięto: 24 pliki"), (25, "Pominięto: 25 plików")
        ]
    )
    func skipped(count: Int, expected: String) throws {
        #expect(try polish("Skipped: %lld files", count) == expected)
    }

    @Test(
        "Files no rule fits agree with their count, verb and all",
        arguments: [
            (1, "Nieposortowane — 1 plik nie zostanie przeniesiony"),
            (3, "Nieposortowane — 3 pliki nie zostaną przeniesione"),
            (5, "Nieposortowane — 5 plików nie zostanie przeniesionych"),
            (13, "Nieposortowane — 13 plików nie zostanie przeniesionych"),
            (23, "Nieposortowane — 23 pliki nie zostaną przeniesione")
        ]
    )
    func unsorted(count: Int, expected: String) throws {
        #expect(try polish("Unsorted — %lld files won't move", count) == expected)
    }

    /// "Pobrane jest uporządkowany" put a masculine adjective after a plural
    /// name; named as a folder, the adjective agrees with "folder" whatever
    /// the name.
    @Test("A tidied folder is named as a folder, whatever its name's gender or number")
    func tidyFolderIsAFolder() throws {
        #expect(try polish("%@ is tidy", "Pobrane" as NSString) == "Folder „Pobrane” jest uporządkowany")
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
