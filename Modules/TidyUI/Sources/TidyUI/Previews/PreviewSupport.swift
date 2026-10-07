#if DEBUG
internal import Foundation
internal import SwiftUI
internal import TidyApplication
internal import TidyDomain
internal import UniformTypeIdentifiers

/// What the Xcode previews show: the real views, driven by the real view models
/// into each state the window can be in, over a folder that looks like a
/// Downloads folder does after a month.
///
/// The plan is made by the real planner rather than written out by hand, so
/// what a preview shows is what the app would show for these files. Debug
/// builds only.
enum PreviewSamples {
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    static let folder = FolderReference(
        id: FolderID(),
        url: URL(filePath: "/Users/preview/Downloads", directoryHint: .isDirectory)
    )

    static var preview: FolderPreview {
        FolderPreview(
            folder: folder,
            plan: plan,
            ruleUse: RuleUse(applied: 16, listed: 18),
            destinationFolderName: "Sorted"
        )
    }

    static let plan: TidyPlan = {
        var screenshots = ExampleRules.datedScreenshots
        screenshots.isEnabled = true
        var planned = TidyPlanner().makePlan(
            candidates: candidates,
            rules: RuleSet(custom: [screenshots]),
            options: TidyOptions(datalessPolicy: .download),
            inventory: DestinationInventory(
                namesByDirectory: ["Images": ["logo.png"], "PDFs": ["report.pdf"]]
            ),
            now: now
        )
        planned.setResolution(.replace, entryID: "logo.png")
        for unticked in ["wallpaper-KEEP.png", "draft-do-not-move.docx", "TODO.txt"] {
            planned.setSelected(false, entryID: unticked)
        }
        return TidyPlan(
            groups: planned.groups,
            unsorted: planned.unsorted,
            skipped: planned.skipped + skipped,
            cautions: planned.cautions
        )
    }()

    static let suggestions: [CategorySuggestion] = [
        CategorySuggestion(relativePath: "Apple Store receipt.pdf", category: .receipt),
        CategorySuggestion(relativePath: "Invoice 2026-0932.pdf", category: .invoice)
    ].compactMap { $0 }

    /// Worked out from the plan less the files that failed, so a receipt's
    /// counts agree with where the files went.
    static let receipt: TidyReceipt = {
        let failures = [
            failure("Figma-arm64.dmg", in: "Installers", "It is in use by another app"),
            failure("site-backup.zip", in: "Archives", "It changed while it was being tidied")
        ]
        return TidyReceipt(
            recordID: UUID(),
            movedCount: plan.movingCount - failures.count,
            folderCount: plan.destinationFolderCount,
            failures: failures,
            duration: 0.8
        )
    }()

    /// Files an undo could not put back, as the mover says why.
    static let undoFailures: [MoveFailure] = [
        ("IMG_0412.jpg", "A file already exists at IMG_0412.jpg"),
        ("Invoice 2026-031.pdf", "Invoice 2026-031.pdf is no longer where the tidy put it, so it could not be put back"),
        ("Budget.numbers", "Budget.numbers is locked or read-only, so it was left where it is")
    ].map { name, reason in
        MoveFailure(
            operation: FileOperation(sourceRelativePath: "Sorted/\(name)", destinationRelativePath: name, resolution: .skip),
            reason: reason
        )
    }

    static let recentFolders = [
        recent("Downloads", "/Users/preview/Downloads"),
        recent("Desktop", "/Users/preview/Desktop"),
        recent("Screenshots", "/Users/preview/Pictures/Screenshots"),
        recent("Project Dump", "/Users/preview/Project Dump"),
        recent("Old Mac Backup", "/Volumes/Backup/Old Mac", hasLostAccess: true)
    ]

    static var history: [TidyRecord] {
        [
            record("Downloads", daysAgo: 0, files: 126, undone: 0),
            record("Desktop", daysAgo: 3, files: 41, undone: 12),
            record("Screenshots", daysAgo: 8, files: 230, undone: 230),
            record("Downloads", daysAgo: 30, files: 87, undone: 0)
        ]
    }

    // MARK: The folder's contents

