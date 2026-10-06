#if SCREENSHOTS
import Foundation
import TidyApplication
import TidyDomain
import TidyPersistence
import UniformTypeIdentifiers

/// The Mac the App Store screenshots are taken on.
///
/// Invented end to end — the person, the folders and every file in them — and
/// dated from the moment of launch, so a shoot next year shows files as fresh
/// as this one's. Nothing names a real person, project or product. Names follow
/// the run's language, because a Polish Mac's screenshots are called
/// "Zrzut ekranu" and its invoices "Faktura", and the app files both.
struct DemoMac {
    let now: Date
    let isPolish: Bool
    private let calendar = Calendar.current

    static let home = "/Users/alex"

    init(now: Date = Date(), locale: Locale = .current) {
        self.now = now
        isPolish = locale.language.languageCode == .polish
    }

    enum Place: CaseIterable {
        case downloads, desktop, screenshots, projectDump

        var id: FolderID {
            let number = switch self {
            case .downloads: 1
            case .desktop: 2
            case .screenshots: 3
            case .projectDump: 4
            }
            return FolderID(rawValue: UUID(uuidString: "D0000000-0000-4000-8000-00000000000\(number)")!)
        }

        var path: String {
            switch self {
            case .downloads: "\(DemoMac.home)/Downloads"
            case .desktop: "\(DemoMac.home)/Desktop"
            case .screenshots: "\(DemoMac.home)/Pictures/Screenshots"
            case .projectDump: "\(DemoMac.home)/Documents/Project Dump"
            }
        }
    }

    // MARK: What the app remembers

    var state: AppState {
        var rules = ShippedRules.all
        for index in rules.indices where
            [ExampleRules.datedScreenshots.id, ExampleRules.oldInstallers.id].contains(rules[index].id) {
            rules[index].isEnabled = true
        }

        // Bank statements are Downloads' business: the one rule in the demo
        // list given to a single folder, and checked ahead of the kinds so it
        // takes the statements before PDFs does.
        var statements = bankStatements
        statements.scope = .folders([Place.downloads.id])
        rules.insert(statements, at: 0)

        return AppState(
            options: TidyOptions(datalessPolicy: .download),
            exclusions: ExclusionPolicy(
                ignoredRelativePaths: [taxReturn],
                ignoredNameGlobs: ["~$*", "*.tmp"],
                pinnedTag: keepTag
            ),
            customRules: rules,
            folders: [
                // An hour's grace, not longer: a preview leaves every file still
                // inside it alone, and the receipt and boarding pass the
                // on-device model reads are hours old. Desktop's three fresh
                // screenshots are what shows files settling.
                folder(
                    .downloads,
                    usedAgo: hours(2),
                    profile: FolderProfile(
                        watchPolicy: WatchPolicy(isEnabled: true, gracePeriodSeconds: 60 * 60),
                        schedule: TidySchedule(isEnabled: true, cadence: .weekly(weekday: 6), hour: 17)
                    )
                ),
                folder(
                    .desktop,
                    usedAgo: days(3),
                    profile: FolderProfile(
                        watchPolicy: WatchPolicy(isEnabled: true, gracePeriodSeconds: 60 * 60)
                    )
                ),
                folder(.screenshots, usedAgo: days(8)),
                folder(.projectDump, usedAgo: days(30))
            ]
        )
    }

    private func folder(_ place: Place, usedAgo: TimeInterval, profile: FolderProfile = .empty) -> RememberedFolder {
        RememberedFolder(
            id: place.id,
            bookmark: Data(place.path.utf8),
            lastKnownPath: place.path,
            displayName: URL(fileURLWithPath: place.path).lastPathComponent,
            lastUsedAt: now.addingTimeInterval(-usedAgo),
            profile: profile
        )
    }

    private var bankStatements: TidyRule {
        TidyRule(
            id: RuleID("demo.bank-statements"),
            name: n("Bank statements", "Wyciągi bankowe"),
            destinationSubpath: "Finance/Statements",
            condition: .all([
                .conformsToType("com.adobe.pdf"),
                .nameContains(n("statement", "wyciąg"))
            ])
        )
    }

