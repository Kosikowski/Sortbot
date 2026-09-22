internal import SwiftUI

/// Before & After — the empty window, which teaches the app before anything is
/// in it: the Now slot on the left is where a folder goes, and on the right a
/// faint tree of the folders a tidy makes waits to be filled. A folder dragged
/// over the window lights both halves up.
///
/// A refused folder is said in the same slot, where the folder would have
/// appeared; the slot stays a drop target and the remembered folders stay
/// under it.
struct BeforeAfterDropView: View {
    @Bindable var viewModel: MainViewModel
    var failure: String?
    @State private var isChoosingFolder = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isTargeted = viewModel.isDropTargeted
        VStack(alignment: .leading, spacing: 14) {
            BeforeAfterPanes {
                VStack(alignment: .leading, spacing: 10) {
                    BeforeAfterPaneHeader(
                        title: localised("Now"),
                        detail: localised("A folder as it is")
                    )
                    dropZone(isTargeted: isTargeted)
                }
            } after: {
                VStack(alignment: .leading, spacing: 10) {
                    BeforeAfterPaneHeader(
                        title: localised("After"),
                        detail: localised("The same files, in folders")
                    )
                    BeforeAfterGhostTree(
                        folders: BeforeAfterGhostTree.example(),
                        note: localised(
                            "Tidy Folders sorts a folder into subfolders like these, and shows you every file before anything moves."
                        ),
                        isDimmed: !isTargeted,
                        fillsHeight: true
                    )
                }
            }
            .frame(maxHeight: 360)

            recentFolders
                .padding(.horizontal, 16)
                .opacity(isTargeted ? 0.35 : 1)

            Spacer(minLength: 0)
            Label {
                Text(module: "Everything happens on this Mac.")
            } icon: {
                Image(systemName: "lock")
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 4)
        .padding(.bottom, 14)
        .animation(reduceMotion ? nil : .spring(duration: 0.25), value: isTargeted)
        .fileImporter(
            isPresented: $isChoosingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            // The open panel is itself the permission grant — no dialog of ours
            // needs to ask for access first.
            guard case let .success(url) = result else { return }
            Task { await viewModel.open(url: url, origin: .openPanel) }
        }
    }

    // MARK: The Now slot

    private func dropZone(isTargeted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Group {
            if let failure, !isTargeted {
                refusal(failure)
            } else {
                // The picture goes first when the window is too short for it:
                // the words and the button are what the slot is for.
                ViewThatFits(in: .vertical) {
                    invitation(isTargeted: isTargeted, showsArt: true)
                    invitation(isTargeted: isTargeted, showsArt: false)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            shape.fill(
                isTargeted ? AnyShapeStyle(Theme.mintWash) : AnyShapeStyle(.quaternary.opacity(0.3))
            )
        }
        .overlay {
            shape.stroke(
                isTargeted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary),
                style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.25, dash: isTargeted ? [] : [6, 5])
            )
        }
        .scaleEffect(isTargeted && !reduceMotion ? 1.01 : 1)
    }

    private func invitation(isTargeted: Bool, showsArt: Bool) -> some View {
        VStack(spacing: 12) {
            if showsArt {
                BeforeAfterDropArt(isTargeted: isTargeted)
            }
            VStack(spacing: 4) {
                Group {
                    if isTargeted {
                        Text(module: "Release to see the plan")
                    } else {
                        Text(module: "Drop a folder to tidy")
                    }
                }
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                Group {
                    if isTargeted {
                        Text(module: "Nothing moves yet — you’ll review every file first.")
                    } else {
                        Text(module: "Files are sorted into neat subfolders.\nNothing moves until you approve it.")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button(module: "Choose Folder…") { isChoosingFolder = true }
                .tidyButtonStyle(.secondary)
                .opacity(isTargeted ? 0 : 1)
        }
    }

    private func refusal(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "xmark.octagon")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(module: "Choose Another Folder") { viewModel.startOver() }
                .tidyButtonStyle(.secondary)
                .controlSize(.large)
                .padding(.top, 4)
        }
    }

    // MARK: Remembered folders

    @ViewBuilder
    private var recentFolders: some View {
        if !viewModel.recentFolders.isEmpty {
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
                // Wraps, so a sixth folder or a long Polish name moves to the
                // next line instead of running off the window.
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(viewModel.recentFolders) { folder in
                        recentChip(folder)
                    }
                }
            }
        }
    }

    private func recentChip(_ folder: RecentFolder) -> some View {
        Button {
            Task { await viewModel.openRecent(folder) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: folder.hasLostAccess ? "questionmark.folder" : "folder")
                    .foregroundStyle(
                        folder.hasLostAccess ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary)
                    )
                    .accessibilityHidden(true)
                Text(verbatim: folder.displayName)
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
        // The glyph that says so is hidden from VoiceOver, so it is said here.
        .accessibilityHint(
            folder.hasLostAccess
                ? localised("Access was lost — open it again to re-grant")
                : ""
        )
    }
}

/// A folder with sheets rising out of it: the drop slot's picture, which turns
/// mint and gains a plus while a folder is held over the window.
struct BeforeAfterDropArt: View {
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
            .offset(y: isTargeted && !reduceMotion ? -26 : -40)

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

#if DEBUG
#Preview("Before & After — Drop", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.drop, layout: .beforeAfter)
}

#Preview("Before & After — Drop, dragging over", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.dragging, layout: .beforeAfter)
}

#Preview("Before & After — Failure", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.failure, layout: .beforeAfter)
}
#endif
