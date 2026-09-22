internal import SwiftUI
internal import TidyApplication

/// A receipt, not a celebration: what happened, what didn't, and the way back.
struct ReceiptView: View {
    let folderName: String
    let receipt: TidyReceipt
    @Bindable var viewModel: MainViewModel

    @State private var showsFailureDetail = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(.tint)
                .transition(.symbolEffect(.drawOn))

            Text(module: "\(folderName) is tidy")
                .font(.title2.weight(.semibold))

            Text(summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if receipt.hasFailures {
                failureSection
            }

            if !receipt.isRecorded {
                unrecordedNotice
            }

            HStack(spacing: 8) {
                // Offered only when there is something on record to undo *from*.
                // A tidy whose journal write failed has moved the files with
                // nothing saying where from, so a button here could only fail.
                if viewModel.canUndoLastTidy {
                    Button {
                        Task { await viewModel.undo() }
                    } label: {
                        Label(module: "Undo", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.glass)
                    .disabled(viewModel.isUndoing)
                    .keyboardShortcut("z", modifiers: .command)
                }

                Button {
                    viewModel.startOver()
                } label: {
                    Label(module: "New Tidy", systemImage: "wand.and.sparkles")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        let fileText = localised("\(receipt.movedCount) files")
        let folderText = localised("\(receipt.folderCount) folders")
        let seconds = receipt.duration.formatted(.number.precision(.fractionLength(1)))
        return localised("\(fileText) sorted into \(folderText) in \(seconds)s")
    }

    /// Said plainly, and beside the receipt rather than instead of it: the files
    /// did move, and that is exactly why the missing record matters.
    private var unrecordedNotice: some View {
        Label {
            Text(module: "The files moved, but this tidy could not be written to the history — so it can't be undone from here. Open the folder in the Finder to see where they went.")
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
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(receipt.failures, id: \.operation.sourceRelativePath) { failure in
                        Text(verbatim: "\(failure.operation.sourceRelativePath) — \(failure.reason)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 380, alignment: .leading)
            }
        }
    }
}

struct UndoneView: View {
    let folderName: String
    let restoredCount: Int
    @Bindable var viewModel: MainViewModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)

            Text(module: "Restored \(restoredCount) files")
                .font(.title2.weight(.semibold))
                .monospacedDigit()

            Text(module: "\(folderName) is back to how it was.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Button {
                viewModel.startOver()
            } label: {
                Label(module: "New Tidy", systemImage: "wand.and.sparkles")
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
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
#endif