    private var taxReturn: String { n("Tax return 2025.pdf", "Zeznanie podatkowe 2025.pdf") }
    private var keepTag: String { n("Keep", "Zachowaj") }

    // MARK: What the on-device model would say

    /// The files the categoriser has a view on, and what it thinks they are.
    ///
    /// Two of them are phone photos, whose names say nothing: the model reads at
    /// most twenty files a preview, from the unsorted ones and the default
    /// categories in order, so in a folder like this one it is the photos it
    /// gets to — and a photo of a receipt is the case only reading it answers.
    var documentCategories: [String: DocumentCategory] {
        [
            "IMG_4404.HEIC": .receipt,
            "IMG_4409.HEIC": .ticket,
            n("Order receipt 4417.pdf", "Paragon 4417.pdf"): .receipt,
            n("Invoice 2026-0932.pdf", "Faktura 2026-0932.pdf"): .invoice,
            n("Boarding pass LHR-WAW.pdf", "Karta pokładowa LHR-WAW.pdf"): .ticket
        ]
    }

    // MARK: What is on disk

    /// Every file, keyed by the folder it is in and its path inside it.
    var files: [String: [FileCandidate]] {
        [
            Place.downloads.path: downloads,
            Place.desktop.path: desktop,
            Place.screenshots.path: screenshotsFolder,
            Place.projectDump.path: projectDump
        ]
    }

