internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// The sidebar while a folder is read: the folder, and the shape of the plan
/// to come. The scan reports no counts as it goes, so the rows are
/// placeholders rather than numbers the app does not have.
struct WorkbenchScanningSidebar: View {
    let folderName: String

    var body: some View {
        List {
            WorkbenchFolderHeader(name: folderName, detail: localised("Reading…"))
            Section {
                ForEach(0 ..< 5, id: \.self) { index in
                    Label(String(repeating: "M", count: 7 + index % 3 * 2), systemImage: "folder")
                        .redacted(reason: .placeholder)
                        .accessibilityHidden(true)
                }
            } header: {
                Text(module: "Will move")
            }
        }
        .listStyle(.sidebar)
    }
}

/// The detail while a folder is read: one plain statement that nothing is
/// moving yet.
struct WorkbenchScanningDetail: View {
    let folderName: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .padding(.bottom, 6)
            Text(module: "Reading “\(folderName)”…")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Label(module: "Counting and sorting files. Nothing is moved.", systemImage: "eye")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The sidebar while the plan runs: the folders it is filling, each with the
/// number of files on their way there.
struct WorkbenchTidyingSidebar: View {
    let folderName: String
    let plan: TidyPlan?

    var body: some View {
        List {
            let moving = plan?.movingCount ?? 0
            WorkbenchFolderHeader(name: folderName, detail: localised("Moving \(moving) files"))
            if let plan {
                Section {
                    ForEach(plan.groups.filter { !$0.movingEntries.isEmpty }) { group in
                        WorkbenchSidebarRow(
                            title: group.title,
                            symbol: GroupSymbol.symbol(for: group)
                        ) {
                            WorkbenchSidebarCount(text: group.movingEntries.count.formatted())
                        }
                    }
                } header: {
                    Text(module: "Will move")
                }
            }
        }
        .listStyle(.sidebar)
    }
}

/// The detail while the plan runs: what is being moved, and where to.
///
/// The move reports nothing until it is done, so this is the plan being
/// carried out rather than a live log, and the bar says it is under way
/// without claiming how far.
struct WorkbenchTidyingDetail: View {
    let folderName: String
    let plan: TidyPlan?
    let destination: String?
    /// Said while the files move — a folder dropped meanwhile was not opened,
    /// and why — and cleared by pressing it.
    var notice: String?
    var dismissNotice: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkbenchDetailHeader(
                title: localised("Tidying “\(folderName)”…"),
                subtitle: summary
            ) {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Theme.mint)
                    .padding(.top, 4)
                    .accessibilityLabel(Text(module: "Tidying"))
            }
            if let notice {
                WorkbenchNoticeBar(text: notice, dismiss: dismissNotice)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            Table(moves) {
                TableColumn(localised("Moving")) { move in
                    HStack(spacing: 6) {
                        WorkbenchFileIcon(candidate: move.candidate)
                        Text(move.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                TableColumn(localised("To")) { move in
                    Text(move.nowIn)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .tableStyle(.inset)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
        }
    }

    private var summary: String? {
        guard let plan else { return nil }
        let files = plan.movingCount
        let folders = plan.destinationFolderCount
        return localised("Moving \(files) files into \(folders) folders")
    }

    private var moves: [WorkbenchMove] {
        plan.map { WorkbenchMove.moves(in: $0, destination: destination) } ?? []
    }
}
