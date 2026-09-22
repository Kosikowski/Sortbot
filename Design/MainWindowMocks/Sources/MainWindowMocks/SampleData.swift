import Foundation

// Static, fake plan data shared by every direction.
//
// The numbers add up on purpose, because the button label is the contract:
//   144 items = 131 matched across 6 groups + 9 unsorted + 4 skipped
//   3 matched files are unticked, so 128 will move
//   into 7 folders (2 dated screenshot folders + 5 category folders).
// The receipt then reports 126 moved and 2 skipped mid-tidy.

enum FileKind: Sendable {
    case image, screenshot, pdf, document, archive, installer, spreadsheet, video, keynote, project, script, generic

    var symbol: String {
        switch self {
        case .image: "photo"
        case .screenshot: "camera.viewfinder"
        case .pdf: "doc.richtext"
        case .document: "doc.text"
        case .archive: "doc.zipper"
        case .installer: "shippingbox"
        case .spreadsheet: "tablecells"
        case .video: "film"
        case .keynote: "rectangle.on.rectangle.angled"
        case .project: "hammer"
        case .script: "terminal"
        case .generic: "doc"
        }
    }
}

enum ConflictChoice: Sendable, Hashable {
    case keepBoth, skip, replace
}

struct Suggestion: Sendable, Hashable {
    let reading: String
    let destination: String
}

struct PlanFile: Identifiable, Sendable, Hashable {
    var id: String { name }
    let name: String
    let size: Int64
    let kind: FileKind
    /// The name it lands under, when that is not its own: a rename rule, or
    /// the number that keeps both files in a clash.
    var newName: String? = nil
    /// The dated folder inside the group's folder, for rules that file by month.
    var subfolder: String? = nil
    var conflict: ConflictChoice? = nil
    var isInCloud = false
    var suggestion: Suggestion? = nil
    var isSelected = true

    /// Something the app decided that a person may want to check.
    var needsALook: Bool { conflict != nil || isInCloud || suggestion != nil }
    var moves: Bool { isSelected && conflict != .skip }
}

struct PlanGroup: Identifiable, Sendable {
    let id: String
    let title: String
    let symbol: String
    /// The folder it files into, relative to the destination root.
    let folder: String
    var files: [PlanFile]
    /// Dated rules file into one folder per period.
    var subfolders: [String] = []
    var renamesDateFirst = false

    var moving: Int { files.filter(\.moves).count }
    var total: Int { files.count }
    var attention: [PlanFile] { files.filter { $0.needsALook || !$0.isSelected } }
    var ordinary: [PlanFile] { files.filter { !$0.needsALook && $0.isSelected } }
    var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

enum SkipReason: Sendable {
    case ignoreList, pattern(String), notDownloaded
}

struct SkippedFile: Identifiable, Sendable {
    var id: String { file.name }
    let file: PlanFile
    let reason: SkipReason
}

struct ReceiptLine: Identifiable, Sendable {
    var id: String { folder }
    let folder: String
    let symbol: String
    let count: Int
}

struct ReceiptFailure: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let reason: String
}

/// One line of the journal: a file and where it went.
struct MoveRecord: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let kind: FileKind
    let to: String
}

struct RecentFolder: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let symbol: String
    let status: String?
    var hasLostAccess = false
    var isWatched = false
}

struct MockPlan: Sendable {
    let folderName: String
    let totalItems: Int
    var groups: [PlanGroup]
    let unsorted: [PlanFile]
    let skipped: [SkippedFile]
    /// Nil when tidying in place.
    let destinationFolder: String?
    let destinationParent: String
    let folderRuleCount: Int
    let projectName: String?

    var movingCount: Int { groups.reduce(0) { $0 + $1.moving } }
    var matchedCount: Int { groups.reduce(0) { $0 + $1.total } }
    var untickedCount: Int { groups.reduce(0) { $0 + $1.files.filter { !$0.isSelected }.count } }
    var stayCount: Int { totalItems - movingCount }
    var folderCount: Int {
        groups.filter { $0.moving > 0 }.reduce(0) { $0 + max(1, $1.subfolders.count) }
    }
    var attentionFiles: [PlanFile] { groups.flatMap { $0.files.filter(\.needsALook) } }
    var conflicts: [(PlanGroup, PlanFile)] { pairs { $0.conflict != nil } }
    var suggestions: [(PlanGroup, PlanFile)] { pairs { $0.suggestion != nil } }
    var cloudFiles: [(PlanGroup, PlanFile)] { pairs(\.isInCloud) }

