internal import SwiftUI
internal import TidyApplication

/// Ledger — Done. A receipt, not a celebration: one check mark, the sentence
/// that says what happened, then the receipt itself — every folder that
/// received files, with its count on a dotted leader — and the files that did
/// not move, with their reasons, open rather than behind a link.
struct LedgerReceiptView: View {
    let folderName: String
    let receipt: TidyReceipt
    @Bindable var viewModel: MainViewModel

    @State private var showsFailures = true
    /// Said when Show in Finder could not reach the folder, rather than leaving
    /// a button that did nothing.
    @State private var revealFailed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Worked out once a drawing: every grid row read these, and each read
        // walked the whole plan that ran.
        let lines = LedgerReceiptLine.lines(for: viewModel.tidiedFolders, plan: viewModel.tidiedPlan)
        let offersUndo = ReceiptWording.offersUndo(receipt, canUndoLastTidy: viewModel.canUndoLastTidy)
        LedgerCentredScroll {
            VStack(spacing: 14) {
                if let notice = viewModel.notice {
                    // A folder handed over while the files moved, and why it
                    // was not opened: the receipt is where it is still read.
                    LedgerNoticeBanner(text: notice) { viewModel.dismissNotice() }
                        .frame(maxWidth: 500)
                }

                headline

                if !lines.isEmpty || receipt.hasFailures {
                    receiptCard(lines)
                        .frame(maxWidth: 500)
                }

                if !receipt.isRecorded {
                    unrecordedNotice
                }

                actions(offersUndo: offersUndo)

                if revealFailed {
                    Text(module: "That folder can no longer be opened. Open it in Sortbot once to restore access.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                } else if viewModel.lastTidyWasUndoneElsewhere {
                    // Why the Undo has gone: History put this tidy back while
                    // its receipt was on screen.
                    Label(module: "This sort was undone from History", systemImage: "clock.arrow.circlepath")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if offersUndo {
                    Text(module: "Reversible any time from History.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
    }

    /// The check and "is tidy" — or, when every move failed, a caution and
    /// what that means for the folder, with the reasons in the card below.
    @ViewBuilder
    private var headline: some View {
        let movedNothing = ReceiptWording.movedNothing(receipt)
        Group {
            if movedNothing {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.caution)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.mintMark)
                    .transition(.symbolEffect(.drawOn))
            }
        }
        .font(.system(size: 40))
        .accessibilityHidden(true)

        VStack(spacing: 4) {
            if movedNothing {
                Text(verbatim: ReceiptWording.nothingMoved)
                    .font(.title.weight(.semibold))
                Text(verbatim: ReceiptWording.nothingMovedDetail(folderName: folderName))
                    .font(.body)
                    .foregroundStyle(.secondary)
            } else {
                Text(module: "“\(folderName)” is sorted")
                    .font(.title.weight(.semibold))
                Text(verbatim: ReceiptWording.summary(receipt))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private func receiptCard(_ lines: [LedgerReceiptLine]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !lines.isEmpty {
                // The folder the paths below are in, when it is not the one
                // the headline names.
                Group {
                    if let elsewhere = viewModel.destinationFolderName {
                        Text(verbatim: ReceiptWording.destination(elsewhere))
                    } else {
                        Text(module: "Where everything went")
                    }
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)

                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                    ForEach(Array(stride(from: 0, to: lines.count, by: 2)), id: \.self) { index in
                        GridRow {
                            LedgerReceiptLineView(line: lines[index])
                            if index + 1 < lines.count {
                                LedgerReceiptLineView(line: lines[index + 1])
                            } else {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                        }
                    }
                }
            }

            if receipt.hasFailures {
                if !lines.isEmpty {
                    Divider()
                }
                failures
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.quaternary.opacity(0.5))
        }
    }

    /// Failures are never buried: the count is always there, and opens to the
    /// exact files and reasons.
    private var failures: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.fold(reduceMotion: reduceMotion)) { showsFailures.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.caution)
                    Text(failureCount)
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showsFailures ? 0 : -90))
                }
                .font(.callout.weight(.medium))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // The chevron says it to the eye; this says it to VoiceOver.
            .accessibilityValue(showsFailures ? Text(module: "Expanded") : Text(module: "Collapsed"))

            if showsFailures {
                ForEach(receipt.failures, id: \.operation.sourceRelativePath) { failure in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(failure.operation.sourceRelativePath)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(failure.reason)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .font(.callout)
                    .padding(.leading, 22)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Said plainly, and beside the receipt rather than instead of it: the
    /// files did move, and that is exactly why the missing record matters.
    private var unrecordedNotice: some View {
        Label {
            Text(module: "The files moved, but this sort could not be written to the history — so it can't be undone from here. Open the folder in the Finder to see where they went.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: 420, alignment: .leading)
    }

    private func actions(offersUndo: Bool) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                // Offered only when there is something on record to undo from,
                // and something moved to undo. A tidy whose journal write
                // failed moved the files with nothing saying where from, so a
                // button here could only fail.
                if offersUndo {
                    Button {
                        Task { await viewModel.undo() }
                    } label: {
                        Label(module: "Undo", systemImage: "arrow.uturn.backward")
                    }
                    .tidyButtonStyle(.secondary)
                    .disabled(viewModel.isUndoing)
                    .tidyShortcut(KeyboardShortcut("z", modifiers: .command))
                }
                Button(module: "Show in Finder") {
                    Task { revealFailed = !(await viewModel.revealTidiedFolder()) }
                }
                .tidyButtonStyle(.secondary)
                Button {
                    viewModel.startOver()
                } label: {
                    Label(module: "New Sort", systemImage: "wand.and.sparkles")
                }
                .tidyButtonStyle(.primary)
                // The window cannot leave the receipt while the undo is
                // moving files, so the button does not pretend it can.
                .disabled(viewModel.isUndoing)
            }
            .controlSize(.large)
        }
    }

    /// One counted sentence, so the noun agrees with the number in every
    /// language — as the classic receipt's and the Workbench's do.
    private var failureCount: String {
        localised("Skipped: \(receipt.failures.count) files")
    }
}

/// One folder on the receipt: its name, the dots, its count.
private struct LedgerReceiptLineView: View {
    let line: LedgerReceiptLine

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: line.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(line.folder)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            LedgerDottedLeader()
            Text(line.count, format: .number)
                .monospacedDigit()
                .fontWeight(.medium)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// The dots that join a name to its number on a receipt.
private struct LedgerDottedLeader: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                let y = proxy.size.height * 0.72
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: proxy.size.width, y: y))
            }
            .stroke(.tertiary, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [0.1, 4]))
        }
        .frame(minWidth: 12)
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// Ledger — Undone. The receipt, reversed: the same place on screen, the check
/// replaced by the undo mark in the quiet colour, the count of what was put
/// back, and the two ways on.
struct LedgerUndoneView: View {
    let folderName: String
    let receipt: UndoReceipt
    @Bindable var viewModel: MainViewModel