    private var downloads: [FileCandidate] {
        let screenshots = [(1, 10), (4, 16), (6, 9), (9, 14), (13, 11), (20, 18)].map {
            screenshot(daysAgo: $0.0, hour: $0.1)
        } + [screenshot(hoursAgo: 5)]

        let images = [
            // Sizes as displayed, for rules about them: two small enough for
            // Miniatures, a banner too wide for it, and a photo in the cloud
            // whose size nobody knows until it is downloaded.
            file("logo.png", 86_000, addedAgo: days(12), pixels: PixelSize(width: 512, height: 512)),
            file("IMG_2231.HEIC", 3_140_000, addedAgo: days(15), cloud: .dataless),
            file(
                n("wallpaper-KEEP.png", "tapeta-ZACHOWAJ.png"), 7_900_000, addedAgo: days(40), tags: [keepTag],
                pixels: PixelSize(width: 3_840, height: 2_160)
            ),
            file(
                n("profile photo.jpg", "zdjęcie profilowe.jpg"), 420_000, addedAgo: days(7),
                pixels: PixelSize(width: 400, height: 400)
            ),
            file("banner@2x.png", 1_250_000, addedAgo: days(18), pixels: PixelSize(width: 2_400, height: 600))
        ] + (4401 ... 4424).map(photo)

        let pdfs = [
            file(n("Order receipt 4417.pdf", "Paragon 4417.pdf"), 64_000, addedAgo: hours(3)),
            file(n("Invoice 2026-0932.pdf", "Faktura 2026-0932.pdf"), 118_000, addedAgo: days(5)),
            file(n("Boarding pass LHR-WAW.pdf", "Karta pokładowa LHR-WAW.pdf"), 210_000, addedAgo: hours(9)),
            file(n("Bank statement August.pdf", "Wyciąg bankowy sierpień.pdf"), 380_000, addedAgo: days(21)),
            file(n("report.pdf", "raport.pdf"), 1_400_000, addedAgo: days(10)),
            file(taxReturn, 310_000, addedAgo: days(60))
        ] + [
            ("Lease agreement.pdf", "Umowa najmu.pdf"),
            ("Manual - espresso machine.pdf", "Instrukcja - ekspres.pdf"),
            ("Conference schedule.pdf", "Harmonogram konferencji.pdf"),
            ("Menu.pdf", "Menu.pdf"),
            ("Warranty.pdf", "Gwarancja.pdf"),
            ("Payslip September.pdf", "Pasek wypłaty wrzesień.pdf"),
            ("Insurance policy.pdf", "Polisa.pdf"),
            ("Recipe - ramen.pdf", "Przepis - ramen.pdf"),
            ("CV 2026.pdf", "CV 2026.pdf"),
            ("Floor plan.pdf", "Rzut mieszkania.pdf"),
            ("Parking permit.pdf", "Karta parkingowa.pdf"),
            ("Gym membership.pdf", "Karnet na siłownię.pdf"),
            ("Quote 1182.pdf", "Oferta 1182.pdf"),
            ("Map of Kraków.pdf", "Mapa Krakowa.pdf"),
            ("Slides - kickoff.pdf", "Slajdy - kickoff.pdf"),
            ("Order confirmation.pdf", "Potwierdzenie zamówienia.pdf")
        ].enumerated().map { index, names in
            file(n(names.0, names.1), 180_000 + Int64(index) * 23_000, addedAgo: days(Double(index * 3 + 2)))
        }

        let documents = [
            ("Meeting notes.docx", "Notatki ze spotkania.docx"),
            ("Cover letter.docx", "List motywacyjny.docx"),
            ("Packing list.txt", "Lista pakowania.txt"),
            ("Wedding speech.pages", "Przemowa weselna.pages"),
            ("Budget notes.rtf", "Notatki budżet.rtf"),
            ("Reading list.txt", "Do przeczytania.txt"),
            ("Letter to landlord.docx", "List do właściciela.docx"),
            ("Ideas.txt", "Pomysły.txt"),
            ("Proposal.pages", "Propozycja.pages"),
            ("Garden plan.txt", "Plan ogrodu.txt"),
            ("Holiday.docx", "Wakacje.docx"),
            ("TODO.txt", "TODO.txt")
        ].enumerated().map { index, names in
            file(n(names.0, names.1), 24_000 + Int64(index) * 3_100, addedAgo: days(Double(index * 4 + 3)))
        }

        let spreadsheets = [
            file(n("Expenses Q3.xlsx", "Wydatki Q3.xlsx"), 88_000, addedAgo: days(9)),
            file(n("Guest list.csv", "Lista gości.csv"), 6_000, addedAgo: days(26)),
            file(n("Budget 2026.numbers", "Budżet 2026.numbers"), 310_000, addedAgo: days(33)),
            file(n("~$Budget 2026.xlsx", "~$Budżet 2026.xlsx"), 160, addedAgo: days(2))
        ]

        let presentations = [
            file("Kickoff.key", 14_600_000, addedAgo: days(17)),
            file(n("Quarterly review.pptx", "Przegląd kwartalny.pptx"), 6_200_000, addedAgo: days(29))
        ]

        let archives = [
            file(n("Photos backup.zip", "Kopia zdjęć.zip"), 1_240_000_000, addedAgo: days(45), cloud: .dataless)
        ] + ["fonts.zip", "export.zip", "logs.tar.gz", "icons.zip", "old-project.zip",
             "invoices-2025.zip", "assets.zip", "theme.zip"].enumerated().map { index, name in
            file(name, 4_000_000 + Int64(index) * 1_700_000, addedAgo: days(Double(index * 5 + 4)))
        }

        let installers = [
            ("Photo Editor 3.2.dmg", 120), ("Synth Studio.dmg", 96), ("Markdown Pad 2.1.dmg", 11),
            ("VPN Setup.pkg", 140), ("Printer Driver 5.4.pkg", 6), ("Font Manager.dmg", 32),
            ("Tile Game.dmg", 180)
        ].map { name, daysAgo in
            file(name, 180_000_000 - Int64(daysAgo) * 400_000, addedAgo: days(Double(daysAgo)))
        }

        let media = [
            file(n("Family video.mov", "Film rodzinny.mov"), 2_800_000_000, addedAgo: days(38), cloud: .dataless),
            file(n("Drone clip.mp4", "Nagranie z drona.mp4"), 640_000_000, addedAgo: days(14)),
            file(n("Voice memo.m4a", "Notatka głosowa.m4a"), 3_200_000, addedAgo: days(6)),
            file("podcast-episode-42.mp3", 58_000_000, addedAgo: days(11)),
            file(n("Field guide to mushrooms.epub", "Atlas grzybów.epub"), 12_400_000, addedAgo: days(50)),
            file("Harbor Sans.otf", 240_000, addedAgo: days(23)),
            file(n("Poster draft.psd", "Plakat szkic.psd"), 86_000_000, addedAgo: days(19)),
            file("resize_photos.py", 3_400, addedAgo: days(27)),
            file("tsconfig.json", 900, addedAgo: days(27))
        ]

        let unsorted = [
            file("LICENSE", 1_100, addedAgo: days(27)),
            file("Untitled", 0, addedAgo: days(13)),
            file("backup.bak", 2_300_000, addedAgo: days(31)),
            file("data.bin", 5_100_000, addedAgo: days(31)),
            file("config.local", 400, addedAgo: days(27)),
            file(n("notes", "notatki"), 2_600, addedAgo: days(4))
        ]

        let alreadyFiled = [
            file("Images/logo.png", 91_000, addedAgo: days(70)),
            file(n("PDFs/report.pdf", "PDFs/raport.pdf"), 1_100_000, addedAgo: days(70))
        ]

        return screenshots + images + pdfs + documents + spreadsheets + presentations
            + archives + installers + media + unsorted + alreadyFiled
    }