    private static var candidates: [FileCandidate] {
        let screenshots = [
            ("2026-09-22", "10.15.44"), ("2026-09-19", "17.02.09"), ("2026-09-18", "09.41.30"),
            ("2026-09-16", "14.20.11"), ("2026-09-12", "08.05.52"), ("2026-09-09", "19.33.07"),
            ("2026-09-03", "11.47.28"), ("2026-08-30", "16.12.40"), ("2026-08-28", "10.01.15"),
            ("2026-08-25", "13.58.03"), ("2026-08-21", "09.26.47"), ("2026-08-19", "18.44.21"),
            ("2026-08-14", "12.07.36"), ("2026-08-11", "15.39.58"), ("2026-08-07", "07.52.14"),
            ("2026-08-02", "20.18.09")
        ].map { day, time in
            file("Screenshot \(day) at \(time).png", size: 900_000, created: date(day))
        }

        let images = [
            file("logo.png", size: 86_000),
            file("IMG_2231.HEIC", size: 3_140_000, cloud: .dataless),
            file("wallpaper-KEEP.png", size: 7_900_000)
        ] + (4_401 ... 4_445).map {
            file("IMG_\($0).HEIC", size: Int64(120_000 + $0 * 811) % 6_400_000)
        }

        let pdfs = [
            file("report.pdf", size: 1_400_000),
            file("Apple Store receipt.pdf", size: 64_000),
            file("Invoice 2026-0932.pdf", size: 118_000)
        ] + [
            "Boarding pass LHR-WAW.pdf", "Lease agreement.pdf", "Bank statement August.pdf",
            "Manual - Espresso machine.pdf", "Conference schedule.pdf", "Menu.pdf",
            "Paper - attention.pdf", "Warranty.pdf", "Payslip September.pdf", "Ticket.pdf",
            "Insurance policy.pdf", "Recipe - ramen.pdf", "CV 2026.pdf", "Floor plan.pdf",
            "Tax summary.pdf", "Parking permit.pdf", "Gym membership.pdf", "Quote 1182.pdf",
            "Map of Kraków.pdf", "Slides - kickoff.pdf", "Order confirmation.pdf", "Notes.pdf"
        ].map { file($0, size: 240_000) }

        let documents = [
            file("draft-do-not-move.docx", size: 44_000),
            file("TODO.txt", size: 2_000)
        ] + [
            "Meeting notes.docx", "Cover letter.docx", "Packing list.txt", "Wedding speech.pages",
            "Budget notes.rtf", "Reading list.txt", "Letter to landlord.docx", "Minutes.docx",
            "Ideas.txt", "Proposal.pages", "Shopping.txt", "Timeline.docx", "Speech draft.rtf",
            "Garden plan.txt", "Holiday.docx", "Chores.txt"
        ].map { file($0, size: 30_000) }

        let archives = [file("Photos backup.zip", size: 1_240_000_000, cloud: .dataless)] + [
            "site-backup.zip", "fonts.zip", "export.zip", "logs.tar.gz", "icons.zip",
            "old-project.zip", "invoices-2025.zip", "assets.zip", "theme.zip", "dump.zip",
            "screens.zip", "samples.zip", "resources.zip"
        ].map { file($0, size: 12_000_000) }

        let installers = [
            "Figma-arm64.dmg", "Zoom.pkg", "Firefox 131.dmg", "VLC-3.0.21.dmg", "Slack.dmg",
            "Docker.dmg", "Rectangle.dmg", "Obsidian.dmg", "Signal.dmg", "Arc.dmg"
        ].map { file($0, size: 180_000_000) }

        let loose = [
            file("Sortbot.xcodeproj", size: 412_000, isPackage: true),
            file("Brewfile", size: 1_200), file("LICENSE", size: 1_100), file("Untitled", size: 0),
            file("backup.bak", size: 2_300_000), file("data.bin", size: 5_100_000),
            file("config.local", size: 400), file("export-2026-09-18", size: 88_000)
        ]

        return screenshots + images + pdfs + documents + archives + installers + loose
    }

    private static let skipped = [
        SkippedEntry(candidate: file("Tax return 2025.pdf", size: 310_000), reason: .excluded),
        SkippedEntry(candidate: file("~$Budget 2026.xlsx", size: 160), reason: .excluded),
        SkippedEntry(
            candidate: file("Family video.mov", size: 2_800_000_000, cloud: .dataless),
            reason: .dataless
        ),
        SkippedEntry(
            candidate: file("Keynote backup.key", size: 96_000_000, cloud: .dataless),
            reason: .dataless
        )
    ]

    /// A file typed the way the scanner types one, so the planner files it by
    /// kind exactly as it would a real one.
    private static func file(
        _ name: String,
        size: Int64,
        created: Date? = nil,
        cloud: CloudStatus = .local,
        isPackage: Bool = false
    ) -> FileCandidate {
        let type = UTType(filenameExtension: (name as NSString).pathExtension).map {
            FileTypeDescriptor(
                identifier: $0.identifier,
                conformsTo: Set($0.supertypes.map(\.identifier))
            )
        }
        return FileCandidate(
            relativePath: name,
            type: type,
            byteSize: size,
            createdAt: created ?? now,
            modifiedAt: created ?? now,
            addedAt: created ?? now,
            isPackage: isPackage,
            cloudStatus: cloud
        )
    }

    private static func date(_ day: String) -> Date {
        (try? Date(day + "T12:00:00Z", strategy: .iso8601)) ?? now
    }

    private static func failure(
        _ name: String,
        in folder: String,
        _ reason: String
    ) -> MoveFailure {
        MoveFailure(
            operation: FileOperation(
                sourceRelativePath: name,
                destinationRelativePath: "\(folder)/\(name)",
                resolution: .keepBoth
            ),
            reason: reason
        )
    }

    private static func recent(
        _ name: String,
        _ path: String,
        hasLostAccess: Bool = false
    ) -> RecentFolder {
        RecentFolder(id: FolderID(), displayName: name, path: path, hasLostAccess: hasLostAccess)
    }

