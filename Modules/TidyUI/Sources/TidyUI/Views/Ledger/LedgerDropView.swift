internal import SwiftUI

/// Ledger — Drop, and Failure.
///
/// The empty state is the hero, but a composed one: the app icon's idea drawn
/// small — a folder with a photo, a page and a sound waiting above it — the
/// promise in words, one button, and the folders already granted. A refused
/// folder is said in the same card rather than in an alert, so the drop
/// target and the recent folders stay in reach and a refusal is never a dead
/// end.
struct LedgerDropView: View {
    @Bindable var viewModel: MainViewModel
    @State private var isChoosingFolder = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 18) {
            dropCard
            if !viewModel.recentFolders.isEmpty {
                recents
            }
            Label(
                module: "Everything happens on this Mac. Every tidy can be undone.",
                systemImage: "lock"
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerShape(.rect(cornerRadius: 26))
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            // The open panel is itself the permission grant — no dialog of ours
            // needs to ask for access first.
            guard case let .success(url) = result else { return }
            Task { await viewModel.open(url: url, origin: .openPanel) }
        }
    }

    private var isTargeted: Bool { viewModel.isDropTargeted }

    /// The refusal on screen, unless a folder is being dragged over it: then
    /// the card says what letting go will do instead.
    private var failure: String? {
        guard !isTargeted, case let .failure(message) = viewModel.state else { return nil }
        return message
    }

    private var dropCard: some View {
        VStack(spacing: 14) {
            if let failure {
                LedgerRefusal(message: failure) { viewModel.startOver() }
            } else {
                LedgerStillLife(isTargeted: isTargeted)
                    .padding(.bottom, 4)
                VStack(spacing: 6) {
                    Group {
                        if isTargeted {
                            Text(module: "Release to see the plan")
                        } else {
                            Text(module: "Drop a folder to tidy")
                        }
                    }
                    .font(.title.weight(.semibold))
                    Group {
                        if isTargeted {
                            Text(module: "Nothing moves yet — you’ll review every file first.")
                        } else {
                            Text(module: "Files are sorted into neat subfolders.\nNothing moves until you approve it.")
                        }
                    }
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Button(module: "Choose Folder…") { isChoosingFolder = true }
                    .tidyButtonStyle(.secondary)
                    .controlSize(.large)
                    .padding(.top, 4)
                    .opacity(isTargeted ? 0 : 1)
                    .disabled(isTargeted)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(14)))
                .fill(isTargeted ? AnyShapeStyle(Theme.mintWash) : AnyShapeStyle(.clear))
        }
        .overlay {
            // The dashes join into a solid rim while something is over the
            // window: the whole window is the target, the card only says so.
            ConcentricRectangle(corners: .concentric(minimum: .fixed(14)))
                .stroke(
                    isTargeted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary),
                    style: StrokeStyle(
                        lineWidth: isTargeted ? 2 : 1.25,
                        dash: isTargeted ? [] : [6, 5]
                    )
                )
        }
        .scaleEffect(isTargeted && !reduceMotion ? 1.01 : 1)
        .animation(
            reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0.2),
            value: isTargeted
        )
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if failure == nil {
                    Text(module: "Recent")
                } else {
                    Text(module: "Or pick up where you left off")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)

            // Wraps rather than runs off the edge: how many there are and how
            // long their names run is up to the user and the language.
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(viewModel.recentFolders) { folder in
                    LedgerRecentChip(folder: folder) {
                        Task { await viewModel.openRecent(folder) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isTargeted ? 0.35 : 1)
    }
}

/// A folder already granted, one click from a fresh preview. One whose grant
/// has lapsed says so in its glyph, its weight and its help tag, and is still
/// offered: opening it again is how the grant comes back.
private struct LedgerRecentChip: View {
    let folder: RecentFolder
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: folder.hasLostAccess ? "questionmark.folder" : "folder")
                    .foregroundStyle(
                        folder.hasLostAccess ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary)
                    )
                Text(folder.displayName)
                    .foregroundStyle(folder.hasLostAccess ? .secondary : .primary)
            }
            .lineLimit(1)
        }
        .tidyButtonStyle(.secondary)
        .help(
            folder.hasLostAccess
                ? Text(module: "Access was lost — open it again to re-grant")
                : Text(verbatim: folder.path)
        )
    }
}

/// The hero: three sheets above a folder, the icon's idea in SF Symbols. On
/// drag-over the sheets settle toward the folder and it opens to receive them.
private struct LedgerStillLife: View {
    let isTargeted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: -6) {
                sheet("photo", angle: -12)
                sheet("doc.text", angle: 0)
                    .offset(y: -8)
                sheet("waveform", angle: 12)
            }
            // Settling in, and aside, so the badge the folder grows is not
            // drawn over the last sheet.
            .scaleEffect(isTargeted ? 0.9 : 1, anchor: .bottom)
            .offset(
                x: isTargeted ? -10 : 0,
                y: isTargeted && !reduceMotion ? -28 : -40
            )

            Image(systemName: isTargeted ? "folder.fill.badge.plus" : "folder.fill")
                .font(.system(size: 64, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(
                    isTargeted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary)
                )
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 140, height: 104)
        .accessibilityHidden(true)
    }

    private func sheet(_ symbol: String, angle: Double) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Theme.contentBackground)
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(.tertiary, lineWidth: 1)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 30, height: 38)
            .rotationEffect(.degrees(angle), anchor: .bottom)
    }
}

/// A refused folder, said where the content would be: what happened, in the
/// words `FailureMessage` chose for it, and the way back.
private struct LedgerRefusal: View {
    let message: String
    let startOver: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "xmark.octagon")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true)
            Button(module: "Choose Another Folder", action: startOver)
                .tidyButtonStyle(.secondary)
                .controlSize(.large)
                .padding(.top, 4)
        }
    }
}

#if DEBUG
#Preview("Ledger — Drop", traits: .fixedLayout(width: 640, height: 520)) {
    MainWindowPreview(.drop, layout: .ledger)
}

#Preview("Ledger — Drop, dragging over", traits: .fixedLayout(width: 640, height: 520)) {
    MainWindowPreview(.dragging, layout: .ledger)
}

#Preview("Ledger — Failure", traits: .fixedLayout(width: 640, height: 520)) {
    MainWindowPreview(.failure, layout: .ledger)
}
#endif