    private var desktop: [FileCandidate] {
        let shots = (0 ..< 19).map { screenshot(daysAgo: $0 + 1, hour: 9 + ($0 * 5) % 10) }
            + [screenshot(minutesAgo: 12), screenshot(minutesAgo: 26), screenshot(minutesAgo: 41)]

        return shots + [
            file(n("Screen Recording", "Nagranie ekranu") + " \(stamp(days(2))).mov", 84_000_000, addedAgo: days(2)),
            file(n("Screen Recording", "Nagranie ekranu") + " \(stamp(days(9))).mov", 132_000_000, addedAgo: days(9)),
            file(n("Draft - newsletter.docx", "Szkic - newsletter.docx"), 38_000, addedAgo: days(5)),
            file("todo.txt", 1_200, addedAgo: hours(20)),
            file(n("Notes from call.rtf", "Notatki z rozmowy.rtf"), 9_000, addedAgo: days(1)),
            file("moodboard.png", 5_600_000, addedAgo: days(6)),
            file(n("Sketch 04.jpg", "Szkic 04.jpg"), 2_900_000, addedAgo: days(3)),
            file("IMG_5102.HEIC", 3_600_000, addedAgo: days(4)),
            file(n("Signed form.pdf", "Podpisany formularz.pdf"), 280_000, addedAgo: days(8)),
            file(n("Itinerary.pdf", "Plan podróży.pdf"), 150_000, addedAgo: days(2)),
            file(n("Archive.zip", "Archiwum.zip"), 22_000_000, addedAgo: days(12))
        ]
    }

    private var screenshotsFolder: [FileCandidate] {
        (0 ..< 40).map { screenshot(daysAgo: $0 * 2 + 1, hour: 8 + ($0 * 3) % 11) }
    }

    private var projectDump: [FileCandidate] {
        [
            ("main.swift", 14_000), ("README.md", 6_000), ("schema.sql", 22_000),
            ("analysis.ipynb", 310_000), ("diagram.png", 640_000), ("spec.pdf", 1_800_000),
            ("data.csv", 4_200_000), ("build.log", 880_000), ("styles.css", 12_000),
            ("index.html", 9_000), ("deploy.sh", 2_000), ("mockup.psd", 48_000_000)
        ].enumerated().map { index, entry in
            file(entry.0, Int64(entry.1), addedAgo: days(Double(35 + index)))
        }
    }

    // MARK: What has been tidied before

    var history: [TidyRecord] {
        [
            record(.desktop, daysAgo: 3, files: 38, undone: 0),
            record(.screenshots, daysAgo: 8, files: 64, undone: 64),
            record(.downloads, daysAgo: 12, files: 142, undone: 12),
            record(.projectDump, daysAgo: 30, files: 57, undone: 0)
        ]
    }

