import Foundation
import Testing
@testable import TidyApplication

/// An extension is kept only when the request says it as a word of its own.
@Suite("Grounding a suggested extension in whole words")
struct ExtensionWordGroundingTests {
    /// Each extension is inside a word of the request, and nowhere else.
    @Test(
        "An extension found only inside a longer word is dropped",
        arguments: [
            ("move my documents to Docs", "ts"),
            ("put receipts in Finance", "md"),
            ("photos go to Pictures", "h"),
            ("the newsletter goes to Reading", "ws"),
            ("scans to Paper", "can")
        ]
    )
    func dropsAnExtensionInsideAWord(request: String, ext: String) {
        let grounded = RuleSuggestion(fileExtensions: [ext], destination: "Somewhere").grounded(in: request)

        #expect(grounded.fileExtensions.isEmpty)
    }

    @Test(
        "An extension said as a word is kept, however it is punctuated",
        arguments: [
            ("move .ts and .md files to Code", ["ts", "md"]),
            ("C and H files to Headers", ["c", "h"]),
            ("PDFs to Papers", ["pdf"]),
            ("mp3s go to Music", ["mp3"]),
            ("tar.gz backups to Archive", ["tar.gz"]),
            ("anything ending in (psd) to Design", ["psd"])
        ]
    )
    func keepsAnExtensionSaidAsAWord(request: String, extensions: [String]) {
        let grounded = RuleSuggestion(fileExtensions: extensions, destination: "Somewhere").grounded(in: request)

        #expect(grounded.fileExtensions == extensions)
    }

    @Test("An extension of several words must be said whole and in order")
    func multiWordExtensionIsSaidWhole() {
        let said = RuleSuggestion.words(in: "keep code and off and snippet files apart")

        #expect(!RuleSuggestion.words(said, say: "code-off-snippet"))
        #expect(RuleSuggestion.words(RuleSuggestion.words(in: "Temp.code-off-snippet"), say: "code-off-snippet"))
        #expect(!RuleSuggestion.words(said, say: ""))
        #expect(!RuleSuggestion.words([], say: "pdf"))
    }
}

/// An age is kept only when the request gives one that comes to that number
/// of days and says the files are older than it.
@Suite("Grounding a suggested age in what the request says")
struct AgeGroundingTests {
    @Test(
        "An age the request gives, in any unit and either language, is kept",
        arguments: [
            ("invoices older than 30 days to Finance", 30),
            ("invoices older than a month to Finance", 30),
            ("invoices older than a month to Finance", 31),
            ("anything older than 2 weeks to Old", 14),
            ("anything older than two weeks to Old", 14),
            ("anything older than a fortnight to Old", 14),
            ("downloads from more than a year ago to Archive", 365),
            ("files older than 1.5 years to Archive", 548),
            ("documents not opened in 90 days to Archive", 90),
            ("faktury starsze niż miesiąc do Finanse", 30),
            ("pliki starsze niż 2 tygodnie do Stare", 14),
            ("zdjęcia sprzed roku do Archiwum", 365),
            ("pliki starsze niż 3 dni do Stare", 3),
            ("faktury sprzed pięciu lat do Archiwum", 1_825),
            // Joined to its unit, given a plus, or with a word between.
            ("move 30-day old downloads to Archive", 30),
            ("anything older than 90+ days to Old", 90),
            ("anything older than 30 full days to Old", 30),
            ("anything older than 30d to Old", 30),
            ("anything older than 3 mo to Old", 90),
            // Not opened in so long, however it is put.
            ("files that haven\u{2019}t been touched in 90 days to Old", 90),
            ("files I didn't open for 3 months to Old", 90),
            ("photos I never opened in 6 months to Old", 180),
            ("documents that haven't been opened in the last 90 days to Old", 90),
            ("pliki nie otwierane od 3 miesięcy do Stare", 90),
            // The size's "under" is said of the size, not of the age.
            ("files under 10 MB, more than a month old to Old", 30)
        ]
    )
    func keepsAnAgeTheRequestGives(request: String, days: Int) {
        let grounded = RuleSuggestion(olderThanDays: days, destination: "Somewhere").grounded(in: request)

        #expect(grounded.olderThanDays == days)
    }

    @Test(
        "An age the request does not give, or gives the other way, is dropped",
        arguments: [
            // Newer, which "older than" turns inside out.
            ("files from the last week to Recent", 7),
            ("anything newer than 30 days to Recent", 30),
            ("downloads in the past 30 days to Recent", 30),
            // A number, but not an age.
            ("anything bigger than 30 MB to Big", 30),
            ("images narrower than 30 px to Icons", 30),
            // An age, but not this one.
            ("invoices older than a month to Finance", 60),
            ("invoices older than 2 weeks to Finance", 30),
            // No age at all.
            ("invoices to Finance", 30),
            // "Older" said, but undone beside it.
            ("anything not older than 30 days to Recent", 30),
            ("files modified less than 30 days ago to Recent", 30),
            ("pliki nie starsze niż miesiąc do Nowe", 30),
            // A letter on its own is no unit of time.
            ("plan d documents older than a year to Old", 1)
        ]
    )
    func dropsAnAgeNotGiven(request: String, days: Int) {
        let grounded = RuleSuggestion(olderThanDays: days, destination: "Somewhere").grounded(in: request)

        #expect(grounded.olderThanDays == nil)
    }

    /// "Old" is in the folder's name, not said about the files.
    @Test("The folder's own name does not say the files are old")
    func folderNameIsNotAnAge() {
        let grounded = RuleSuggestion(olderThanDays: 30, destination: "Old 30 days")
            .grounded(in: "put screenshots in Old 30 days")

        #expect(grounded.olderThanDays == nil)
    }
}