    private static func record(
        _ name: String,
        daysAgo: Int,
        files: Int,
        undone: Int
    ) -> TidyRecord {
        let folderID = FolderID()
        return TidyRecord(
            performedAt: now.addingTimeInterval(TimeInterval(-daysAgo * 86_400)),
            sourceFolderID: folderID,
            destinationFolderID: folderID,
            sourceFolderName: name,
            entries: (0 ..< files).map {
                TidyRecordEntry(
                    sourceRelativePath: "file \($0)",
                    destinationRelativePath: "Sorted/file \($0)",
                    strategy: .move,
                    isUndone: $0 < undone
                )
            },
            appVersion: "1.0"
        )
    }
}

/// The rest of the app, as far as the window can tell: every answer comes from
/// `PreviewSamples`, and the calls a state waits on can be told to wait for ever
/// so the window stays in it.
final class PreviewWorkflow: TidyWorkflowProviding, @unchecked Sendable {
    enum Stall { case none, opening, tidying }

    private let stall: Stall
    private let failure: (any Error)?
    private let access: TidyAccess
    /// Whether an undo leaves some files behind, so the window can be seen
    /// saying so.
    private let undoesPartly: Bool

    init(
        stall: Stall = .none,
        failure: (any Error)? = nil,
        access: TidyAccess = .free(remaining: 3),
        undoesPartly: Bool = false
    ) {
        self.stall = stall
        self.failure = failure
        self.access = access
        self.undoesPartly = undoesPartly
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        if let failure { throw failure }
        if stall == .opening { try await Task.sleep(for: .seconds(3_600)) }
        return PreviewSamples.preview
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        try await openFolder(at: PreviewSamples.folder.url, origin: .fileImporter)
    }

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        if stall == .tidying { try await Task.sleep(for: .seconds(3_600)) }
        return PreviewSamples.receipt
    }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        guard undoesPartly else {
            return UndoReceipt(recordID: recordID, restoredCount: 126, failures: [], state: .fullyUndone)
        }
        let failures = PreviewSamples.undoFailures
        return UndoReceipt(
            recordID: recordID,
            restoredCount: 126 - failures.count,
            failures: failures,
            state: .partiallyUndone
        )
    }

    func canSuggestCategories() async -> Bool { true }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        PreviewSamples.suggestions
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        PreviewSamples.preview
    }

    func recentFolders() async -> [RecentFolder] { PreviewSamples.recentFolders }
    func history() async throws -> [TidyRecord] { PreviewSamples.history }
    func unfinishedTidies() async throws -> [TidyIntent] { [] }
    func historyWasLost() async -> Bool { false }
    func clearHistory() async throws {}
    func showInFinder(folderID: FolderID) async -> Bool { true }
    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { access }
}

/// The main window at its real size, in one layout, walked into one of its
/// states the way the app walks it there.
struct MainWindowPreview: View {
    enum Stage: CaseIterable {
        case drop, dragging, scanning, preview, tidying, done, undone, partlyUndone, failure
    }

    private let stage: Stage
    private let layout: MainWindowLayout
    /// A store of its own, so a preview's layout is not the one the app keeps.
    private let defaults: UserDefaults
    @State private var viewModel: MainViewModel
    @State private var historyViewModel: HistoryViewModel

    init(_ stage: Stage, layout: MainWindowLayout = .classic) {
        self.stage = stage
        self.layout = layout
        let defaults = UserDefaults(suiteName: "TidyUI.preview.\(layout.rawValue)") ?? .standard
        defaults.set(layout.rawValue, forKey: MainWindowLayout.storageKey)
        self.defaults = defaults
        let workflow = switch stage {
        case .scanning: PreviewWorkflow(stall: .opening)
        case .tidying: PreviewWorkflow(stall: .tidying)
        case .failure: PreviewWorkflow(failure: TidyError.folderRefused(.systemLocation))
        case .partlyUndone: PreviewWorkflow(undoesPartly: true)
        default: PreviewWorkflow()
        }
        _viewModel = State(initialValue: MainViewModel(workflow: workflow))
        _historyViewModel = State(initialValue: HistoryViewModel(workflow: workflow))
    }

    var body: some View {
        MainWindowView(viewModel: viewModel, historyViewModel: historyViewModel)
            .defaultAppStorage(defaults)
            .frame(width: layout.idealSize.width, height: layout.idealSize.height)
            .task { await walk() }
    }

    private func walk() async {
        let downloads = PreviewSamples.folder.url
        switch stage {
        case .drop:
            break
        case .dragging:
            viewModel.setDropTargeted(true)
        case .scanning, .preview, .failure:
            await viewModel.open(url: downloads, origin: .fileImporter)
        case .tidying, .done:
            await viewModel.open(url: downloads, origin: .fileImporter)
            await viewModel.tidy()
        case .undone, .partlyUndone:
            await viewModel.open(url: downloads, origin: .fileImporter)
            await viewModel.tidy()
            await viewModel.undo()
        }
    }
}
#endif
