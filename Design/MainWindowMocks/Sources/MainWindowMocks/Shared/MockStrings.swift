import SwiftUI

/// Every word the mocks show, in English and in Polish.
///
/// Polish runs about a third longer and has three plural forms, which is the
/// point: a layout that survives "Uporządkuj 128 plików" survives anything the
/// launch languages will throw at it. Polish copy follows the app's own
/// Localizable.strings wherever a string already exists there.
public struct MockStrings: Sendable {
    public enum Language: Sendable { case english, polish }
    public let language: Language

    public static let english = MockStrings(language: .english)
    public static let polish = MockStrings(language: .polish)

    var locale: Locale { Locale(identifier: language == .english ? "en_GB" : "pl_PL") }

    /// Polish: 1 plik, 2–4 pliki (not 12–14), 5+ plików.
    private func count(_ n: Int, _ en: (String, String), _ pl: (String, String, String)) -> String {
        switch language {
        case .english:
            return "\(n.formatted()) \(n == 1 ? en.0 : en.1)"
        case .polish:
            let form: String
            if n == 1 { form = pl.0 }
            else if (2...4).contains(n % 10) && !(12...14).contains(n % 100) { form = pl.1 }
            else { form = pl.2 }
            return "\(n.formatted(.number.locale(locale))) \(form)"
        }
    }

    // MARK: Nouns

    func files(_ n: Int) -> String { count(n, ("file", "files"), ("plik", "pliki", "plików")) }
    func items(_ n: Int) -> String { count(n, ("item", "items"), ("element", "elementy", "elementów")) }
    func folders(_ n: Int) -> String { count(n, ("folder", "folders"), ("folder", "foldery", "folderów")) }
    func rules(_ n: Int) -> String { count(n, ("rule", "rules"), ("reguła", "reguły", "reguł")) }

    // MARK: Folders and places

    var appName: String { "Tidy Folders" }
    var downloads: String { pick("Downloads", "Pobrane") }
    var desktop: String { pick("Desktop", "Biurko") }
    var documents: String { pick("Documents", "Dokumenty") }
    var sorted: String { pick("Sorted", "Posortowane") }
    var projectDump: String { pick("Project Dump", "Zrzut projektu") }
    var screenshotsFolder: String { pick("Screenshots", "Zrzuty ekranu") }
    var oldBackup: String { pick("Old Mac Backup", "Kopia starego Maca") }

    // MARK: Chrome

    var history: String { pick("History", "Historia") }
    var settings: String { pick("Settings", "Ustawienia") }
    func folderSubtitle(_ n: Int) -> String { items(n) }

    // MARK: Drop

    var dropTitle: String { pick("Drop a folder to tidy", "Upuść folder, aby go uporządkować") }
    var dropSubtitle: String {
        pick("Files are sorted into neat subfolders.\nNothing moves until you approve it.",
             "Pliki trafiają do uporządkowanych podfolderów.\nNic się nie przeniesie, dopóki tego nie zatwierdzisz.")
    }
    var dropReleaseTitle: String { pick("Release to see the plan", "Puść, aby zobaczyć plan") }
    var dropReleaseSubtitle: String { pick("Nothing moves yet — you’ll review every file first.", "Jeszcze nic się nie przenosi — najpierw przejrzysz każdy plik.") }
    var chooseFolder: String { pick("Choose Folder…", "Wybierz folder…") }
    var recent: String { pick("Recent", "Ostatnie") }
    var tidyAgain: String { pick("Tidy Again", "Uporządkuj ponownie") }
    func newFiles(_ n: Int) -> String { pick("\(n) new", "\(n) nowych") }
    var accessLost: String { pick("Access lost", "Utracono dostęp") }
    var watching: String { pick("Watching", "Obserwowany") }
    func tidiedAgo(_ when: String) -> String { pick("Tidied \(when)", "Uporządkowano \(when)") }
    var threeDaysAgo: String { pick("3 days ago", "3 dni temu") }
    var lastWeek: String { pick("last week", "w zeszłym tygodniu") }
    var privacyLine: String { pick("Everything happens on this Mac. Every tidy can be undone.", "Wszystko dzieje się na tym Macu. Każde porządkowanie można cofnąć.") }

