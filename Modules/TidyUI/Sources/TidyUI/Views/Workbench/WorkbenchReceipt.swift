internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// The receipt's table of contents: every folder that received files, ticked,
/// with its count, in the rows the plan had them in. Anything that did not
/// move sits apart, never folded in with what did.
struct WorkbenchReceiptSidebar: View {
    @Bindable var viewModel: MainViewModel
    let folderName: String
    let receipt: TidyReceipt
    /// Where the tidy filed into, when the window knows.
    let target: WorkbenchTidyTarget?

    var body: some View {
        List {
            let files = localised("\(receipt.movedCount) files")
            WorkbenchFolderHeader(name: folderName, detail: localised("\(files) moved"))
            Section {
                ForEach(viewModel.tidiedFolders) { folder in
                    WorkbenchSidebarRow(title: folder.title, symbol: symbol(for: folder)) {
                        HStack(spacing: 4) {
                            Text(folder.count.formatted())
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Theme.mintMark)
                                .accessibilityLabel(Text(module: "Done"))
                        }
                        .font(.callout)
                    }
                    .help(Text(verbatim: folder.directory))
                }
            } header: {
                sectionTitle
            }
            if receipt.hasFailures {
                Section {
                    WorkbenchSidebarRow(
                        title: localised("Skipped"),
                        symbol: "exclamationmark.triangle"
                    ) {
                        WorkbenchSidebarCount(
                            text: receipt.failures.count.formatted(),
                            isEmphasised: true
                        )
                    }
                } header: {
                    Text(module: "Won’t move")
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var sectionTitle: some View {
        switch target {
        case let .some(target):
            let folder = target.destination ?? folderName
            Text(module: "Now in “\(folder)”")
        case .none:
            Text(module: "Where they went")
        }
    }

    private func symbol(for folder: TidiedFolder) -> String {
        viewModel.tidiedPlan?.groups
            .first { $0.title == folder.title }
            .map(WorkbenchSymbol.symbol(for:)) ?? "folder"
    }
}

/// The receipt in full: the sentence, the files that did not move and why —
/// first, never buried — then every move as a table.
struct WorkbenchReceiptDetail: View {
    @Bindable var viewModel: MainViewModel
    let folderName: String
    let receipt: TidyReceipt
    let target: WorkbenchTidyTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headline
            if receipt.hasFailures {
                failures
            }
            if !receipt.isRecorded {
                WorkbenchCautionBanner(
                    text: localised("The files moved, but this tidy could not be written to the history — so it can't be undone from here. Open the folder in the Finder to see where they went.")
                )
                .padding(.horizontal, 16)
            }
            Table(moves) {
                TableColumn(localised("Moved")) { move in
                    HStack(spacing: 6) {
                        WorkbenchFileIcon(candidate: move.candidate)
                        Text(move.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                TableColumn(localised("Now in")) { move in
                    Text(move.nowIn)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .tableStyle(.inset)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
        }
        .padding(.top, 14)
    }

    private var headline: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(Theme.mintMark)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(module: "“\(folderName)” is tidy")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(summary)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        let fileText = localised("\(receipt.movedCount) files")
        let folderText = localised("\(receipt.folderCount) folders")
        let seconds = receipt.duration.formatted(.number.precision(.fractionLength(1)))
        return localised("\(fileText) sorted into \(folderText) in \(seconds)s")
    }

    /// Every file that did not move, by name, with the reason it gives.
    private var failures: some View {
        VStack(alignment: .leading, spacing: 6) {
            let files = localised("\(receipt.failures.count) files")
            Label {
                Text(module: "Skipped: \(files)")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.caution)
            }
            .font(.callout.weight(.semibold))
            ForEach(receipt.failures, id: \.operation.sourceRelativePath) { failure in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: failure.operation.sourceRelativePath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: failure.reason)
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.leading, 26)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.cautionWash)
        }
        .padding(.horizontal, 16)
    }

    private var moves: [WorkbenchMove] {
        guard let plan = viewModel.tidiedPlan else { return [] }
        return WorkbenchMove.moves(
            in: plan,
            failures: receipt.failures,
            destination: target?.destination
        )
    }
}

/// After an undo: the files are back, said plainly, with the count.
struct WorkbenchUndoneDetail: View {
    let folderName: String
    let restoredCount: Int

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            let files = localised("\(restoredCount) files")
            Text(module: "Restored \(files)")
                .font(.title.weight(.semibold))
                .monospacedDigit()
            Text(module: "“\(folderName)” is back to how it was.")
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Where a tidy filed into, noted when the user approved it.
///
/// The view model lets go of the destination the moment a tidy starts, and the
/// receipt it keeps carries only counts, so without this the receipt could
/// only give paths relative to a folder it could not name.
struct WorkbenchTidyTarget: Equatable {
    /// The folder filed into when it was not the tidied one.
    let destination: String?
}