    /// Where a group's files land, as a path a person can read.
    func destinationPath(for group: PlanGroup) -> String {
        if let destinationFolder { return "\(destinationFolder)/\(group.folder)" }
        return group.folder
    }

    private func pairs(_ test: (PlanFile) -> Bool) -> [(PlanGroup, PlanFile)] {
        groups.flatMap { group in group.files.filter(test).map { (group, $0) } }
    }
}

enum SampleData {
    static func plan(_ s: MockStrings) -> MockPlan {
        MockPlan(
            folderName: s.downloads,
            totalItems: 144,
            groups: [
                screenshots(s), images(s), pdfs(s), documents(s), archives(s), installers(s),
            ],
            unsorted: unsorted,
            skipped: skipped(s),
            destinationFolder: s.sorted,
            destinationParent: s.documents,
            folderRuleCount: 2,
            projectName: "TidyFolder.xcodeproj"
        )
    }

    // MARK: Groups

    static func screenshots(_ s: MockStrings) -> PlanGroup {
        let pl = s.language == .polish
        let stamps: [(String, String)] = [
            ("2026-09-22", "10.15.44"), ("2026-09-19", "17.02.09"), ("2026-09-18", "09.41.30"),
            ("2026-09-12", "14.20.11"), ("2026-09-08", "11.05.57"), ("2026-09-04", "16.48.23"),
            ("2026-09-01", "08.12.40"), ("2026-08-30", "19.33.02"), ("2026-08-27", "12.00.18"),
            ("2026-08-24", "10.10.10"), ("2026-08-21", "15.27.46"), ("2026-08-18", "13.44.05"),
            ("2026-08-14", "09.09.51"), ("2026-08-11", "18.21.37"), ("2026-08-06", "07.58.14"),
            ("2026-08-02", "20.40.29"),
        ]
        let files = stamps.enumerated().map { index, stamp in
            PlanFile(
                name: pl ? "Zrzut ekranu \(stamp.0) o \(stamp.1).png" : "Screenshot \(stamp.0) at \(stamp.1).png",
                size: Int64(900_000 + index * 137_000),
                kind: .screenshot,
                newName: pl ? "\(stamp.0) Zrzut ekranu.png" : "\(stamp.0) Screenshot.png",
                subfolder: String(stamp.0.prefix(7))
            )
        }
        return PlanGroup(
            id: "screenshots", title: s.screenshotsFolder, symbol: "camera.viewfinder",
            folder: s.screenshotsFolder, files: files,
            subfolders: ["2026-09", "2026-08"], renamesDateFirst: true
        )
    }

    static func images(_ s: MockStrings) -> PlanGroup {
        var files: [PlanFile] = [
            PlanFile(name: "logo.png", size: 86_000, kind: .image, conflict: .replace),
            PlanFile(name: "IMG_2231.HEIC", size: 3_140_000, kind: .image, isInCloud: true),
            PlanFile(name: "wallpaper-KEEP.png", size: 7_900_000, kind: .image, isSelected: false),
        ]
        let names = [
            "IMG_4401.HEIC", "IMG_4402.HEIC", "IMG_4403.HEIC", "IMG_4407.HEIC", "IMG_4412.HEIC",
            "IMG_4413.HEIC", "IMG_4415.HEIC", "IMG_4420.HEIC", "DSC_0021.jpg", "DSC_0022.jpg",
            "DSC_0035.jpg", "Pasted Graphic 3.png", "Pasted Graphic 4.png", "hero@2x.png",
            "hero@3x.png", "avatar.webp", "photo-1523.jpg", "photo-1524.jpg", "Frame 12.png",
            "Frame 13.png", "Frame 14.png", "banner-final.png", "banner-final-v2.png",
            "IMG_0932.jpeg", "IMG_0933.jpeg", "IMG_0934.jpeg", "icon-1024.png", "map.png",
            "receipt-photo.jpg", "whiteboard.heic", "sketch.png", "og-image.png", "qr-code.png",
            "cat.gif", "diagram.svg", "tile-01.png", "tile-02.png", "tile-03.png", "export.tiff",
            "scan-001.jpg", "scan-002.jpg", "poster.webp", "moodboard.jpg", "sunset.HEIC", "family.jpg",
        ]
        files += names.enumerated().map { index, name in
            PlanFile(name: name, size: Int64(120_000 + (index * 811_337) % 6_400_000), kind: .image)
        }
        return PlanGroup(id: "images", title: s.pick("Images", "Obrazy"), symbol: "photo", folder: s.pick("Images", "Obrazy"), files: files)
    }