    // MARK: Scanning

    func reading(_ folder: String) -> String { pick("Reading \(folder)…", "Odczytywanie folderu „\(folder)”…") }
    func foundSoFar(_ n: Int) -> String { pick("\(items(n)) so far", "Na razie \(items(n))") }
    var readingNote: String { pick("Counting and sorting files. Nothing is moved.", "Liczenie i sortowanie plików. Nic nie jest przenoszone.") }
    var sortingIntoCategories: String { pick("Sorting into categories", "Sortowanie według kategorii") }
    var stillReading: String { pick("Still reading…", "Jeszcze czytam…") }

    // MARK: Preview — summary

    func willMove(_ moving: Int) -> String { pick("\(files(moving)) will move", "\(files(moving)) do przeniesienia") }
    func intoFolders(_ n: Int) -> String { pick("into \(folders(n))", "do \(foldersGenitive(n))") }
    private func foldersGenitive(_ n: Int) -> String {
        // "do 7 folderów", "do 2 folderów", "do 1 folderu"
        language == .english ? folders(n) : (n == 1 ? "1 folderu" : "\(n) folderów")
    }
    func summarySentence(moving: Int, total: Int, folders n: Int) -> String {
        pick("\(moving) of \(total) files will move into \(n) folders",
             "\(moving) z \(total) plików trafi do \(n) folderów")
    }
    func stayPut(_ n: Int) -> String { pick("\(files(n)) stay where they are", "\(files(n)) zostaje na miejscu") }
    func needALook(_ n: Int) -> String { pick("\(n) worth a look", "\(n) do sprawdzenia") }
    var needsALook: String { pick("Needs a look", "Do sprawdzenia") }

    // MARK: Preview — destination and rules

    func movingOutTo(_ folder: String, in parent: String) -> String {
        pick("Moving out to “\(folder)” in \(parent)", "Przeniesienie do „\(folder)” w folderze \(parent)")
    }
    func insideFolder(_ folder: String) -> String { pick("Inside “\(folder)”", "Wewnątrz „\(folder)”") }
    var changeDestination: String { pick("Change Destination…", "Zmień miejsce docelowe…") }
    var keepInPlace: String { pick("Tidy Inside This Folder", "Porządkuj w tym folderze") }
    func ruleSources(_ n: Int, for folder: String) -> String {
        pick("Using: global rules + \(rules(n)) for \(folder)", "Używane: reguły globalne + \(rules(n)) dla \(folder)")
    }
    func ruleSourcesShort(_ n: Int, for folder: String) -> String {
        pick("Global rules + \(n) for \(folder)", "Reguły globalne + \(n) dla \(folder)")
    }
    var editRules: String { pick("Edit Rules…", "Edytuj reguły…") }

    // MARK: Preview — caution

    func holdsProject(_ name: String) -> String {
        pick("This folder holds “\(name)”. Moving its files may stop it working.",
             "Ten folder zawiera „\(name)”. Przeniesienie jego plików może to zepsuć.")
    }
    var cautionTitle: String { pick("This looks like a project folder", "To wygląda na folder projektu") }
    var show: String { pick("Show", "Pokaż") }

    // MARK: Preview — groups and rows

    func ofTotal(_ moving: Int, _ total: Int) -> String { pick("\(moving) of \(total)", "\(moving) z \(total)") }
    func andMore(_ n: Int) -> String { pick("and \(n) more", "i \(n) innych") }
    func showAll(_ n: Int) -> String { pick("Show All \(n)", "Pokaż wszystkie (\(n))") }
    var showFewer: String { pick("Show Fewer", "Pokaż mniej") }
    func toFolders(_ n: Int) -> String { pick("\(n) folders by month", "\(n) foldery według miesiąca") }
    var renamedDateFirst: String { pick("renamed date first", "nazwy z datą na początku") }
    var renamedByMonth: String { pick("Renamed date first, filed by month", "Nazwy z datą na początku, foldery według miesiąca") }
    func showFiles(in group: String) -> String { pick("Show the files in \(group)", "Pokaż pliki w \(group)") }
    func hideFiles(in group: String) -> String { pick("Hide the files in \(group)", "Ukryj pliki w \(group)") }
    func willBeFiledAs(_ name: String) -> String { pick("Will be filed as \(name)", "Zostanie zapisany jako \(name)") }
    var neverMoveThis: String { pick("Never Move This", "Nigdy nie przenoś") }
    var showInFinder: String { pick("Show in Finder", "Pokaż w Finderze") }