    var body: some View {
        LedgerCentredScroll {
            VStack(spacing: 14) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text(verbatim: UndoWording.headline(receipt))
                        .font(.title.weight(.semibold))
                        .monospacedDigit()
                    Text(verbatim: UndoWording.detail(folderName: folderName, receipt))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .accessibilityElement(children: .combine)
                UndoAccount(receipt: receipt)

                if let notice = viewModel.notice {
                    LedgerNoticeBanner(text: notice) { viewModel.dismissNotice() }
                        .frame(maxWidth: 500)
                }

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        // A fresh preview of the same folder, not a replay: the
                        // folder is as it was, so the plan is made again and
                        // nothing moves until it is approved.
                        Button {
                            Task { await viewModel.tidyAgain() }
                        } label: {
                            Label(module: "Sort Again", systemImage: "arrow.uturn.forward")
                        }
                        .tidyButtonStyle(.secondary)
                        Button {
                            viewModel.startOver()
                        } label: {
                            Label(module: "New Sort", systemImage: "wand.and.sparkles")
                        }
                        .tidyButtonStyle(.primary)
                    }
                    .controlSize(.large)
                    // Neither may leave while an undo is still moving files.
                    .disabled(viewModel.isUndoing)
                }
                .padding(.top, 6)
            }
            .padding(20)
        }
    }
}

/// Content centred in the window while it fits, and scrolling once it does
/// not — a receipt for a folder with many categories must not push its
/// buttons off the bottom.
private struct LedgerCentredScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

#if DEBUG
#Preview("Ledger — Done", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.done, layout: .ledger)
}

#Preview("Ledger — Done (dark)", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.done, layout: .ledger)
        .preferredColorScheme(.dark)
}

#Preview("Ledger — Undone", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.undone, layout: .ledger)
}

#Preview("Ledger — Partly undone", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.partlyUndone, layout: .ledger)
}
#endif