    static func pdfs(_ s: MockStrings) -> PlanGroup {
        var files: [PlanFile] = [
            PlanFile(name: "report.pdf", size: 1_400_000, kind: .pdf, newName: "report 2.pdf", conflict: .keepBoth),
            PlanFile(name: "Apple Store receipt.pdf", size: 64_000, kind: .pdf,
                     suggestion: Suggestion(reading: s.looksLikeReceipt, destination: s.receipts)),
            PlanFile(name: "Invoice 2026-0932.pdf", size: 118_000, kind: .pdf,
                     suggestion: Suggestion(reading: s.looksLikeInvoice, destination: s.invoices)),
        ]
        let names = [
            "boarding-pass-KRK-LHR.pdf", "Swift Concurrency.pdf", "lease-agreement-signed.pdf",
            "menu.pdf", "bank-statement-08.pdf", "bank-statement-09.pdf", "tickets.pdf",
            "manual-dishwasher.pdf", "slides-wwdc.pdf", "certificate.pdf", "CV-2026.pdf",
            "insurance-policy.pdf", "floorplan.pdf", "paper-attention.pdf", "recipe-pierogi.pdf",
            "warranty.pdf", "itinerary.pdf", "form-A1.pdf", "scan0042.pdf", "handbook.pdf",
            "notes-lecture-3.pdf", "quote-kitchen.pdf",
        ]
        files += names.enumerated().map { index, name in
            PlanFile(name: name, size: Int64(80_000 + (index * 377_911) % 4_200_000), kind: .pdf)
        }
        return PlanGroup(id: "pdfs", title: s.pick("PDFs", "Pliki PDF"), symbol: "doc.richtext", folder: "PDFs", files: files)
    }

    static func documents(_ s: MockStrings) -> PlanGroup {
        var files: [PlanFile] = [
            PlanFile(name: "draft-do-not-move.docx", size: 44_000, kind: .document, isSelected: false),
            PlanFile(name: "TODO.txt", size: 2_000, kind: .document, isSelected: false),
        ]
        let names = [
            "Cover letter.pages", "notes.md", "meeting notes 2026-09-18.docx", "README.txt",
            "contract-draft.docx", "wedding speech.pages", "packing list.txt", "ideas.md",
            "letter to landlord.docx", "changelog.md", "minutes.rtf", "essay-final.docx",
            "essay-final-FINAL.docx", "shopping.txt", "grant proposal.pages", "haiku.txt",
        ]
        files += names.enumerated().map { index, name in
            PlanFile(name: name, size: Int64(3_000 + (index * 51_113) % 700_000), kind: .document)
        }
        return PlanGroup(id: "documents", title: s.pick("Documents", "Dokumenty"), symbol: "doc.text", folder: s.pick("Documents", "Dokumenty"), files: files)
    }

    static func archives(_ s: MockStrings) -> PlanGroup {
        var files: [PlanFile] = [
            PlanFile(name: "Photos backup.zip", size: 1_240_000_000, kind: .archive, isInCloud: true),
        ]
        let names = [
            "fonts.zip", "project-export.tar.gz", "Archive.zip", "Archive 2.zip", "icons.7z",
            "logs-2026-09.tar", "site-backup.zip", "sample-data.gz", "thesis-sources.zip",
            "invoices-2025.zip", "old-mac-prefs.zip", "assets.rar", "keynote-themes.zip",
        ]
        files += names.enumerated().map { index, name in
            PlanFile(name: name, size: Int64(400_000 + (index * 9_811_337) % 180_000_000), kind: .archive)
        }
        return PlanGroup(id: "archives", title: s.pick("Archives", "Archiwa"), symbol: "archivebox", folder: s.pick("Archives", "Archiwa"), files: files)
    }