/// A size in megabytes is kept only when the request gives one that comes to
/// that number and says the files are larger than it.
@Suite("Grounding a suggested size in what the request says")
struct SizeGroundingTests {
    @Test(
        "A size the request gives, in any unit and either language, is kept",
        arguments: [
            ("anything bigger than 100 MB to Large", 100),
            ("videos larger than 1 GB to Movies", 1_000),
            ("videos larger than 1 GB to Movies", 1_024),
            ("anything over 1.5 GB to Huge", 1_536),
            ("anything over 1.5 GB to Huge", 1_500),
            ("disk images of at least 2 gigabytes to Images", 2_048),
            ("files larger than 1,000 MB to Big", 1_000),
            ("files larger than a gigabyte to Big", 1_024),
            ("backups of more than 1 TB to Cold", 1_048_576),
            ("pliki większe niż 500 MB do Duże", 500),
            ("filmy powyżej 1,5 GB do Filmy", 1_536),
            // "At least", said with a negative in it.
            ("files of no less than 100 MB to Big", 100),
            ("pliki nie mniejsze niż 100 MB do Duże", 100),
            // A lower bound beside an upper one, each in a part of its own.
            ("videos bigger than 1 GB and smaller than 5 GB to Medium", 1_024)
        ]
    )
    func keepsASizeTheRequestGives(request: String, megabytes: Int) {
        let grounded = RuleSuggestion(largerThanMegabytes: megabytes, destination: "Somewhere").grounded(in: request)

        #expect(grounded.largerThanMegabytes == megabytes)
    }

    @Test(
        "A size the request does not give, or gives the other way, is dropped",
        arguments: [
            // Smaller, which "larger than" turns inside out.
            ("anything smaller than 10 MB to Small", 10),
            ("attachments under 5 MB to Mail", 5),
            // A number, but not a size in bytes.
            ("anything bigger than 100 to Big", 100),
            ("images larger than 1920x1080 to Wallpapers", 1_920),
            ("invoices older than 30 days to Finance", 30),
            // A size, but not this one, or one no whole megabyte says.
            ("anything bigger than 100 MB to Big", 200),
            ("anything larger than 500 KB to Big", 1),
            // A number too large to be a rule.
            ("anything larger than 99999999999 TB to Big", 1),
            // "Larger" said, but undone beside it, or said of something else.
            ("files not larger than 100 MB to Small", 100),
            ("anything that isn't bigger than 50 MB to Small", 50),
            ("pliki nie większe niż 100 MB do Małe", 100),
            ("files under 10 MB, more than a month old to Old", 10),
            ("videos bigger than 1 GB and smaller than 5 GB to Medium", 5_120)
        ]
    )
    func dropsASizeNotGiven(request: String, megabytes: Int) {
        let grounded = RuleSuggestion(largerThanMegabytes: megabytes, destination: "Somewhere").grounded(in: request)

        #expect(grounded.largerThanMegabytes == nil)
    }

    /// "Large Files" names the folder; "over" is what says the files are big.
    @Test("A size is kept on the request's own word for larger, not the folder's")
    func folderNameIsNotTheDirection() {
        let kept = RuleSuggestion(largerThanMegabytes: 100, destination: "Large Files")
            .grounded(in: "anything over 100 MB goes to Large Files")
        let dropped = RuleSuggestion(largerThanMegabytes: 100, destination: "Large Files")
            .grounded(in: "anything of 100 MB goes to Large Files")

        #expect(kept.largerThanMegabytes == 100)
        #expect(dropped.largerThanMegabytes == nil)
    }
}

@Suite("Splitting a request into the parts that say one thing each")
struct RequestClauseTests {
    @Test("A request is split where it goes on to something else")
    func splitsAtJoins() {
        #expect(
            RuleSuggestion.clauses(in: "pdfs older than a month and bigger than 1,5 gb, or 1.5 gb; to archive")
                == ["pdfs older than a month", "bigger than 1,5 gb", "or 1.5 gb", "to archive"]
        )
        #expect(RuleSuggestion.clauses(in: "starsze niż rok i większe niż 1 000 mb") == ["starsze niż rok", "większe niż 1 000 mb"])
    }

    @Test("A curled apostrophe is read as a plain one")
    func plainsApostrophes() {
        #expect(RuleSuggestion.plainApostrophes("haven\u{2019}t") == "haven't")
    }
}

@Suite("Reading a number as a request writes it")
struct WrittenQuantityTests {
    @Test(
        "Digits and number words are read as what they may mean",
        arguments: [
            ("30", nil, [30.0]),
            ("1.5", nil, [1.5]),
            ("1,5", nil, [1.5]),
            ("1,000", nil, [1_000, 1]),
            ("1 000 000", nil, [1_000_000]),
            (nil, "a", [1]),
            (nil, "dwie", [2]),
            (nil, "dwanaście", [12]),
            (nil, "several", [])
        ] as [(String?, String?, [Double])]
    )
    func readsQuantities(digits: String?, word: String?, expected: [Double]) {
        #expect(WrittenQuantity.values(digits: digits?[...], word: word?[...]) == expected)
    }

    @Test("A span is rounded outwards, and refused when it is no number a rule could hold")
    func spansRoundOutwards() {
        #expect(WrittenQuantity.span(of: 1.5, per: 365 ... 366) == 547 ... 549)
        #expect(WrittenQuantity.span(of: 2, per: 7 ... 7) == 14 ... 14)
        #expect(WrittenQuantity.span(of: 1e20, per: 1 ... 1) == nil)
        #expect(WrittenQuantity.span(of: .infinity, per: 1 ... 1) == nil)
    }
}