    // Conflicts
    var keepBoth: String { pick("Keep Both", "Zachowaj oba") }
    var skip: String { pick("Skip", "Pomiń") }
    var replace: String { pick("Replace", "Zastąp") }
    func nameTaken(in folder: String) -> String { pick("A file with this name is already in \(folder)", "W \(folder) jest już plik o tej nazwie") }
    var nameTakenShort: String { pick("Name taken", "Nazwa zajęta") }
    var replacesExisting: String { pick("Replaces the file already there", "Zastąpi plik, który tam jest") }
    var nameClashes: String { pick("Name clashes", "Konflikty nazw") }

    // Cloud
    var willDownload: String { pick("Will be downloaded", "Zostanie pobrany") }
    var willDownloadShort: String { pick("Downloads first", "Najpierw pobranie") }
    var willDownloadHelp: String { pick("Will be downloaded before it moves", "Zostanie pobrany, zanim zostanie przeniesiony") }
    var inTheCloud: String { pick("In iCloud", "W iCloud") }

    // Suggestions
    func suggestion(_ reading: String, _ destination: String) -> String {
        pick("\(reading) — Move to \(destination)?", "\(reading) — przenieść do \(destination)?")
    }
    var looksLikeReceipt: String { pick("Looks like a receipt", "Wygląda na paragon") }
    var looksLikeInvoice: String { pick("Looks like an invoice", "Wygląda na fakturę") }
    var receipts: String { pick("Receipts", "Paragony") }
    var invoices: String { pick("Invoices", "Faktury") }
    var moveThere: String { pick("Move There", "Przenieś tam") }
    func moveTo(_ folder: String) -> String { pick("Move to \(folder)", "Przenieś do: \(folder)") }
    var noThanks: String { pick("No Thanks", "Nie, dziękuję") }
    var suggestions: String { pick("Suggestions", "Sugestie") }
    var onDeviceNote: String { pick("Suggested on this Mac. Nothing leaves it.", "Sugestie powstają na tym Macu. Nic go nie opuszcza.") }
    func keepIn(_ folder: String) -> String { pick("Keep in \(folder)", "Zostaw w \(folder)") }

    // Unsorted and skipped
    var unsorted: String { pick("Unsorted", "Nieposortowane") }
    func unsortedWontMove(_ n: Int) -> String { pick("Unsorted — \(files(n)) won’t move", "Nieposortowane — \(files(n)) nie zostanie przeniesionych") }
    var unsortedNote: String { pick("No rule matched these. They stay where they are.", "Żadna reguła do nich nie pasuje. Zostają na miejscu.") }
    var skipped: String { pick("Skipped", "Pominięte") }
    var skippedLong: String { pick("Files that won’t be moved", "Pliki, których nie przeniesiono") }
    var skippedNote: String { pick("Left alone on purpose. Hover for why.", "Pominięte celowo. Najedź, aby zobaczyć dlaczego.") }
    var onIgnoreList: String { pick("On the ignore list", "Na liście ignorowanych") }
    func matchesPattern(_ p: String) -> String { pick("Matches “\(p)”", "Pasuje do „\(p)”") }
    var notDownloaded: String { pick("Not downloaded", "Niepobrany") }
    var unticked: String { pick("Unticked", "Odznaczone") }
    var staysPut: String { pick("Stays put", "Zostaje") }
    var willMoveSection: String { pick("Will move", "Do przeniesienia") }
    var wontMoveSection: String { pick("Won’t move", "Nie zostanie przeniesione") }

    // MARK: Actions

