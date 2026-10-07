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

    var body: some View {
        // Read once: every read walks the plan that ran.
        let folders = viewModel.tidiedFolders
        List {
            let files = localised("\(receipt.movedCount) files")
            WorkbenchFolderHeader(name: folderName, detail: localised("\(files) moved"))
            // Left out when nothing moved: a heading over no folders would
            // say the files are somewhere they are not.
            if !folders.isEmpty {
                Section {
                    ForEach(folders) { folder in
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
                    // The folder the files are in now: the one filed into,
                    // when that was not the one tidied.
                    Text(verbatim: ReceiptWording.destination(viewModel.destinationFolderName ?? folderName))
                }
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

    private func symbol(for folder: TidiedFolder) -> String {
        GroupSymbol.symbol(for: folder, in: viewModel.tidiedPlan)
    }
}

/// The receipt in full: the sentence, the files that did not move and why —
/// first, never buried — then every move as a table.
struct WorkbenchReceiptDetail: View {
    @Bindable var viewModel: MainViewModel
    let folderName: String
    let receipt: TidyReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headline
            if let notice = viewModel.notice {
                // A folder handed over while the files moved, and why it was
                // not opened: the receipt is where it is still read.
                WorkbenchNoticeBar(text: notice) { viewModel.dismissNotice() }
                    .padding(.horizontal, 16)
            }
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

    /// The check and "is tidy" — or, when every move failed, a caution and
    /// what that means for the folder, with the reasons right below.
    private var headline: some View {
        let movedNothing = ReceiptWording.movedNothing(receipt)
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: movedNothing ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(movedNothing ? Theme.caution : Theme.mintMark)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if movedNothing {
                        Text(verbatim: ReceiptWording.nothingMoved)
                    } else {
                        Text(module: "“\(folderName)” is tidy")
                    }
                }
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                Text(verbatim: movedNothing
                    ? ReceiptWording.nothingMovedDetail(folderName: folderName)
                    : ReceiptWording.summary(receipt))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    /// Every file that did not move, by name, with the reason it gives.
    private var failures: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                // One counted sentence, so the noun agrees with the number
                // in every language.
                Text(module: "Skipped: \(receipt.failures.count) files")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.caution)
            }
            .font(.callout.weight(.semibold))
            // Bounded, so a long list scrolls within the box rather than
            // pushing the table of moves out of the window.
            BoundedScroll(maxHeight: 132) {
                VStack(alignment: .leading, spacing: 6) {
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
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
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
            destination: viewModel.destinationFolderName
        )
    }
}

/// After an undo: what came back, said plainly, with the count, and what did
/// not.
struct WorkbenchUndoneDetail: View {
    let folderName: String
    let receipt: UndoReceipt
    var notice: String?
    var dismissNotice: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 12) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: UndoWording.headline(receipt))
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                Text(verbatim: UndoWording.detail(folderName: folderName, receipt))
                    .foregroundStyle(.secondary)
                UndoAccount(receipt: receipt)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            // Apart from the account, so it stays a button to clear it by.
            if let notice {
                WorkbenchNoticeBar(text: notice, dismiss: dismissNotice)
                    .frame(maxWidth: 480)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