    static func installers(_ s: MockStrings) -> PlanGroup {
        let names = [
            "Figma-arm64.dmg", "Zoom.pkg", "Rectangle0.87.dmg", "Docker.dmg", "googlechrome.dmg",
            "Slack-4.41.dmg", "VLC-3.0.21.dmg", "Arc-1.63.dmg", "Raycast.dmg", "Install Tailscale.pkg",
        ]
        let files = names.enumerated().map { index, name in
            PlanFile(name: name, size: Int64(40_000_000 + (index * 71_113_337) % 900_000_000), kind: .installer)
        }
        return PlanGroup(id: "installers", title: s.pick("Installers", "Instalatory"), symbol: "shippingbox", folder: s.pick("Installers", "Instalatory"), files: files)
    }

    static let unsorted: [PlanFile] = [
        PlanFile(name: "TidyFolder.xcodeproj", size: 412_000, kind: .project),
        PlanFile(name: "Brewfile", size: 1_200, kind: .generic),
        PlanFile(name: "LICENSE", size: 1_100, kind: .generic),
        PlanFile(name: "Untitled", size: 0, kind: .generic),
        PlanFile(name: "backup.bak", size: 2_300_000, kind: .generic),
        PlanFile(name: "setup.command", size: 900, kind: .script),
        PlanFile(name: "data.bin", size: 5_100_000, kind: .generic),
        PlanFile(name: "config.local", size: 400, kind: .generic),
        PlanFile(name: "export-2026-09-18", size: 88_000, kind: .generic),
    ]

    static func skipped(_ s: MockStrings) -> [SkippedFile] {
        [
            SkippedFile(file: PlanFile(name: "Tax return 2025.pdf", size: 310_000, kind: .pdf), reason: .ignoreList),
            SkippedFile(file: PlanFile(name: "~$Budget 2026.xlsx", size: 160, kind: .spreadsheet), reason: .pattern("~$*")),
            SkippedFile(file: PlanFile(name: "Family video.mov", size: 2_800_000_000, kind: .video), reason: .notDownloaded),
            SkippedFile(file: PlanFile(name: "Keynote backup.key", size: 96_000_000, kind: .keynote), reason: .notDownloaded),
        ]
    }

    // MARK: Around the plan

    static func recents(_ s: MockStrings) -> [RecentFolder] {
        [
            RecentFolder(name: s.downloads, symbol: "arrow.down.circle", status: s.newFiles(34), isWatched: true),
            RecentFolder(name: s.desktop, symbol: "menubar.dock.rectangle", status: s.tidiedAgo(s.threeDaysAgo)),
            RecentFolder(name: s.screenshotsFolder, symbol: "camera.viewfinder", status: s.tidiedAgo(s.lastWeek)),
            RecentFolder(name: s.projectDump, symbol: "folder", status: nil),
            RecentFolder(name: s.oldBackup, symbol: "questionmark.folder", status: s.accessLost, hasLostAccess: true),
        ]
    }

    /// Where the 126 files went: 7 + 9 + 47 + 25 + 16 + 13 + 9.
    static func receipt(_ s: MockStrings) -> [ReceiptLine] {
        let shots = s.screenshotsFolder
        return [
            ReceiptLine(folder: "\(shots)/2026-09", symbol: "camera.viewfinder", count: 7),
            ReceiptLine(folder: "\(shots)/2026-08", symbol: "camera.viewfinder", count: 9),
            ReceiptLine(folder: s.pick("Images", "Obrazy"), symbol: "photo", count: 47),
            ReceiptLine(folder: "PDFs", symbol: "doc.richtext", count: 25),
            ReceiptLine(folder: s.pick("Documents", "Dokumenty"), symbol: "doc.text", count: 16),
            ReceiptLine(folder: s.pick("Archives", "Archiwa"), symbol: "archivebox", count: 13),
            ReceiptLine(folder: s.pick("Installers", "Instalatory"), symbol: "shippingbox", count: 9),
        ]
    }

    static func receiptFailures(_ s: MockStrings) -> [ReceiptFailure] {
        [
            ReceiptFailure(name: "Figma-arm64.dmg", reason: s.inUse),
            ReceiptFailure(name: "site-backup.zip", reason: s.changedWhileTidying),
        ]
    }

    static let movedCount = 126
    static let seconds = 0.8
}

extension MockStrings {
    /// Sample data shares the strings' language switch.
    func pick(_ en: String, _ pl: String) -> String { language == .english ? en : pl }
}

extension Int64 {
    func fileSize(_ locale: Locale) -> String {
        formatted(.byteCount(style: .file).locale(locale))
    }
}