    func tidyFiles(_ n: Int) -> String { pick("Tidy \(n) Files", "Uporządkuj \(files(n))") }
    var tidy: String { pick("Tidy", "Uporządkuj") }
    var cancel: String { pick("Cancel", "Anuluj") }
    var undo: String { pick("Undo", "Cofnij") }
    var redoTidy: String { pick("Redo Tidy", "Uporządkuj ponownie") }
    var newTidy: String { pick("New Tidy", "Nowe porządkowanie") }
    var chooseAnotherFolder: String { pick("Choose Another Folder", "Wybierz inny folder") }
    var reversibleNote: String { pick("Reversible any time from History.", "Możesz to cofnąć w dowolnej chwili w Historii.") }

    // MARK: Tidying

    func tidying(_ folder: String) -> String { pick("Tidying \(folder)…", "Porządkowanie folderu „\(folder)”…") }
    func movedOf(_ done: Int, _ total: Int) -> String { pick("\(done) of \(total) files moved", "Przeniesiono \(done) z \(total) plików") }
    var tidyingNote: String { pick("Every move is written down as it happens, so it can be undone.", "Każde przeniesienie jest zapisywane na bieżąco, więc można je cofnąć.") }
    var nowMoving: String { pick("Now moving", "Teraz przenoszę") }
    var waiting: String { pick("Waiting", "W kolejce") }
    var done: String { pick("Done", "Gotowe") }

    // MARK: Done

    /// Polish names the folder as a folder: "Pobrane" is plural, "Biurko"
    /// neuter, so "%@ jest uporządkowany" is wrong for most of them.
    func isTidy(_ folder: String) -> String { pick("\(folder) is tidy", "Folder „\(folder)” jest uporządkowany") }
    func sortedInto(_ files: Int, _ foldersCount: Int, seconds: Double) -> String {
        let s = seconds.formatted(.number.precision(.fractionLength(1)).locale(locale))
        return pick("\(self.files(files)) sorted into \(folders(foldersCount)) in \(s) s",
                    "\(self.files(files)) posortowano do \(foldersGenitive(foldersCount)) w \(s) s")
    }
    func skippedFiles(_ n: Int) -> String { pick("Skipped: \(files(n))", "Pominięto: \(files(n))") }
    var whereThingsWent: String { pick("Where everything went", "Dokąd wszystko trafiło") }
    var leftBehind: String { pick("Still in the folder", "Zostało w folderze") }
    func leftInFolder(_ folder: String) -> String { pick("Left in \(folder)", "Zostało w \(folder)") }
    var changedWhileTidying: String { pick("Changed while tidying — left where it was", "Zmienił się podczas porządkowania — pozostał na miejscu") }
    var inUse: String { pick("In use by another app — left where it was", "Używany przez inną aplikację — pozostał na miejscu") }
    var receiptTitle: String { pick("Receipt", "Potwierdzenie") }

    // MARK: Undone

    func restored(_ n: Int) -> String { pick("Restored \(files(n))", "Przywrócono \(files(n))") }
    func backToHowItWas(_ folder: String) -> String { pick("\(folder) is back to how it was.", "Folder „\(folder)” wrócił do poprzedniego stanu.") }
    var foldersRemoved: String { pick("The 7 folders this tidy made were empty again, so they were removed.", "7 folderów utworzonych przy porządkowaniu znów było pustych, więc je usunięto.") }

    // MARK: Failure

    var cantTidyHome: String { pick("Tidy Folders can’t tidy your home folder", "Tidy Folders nie może uporządkować folderu domowego") }
    var cantTidyHomeWhy: String {
        pick("Your home folder holds your whole account. Choose a folder inside it, like Downloads or Desktop.",
             "Folder domowy zawiera całe Twoje konto. Wybierz folder wewnątrz niego, na przykład Pobrane lub Biurko.")
    }
    var homeFolderName: String { pick("mateusz", "mateusz") }
    var nothingChanged: String { pick("Nothing was changed.", "Nic nie zostało zmienione.") }
    var tryOneOfThese: String { pick("Or pick up where you left off", "Albo wróć do jednego z nich") }
}

extension EnvironmentValues {
    @Entry var mockStrings: MockStrings = .english
}

extension View {
    /// Switches a mock to Polish copy, Polish number formatting and Polish
    /// sample file names.
    public func polish() -> some View {
        environment(\.mockStrings, .polish)
            .environment(\.locale, Locale(identifier: "pl_PL"))
    }
}
