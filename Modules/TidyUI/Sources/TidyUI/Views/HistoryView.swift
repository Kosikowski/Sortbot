public import SwiftUI
internal import TidyDomain

/// Every past tidy, each still undoable — the promise that a tidy is never a
/// one-way door.
public struct HistoryView: View {
    @State private var viewModel: HistoryViewModel
    @State private var isConfirmingClear = false
    private let dismiss: () -> Void

    public init(viewModel: HistoryViewModel, dismiss: @escaping () -> Void) {
        self._viewModel = State(initialValue: viewModel)
        self.dismiss = dismiss
    }

    public var body: some View {
        VStack(spacing: 0) {
            content
            footer
        }
        .frame(width: 520, height: 420)
        .task { await viewModel.load() }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.historyWasLost, viewModel.isEmpty {
            // An empty list and a destroyed one look identical, and only one of
            // them means the tidies the user remembers can no longer be undone.
            // Saying nothing here would let the app pass the second off as the
            // first.
            ContentUnavailableView {
                Label(module: "The tidy history could not be read", systemImage: "exclamationmark.triangle")
            } description: {
                Text(module: "Past tidies can no longer be undone. The file it was kept in was left beside the new one, in case it can still be read by hand. Your files have not been changed.")
            }
        } else if viewModel.isEmpty {
            ContentUnavailableView {
                Label(module: "No tidies yet", systemImage: "clock.arrow.circlepath")
            } description: {
                Text(module: "Folders you tidy appear here, and can be undone at any time.")
            }
        } else {
            List(viewModel.entries) { entry in
                HistoryRow(
                    entry: entry,
                    isUndoing: viewModel.undoingID == entry.id,
                    undo: { Task { await viewModel.undo(id: entry.id) } },
                    showInFinder: { Task { await viewModel.showInFinder(id: entry.id) } }
                )
            }
            .listStyle(.inset)
        }
    }

    private var footer: some View {
        HStack {
            if let message = viewModel.message {
                // A real button rather than a tap gesture on a Text: the result
                // of an undo is exactly the message someone using VoiceOver
                // needs to be able to reach and clear.
                Button { viewModel.dismissMessage() } label: {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(module: "Dismisses this message"))
            }

            Spacer()

            if !viewModel.isEmpty {
                Button(module: "Clear History…", role: .destructive) { isConfirmingClear = true }
                    .buttonStyle(.glass)
            }

            Button(module: "Done", action: dismiss)
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
        }
        .padding(14)
        .confirmationDialog(
            Text(module: "Clear the tidy history?"),
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button(module: "Clear History", role: .destructive) {
                Task { await viewModel.clearHistory() }
            }
            Button(module: "Cancel", role: .cancel) {}
        } message: {
            // The files stay put; it is only the ability to undo that goes.
            Text(module: "Past tidies can no longer be undone. Your files are not changed.")
        }
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let isUndoing: Bool
    let undo: () -> Void
    let showInFinder: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            // An unfinished tidy is the one row in this list that is not a
            // settled fact, and it should not look like one.
            Image(systemName: entry.isUnfinished ? "exclamationmark.triangle" : "folder")
                .foregroundStyle(entry.isUnfinished ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.folderName)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            // Offered on every row, undoable or not: checking what a tidy did is
            // the point of the list, and for one that was interrupted it is the
            // only thing the app can still help with.
            Button(action: showInFinder) {
                Label(module: "Show in Finder", systemImage: "folder")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(Text(module: "Show in Finder"))

            if isUndoing {
                ProgressView().controlSize(.small)
            } else if entry.isUndoable {
                Button(action: undo) {
                    Label(module: "Undo", systemImage: "arrow.uturn.backward")
                }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("history.undo.\(entry.folderName)")
            } else if entry.isUnfinished {
                // No Undo offered: putting files back means knowing which ones
                // moved, and that is exactly what was never written down.
                Text(module: "Check this folder")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(module: "Undone")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        let files = localised("\(entry.fileCount) files")
        let when = entry.performedAt.formatted(.relative(presentation: .named))

        if entry.isUnfinished {
            // "Set out to move" rather than "moved": how many of them actually
            // moved is the one thing nobody can say.
            return localised("\(when) · interrupted, set out to move \(files)")
        }

        return switch entry.undoState {
        case .notUndone: localised("\(files) · \(when)")
        case .partiallyUndone: localised("\(files) · \(when) · partly undone")
        case .fullyUndone: localised("\(files) · \(when) · undone")
        }
    }
}

#if DEBUG
#Preview("History", traits: .fixedLayout(width: 520, height: 440)) {
    HistoryView(viewModel: HistoryViewModel(workflow: PreviewWorkflow()), dismiss: {})
}

#Preview("History — dark", traits: .fixedLayout(width: 520, height: 440)) {
    HistoryView(viewModel: HistoryViewModel(workflow: PreviewWorkflow()), dismiss: {})
        .preferredColorScheme(.dark)
}
#endif
