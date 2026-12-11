internal import SwiftUI
internal import TidyApplication

/// How every layout's receipt says what a tidy did.
///
/// One place, as `UndoWording` is for an undo. Three layouts built the
/// sentence under the headline from translated parts, which cannot agree in
/// Polish — "do 3 foldery" where it must be "do 3 folderów" — and wrote
/// "1.2s" where the fourth wrote "1.2 s"; and every one of them said a folder
/// was tidy, and offered to undo, after a tidy in which every move failed.
enum ReceiptWording {
    /// True when not one file moved: every move failed. Nothing about the
    /// folder changed, so it is not "tidy", and there is nothing to undo.
    static func movedNothing(_ receipt: TidyReceipt) -> Bool {
        receipt.movedCount == 0
    }

    /// Whether the receipt offers Undo: when the tidy is on record and still
    /// standing, and something moved for it to put back.
    static func offersUndo(_ receipt: TidyReceipt, canUndoLastTidy: Bool) -> Bool {
        canUndoLastTidy && !movedNothing(receipt)
    }

    /// "12 files sorted into 3 folders in 0.8 s", as one sentence in the
    /// catalogue, so each language makes its own counts and cases agree.
    static func summary(_ receipt: TidyReceipt) -> String {
        let seconds = receipt.duration.formatted(.number.precision(.fractionLength(1)))
        return localised(
            "\(receipt.movedCount) files sorted into \(receipt.folderCount) folders in \(seconds) s"
        )
    }

    /// The headline of a tidy in which nothing moved.
    static var nothingMoved: String {
        localised("Nothing could be moved")
    }

    /// The line under it: what that means for the folder. Why is in the list
    /// of files that did not move, which every layout shows beneath.
    static func nothingMovedDetail(folderName: String) -> String {
        localised("None of the files moved, so “\(folderName)” is as it was.")
    }

    /// Where the files are now, for a tidy that filed them into another
    /// folder: the paths on the receipt are that folder's, not the one the
    /// headline names.
    static func destination(_ folderName: String) -> String {
        localised("Now in “\(folderName)”")
    }

    /// The folder a tidy made its folders in, for a place about those
    /// folders after an undo, when the files no longer are "now in" it.
    static func inside(_ folderName: String) -> String {
        localised("Inside “\(folderName)”")
    }
}

/// A receipt, not a celebration: what happened, what didn't, and the way back.
struct ReceiptView: View {
    let folderName: String
    let receipt: TidyReceipt
    @Bindable var viewModel: MainViewModel

    @State private var showsFailureDetail = false

    var body: some View {
        let movedNothing = ReceiptWording.movedNothing(receipt)
        VStack(spacing: 14) {
            if let notice = viewModel.notice {
                // A folder handed over while the files moved, and why it was
                // not opened: the receipt is where it is still read.
                NoticeLine(text: notice) { viewModel.dismissNotice() }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            if movedNothing {
                // Neutral rather than the check: nothing about the folder
                // changed, and the reasons are below.
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(Theme.caution)
                    .accessibilityHidden(true)

                Text(verbatim: ReceiptWording.nothingMoved)
                    .font(.title2.weight(.semibold))

                Text(verbatim: ReceiptWording.nothingMovedDetail(folderName: folderName))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(.tint)
                    .transition(.symbolEffect(.drawOn))
                    .accessibilityHidden(true)

                Text(module: "\(folderName) is sorted")
                    .font(.title2.weight(.semibold))

                Text(verbatim: ReceiptWording.summary(receipt))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                if let elsewhere = viewModel.destinationFolderName {
                    // The headline names the folder tidied; the files are in
                    // another one, and this is the only place that says so.
                    Label(ReceiptWording.destination(elsewhere), systemImage: "arrow.up.forward.app")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if receipt.hasFailures {
                failureSection
            }

            if !receipt.isRecorded {
                unrecordedNotice
            }

            if viewModel.lastTidyWasUndoneElsewhere {
                // Why there is no Undo: History put this tidy back while its
                // receipt was on screen.
                Label(module: "This sort was undone from History", systemImage: "clock.arrow.circlepath")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                // Offered only when there is something on record to undo *from*,
                // and something moved to undo. A tidy whose journal write failed
                // has moved the files with nothing saying where from, so a
                // button here could only fail.
                if ReceiptWording.offersUndo(receipt, canUndoLastTidy: viewModel.canUndoLastTidy) {
                    Button {
                        Task { await viewModel.undo() }
                    } label: {
                        Label(module: "Undo", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.glass)
                    .disabled(viewModel.isUndoing)
                    .tidyShortcut(KeyboardShortcut("z", modifiers: .command))
                }

                Button {
                    viewModel.startOver()
                } label: {
                    Label(module: "New Sort", systemImage: "wand.and.sparkles")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                // The window cannot leave the receipt while the undo is
                // moving files, so the button does not pretend it can.
                .disabled(viewModel.isUndoing)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Said plainly, and beside the receipt rather than instead of it: the files
    /// did move, and that is exactly why the missing record matters.
    private var unrecordedNotice: some View {
        Label {
            Text(module: "The files moved, but this sort could not be written to the history — so it can't be undone from here. Open the folder in the Finder to see where they went.")
                .font(.callout)
                .multilineTextAlignment(.leading)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: 380, alignment: .leading)
    }

    /// Failures are never buried: the count is always visible and expands to the
    /// exact files and reasons.
    private var failureSection: some View {
        VStack(spacing: 6) {
            Button {
                showsFailureDetail.toggle()
            } label: {
                Label {
                    Text(module: "Skipped: \(receipt.failures.count) files")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.callout)
            }
            .buttonStyle(.link)

            if showsFailureDetail {
                // Bounded, so a long list scrolls rather than pushing the
                // buttons out of the window.
                BoundedScroll(maxHeight: 180) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(receipt.failures, id: \.operation.sourceRelativePath) { failure in
                            Text(verbatim: "\(failure.operation.sourceRelativePath) — \(failure.reason)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // The list's own width, centred under the line above it: a
                // scroll view takes all the width it is offered, and the list
                // sat against the window's edge.
                .frame(maxWidth: 380)
            }
        }
    }
}

struct UndoneView: View {
    let folderName: String
    let receipt: UndoReceipt
    @Bindable var viewModel: MainViewModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)

            Text(verbatim: UndoWording.headline(receipt))
                .font(.title2.weight(.semibold))
                .monospacedDigit()

            Text(verbatim: UndoWording.detail(folderName: folderName, receipt))
                .font(.callout)
                .foregroundStyle(.secondary)

            UndoAccount(receipt: receipt)

            if let notice = viewModel.notice {
                NoticeLine(text: notice) { viewModel.dismissNotice() }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            Button {
                viewModel.startOver()
            } label: {
                Label(module: "New Sort", systemImage: "wand.and.sparkles")
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(viewModel.isUndoing)
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FailureView: View {
    let message: String
    @Bindable var viewModel: MainViewModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "xmark.octagon")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)

            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            Button(module: "Choose Another Folder") { viewModel.startOver() }
                .buttonStyle(.glass)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
#Preview("Done", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.done)
}

#Preview("Done — dark", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.done).preferredColorScheme(.dark)
}

#Preview("Undone", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.undone)
}

#Preview("Partly undone", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.partlyUndone)
}
#endif
