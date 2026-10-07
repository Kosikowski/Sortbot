import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// What every layout's receipt says about a tidy. One place, so the layouts
/// cannot disagree — they did: three built the sentence from parts Polish
/// could not make agree, and every one called a folder tidy, and offered to
/// undo, after a tidy in which nothing moved.
@Suite("Every layout's receipt says what a tidy did")
struct ReceiptWordingTests {
    private func receipt(moved: Int, folders: Int = 1, failed: Int = 0, duration: TimeInterval = 0.8) -> TidyReceipt {
        TidyReceipt(
            recordID: UUID(),
            movedCount: moved,
            folderCount: folders,
            failures: (0 ..< failed).map {
                MoveFailure(
                    operation: FileOperation(
                        sourceRelativePath: "file \($0)",
                        destinationRelativePath: "Images/file \($0)",
                        resolution: .keepBoth
                    ),
                    reason: "It is in use by another app"
                )
            },
            duration: duration
        )
    }

    /// The sentence as a language's catalogue writes it, from the same
    /// arguments the receipt gives it.
    private func sentence(_ language: String, files: Int, folders: Int, seconds: String) throws -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(
            forKey: "%lld files sorted into %lld folders in %@ s",
            value: nil,
            table: nil
        )
        return String(
            format: template,
            locale: Locale(identifier: language),
            arguments: [files as any CVarArg, folders as any CVarArg, seconds as NSString]
        )
    }

    @Test("A tidy in which every move failed moved nothing, and offers no undo")
    func nothingMoved() {
        let failed = receipt(moved: 0, folders: 0, failed: 3)

        #expect(ReceiptWording.movedNothing(failed))
        #expect(!ReceiptWording.offersUndo(failed, canUndoLastTidy: true))
        #expect(ReceiptWording.nothingMoved == "Nothing could be moved")
        #expect(ReceiptWording.nothingMovedDetail(folderName: "Downloads") == "None of the files moved, so “Downloads” is as it was.")
    }

    @Test("A tidy that moved even one file offers its undo, while it can still be undone")
    func somethingMoved() {
        let partly = receipt(moved: 1, failed: 9)

        #expect(!ReceiptWording.movedNothing(partly))
        #expect(ReceiptWording.offersUndo(partly, canUndoLastTidy: true))
        #expect(!ReceiptWording.offersUndo(partly, canUndoLastTidy: false))
    }

    /// The seconds are written the reader's way — "0.8" or "0,8" — so only
    /// the words around them are pinned here.
    @Test("The summary is one sentence, with a space before the seconds")
    func summaryInEnglish() {
        let many = ReceiptWording.summary(receipt(moved: 12, folders: 3, duration: 0.8))
        let one = ReceiptWording.summary(receipt(moved: 1, folders: 1, duration: 12.25))

        #expect(many.hasPrefix("12 files sorted into 3 folders in 0"))
        #expect(many.hasSuffix("8 s"))
        #expect(one.hasPrefix("1 file sorted into 1 folder in 12"))
        #expect(one.hasSuffix(" s"))
    }

    /// Built from parts, Polish read "do 3 foldery": the folders' form was the
    /// nominative one translated on its own, where after "do" it has to be
    /// the genitive.
    @Test(
        "In Polish, the files agree with their number and the folders take the genitive",
        arguments: [
            (1, 1, "Posortowano 1 plik do 1 folderu w 0,8 s"),
            (3, 3, "Posortowano 3 pliki do 3 folderów w 0,8 s"),
            (5, 2, "Posortowano 5 plików do 2 folderów w 0,8 s"),
            (22, 12, "Posortowano 22 pliki do 12 folderów w 0,8 s")
        ]
    )
    func summaryInPolish(files: Int, folders: Int, expected: String) throws {
        #expect(try sentence("pl", files: files, folders: folders, seconds: "0,8") == expected)
    }

    @Test("A tidy that filed into another folder names it")
    func destination() {
        #expect(ReceiptWording.destination("Sorted") == "Now in “Sorted”")
    }
}