    private func record(_ place: Place, daysAgo: Double, files: Int, undone: Int) -> TidyRecord {
        TidyRecord(
            performedAt: now.addingTimeInterval(-days(daysAgo)),
            sourceFolderID: place.id,
            destinationFolderID: place.id,
            sourceFolderName: URL(fileURLWithPath: place.path).lastPathComponent,
            entries: (0 ..< files).map { index in
                TidyRecordEntry(
                    sourceRelativePath: "IMG_\(3000 + index).HEIC",
                    destinationRelativePath: "Images/IMG_\(3000 + index).HEIC",
                    strategy: .move,
                    isUndone: index < undone
                )
            },
            createdDirectories: ["Images"],
            appVersion: "1.0"
        )
    }

    // MARK: Making files

    private func n(_ english: String, _ polish: String) -> String {
        isPolish ? polish : english
    }

    private func days(_ count: Double) -> TimeInterval { count * 86_400 }
    private func hours(_ count: Double) -> TimeInterval { count * 3_600 }

    /// A photo from the phone; the last three arrived today.
    private func photo(_ number: Int) -> FileCandidate {
        let size = Int64(1_800_000 + (number * 7_919) % 2_400_000)
        let age: TimeInterval = number > 4421
            ? hours(Double(4425 - number) * 2)
            : days(Double(4425 - number) + 2)
        return file("IMG_\(number).HEIC", size, addedAgo: age, pixels: PixelSize(width: 4_032, height: 3_024))
    }

    /// A screenshot named the way macOS names one in the run's language, and
    /// created when its name says it was.
    private func screenshot(daysAgo: Int, hour: Int) -> FileCandidate {
        let day = calendar.startOfDay(for: now.addingTimeInterval(-days(Double(daysAgo))))
        let taken = day.addingTimeInterval(hours(Double(hour)) + Double((daysAgo * 1_237) % 3_540))
        return screenshot(taken: taken)
    }

    private func screenshot(hoursAgo: Double) -> FileCandidate {
        screenshot(taken: now.addingTimeInterval(-hours(hoursAgo)))
    }

    private func screenshot(minutesAgo: Double) -> FileCandidate {
        screenshot(taken: now.addingTimeInterval(-minutesAgo * 60))
    }

    private func screenshot(taken: Date) -> FileCandidate {
        let name = n("Screenshot", "Zrzut ekranu") + " \(stamp(now.timeIntervalSince(taken))).png"
        return file(name, 900_000 + Int64(taken.timeIntervalSince1970) % 1_400_000, created: taken, addedAgo: now.timeIntervalSince(taken))
    }

    private func stamp(_ ago: TimeInterval) -> String {
        let taken = now.addingTimeInterval(-ago)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: taken)
        let date = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        let time = String(format: "%02d.%02d.%02d", parts.hour!, parts.minute!, parts.second!)
        return date + n(" at ", " o ") + time
    }

    /// A file typed the way the scanner types one, so the planner files it by
    /// kind exactly as it would a real one.
    private func file(
        _ relativePath: String,
        _ size: Int64,
        created: Date? = nil,
        addedAgo: TimeInterval,
        cloud: CloudStatus = .local,
        tags: [String] = [],
        pixels: PixelSize? = nil
    ) -> FileCandidate {
        let added = now.addingTimeInterval(-addedAgo)
        let type = UTType(filenameExtension: (relativePath as NSString).pathExtension).map {
            FileTypeDescriptor(identifier: $0.identifier, conformsTo: Set($0.supertypes.map(\.identifier)))
        }
        return FileCandidate(
            relativePath: relativePath,
            type: type,
            byteSize: size,
            createdAt: created ?? added,
            modifiedAt: created ?? added,
            addedAt: added,
            tags: tags,
            cloudStatus: cloud,
            pixelSize: pixels
        )
    }
}
#endif
