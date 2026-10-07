internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// Before & After — reading a folder. The same two panes the plan will fill,
/// waiting: blank tiles where the folder will appear, and the folders it will
/// sort into still to come.
///
/// The scan reports nothing until it is finished, so nothing here is counted:
/// the tiles are placeholders, not files.
struct BeforeAfterScanningView: View {
    let folderName: String
    /// Stops the read and goes back to the drop target.
    let cancel: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Enough blank tiles to fill the field at its largest tile size.
    private static let placeholders = 168

    var body: some View {
        BeforeAfterPanes {
            VStack(alignment: .leading, spacing: 10) {
                BeforeAfterPaneHeader(
                    title: localised("\(folderName) now"),
                    detail: localised("Reading the folder…")
                )
                BeforeAfterTileFieldView(
                    field: .reading(placeholders: Self.placeholders),
                    summary: localised("Reading the folder…")
                )
                .phaseAnimator(reduceMotion ? [1.0] : [1.0, 0.55]) { field, opacity in
                    field.opacity(opacity)
                } animation: { _ in
                    .easeInOut(duration: 1.1)
                }
                Label {
                    Text(module: "Counting and sorting files. Nothing is moved.")
                } icon: {
                    Image(systemName: "eye")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        } after: {
            VStack(alignment: .leading, spacing: 12) {
                BeforeAfterPaneHeader(
                    title: localised("After tidying"),
                    detail: localised("Sorting into categories")
                ) {
                    ProgressView().controlSize(.small)
                }
                placeholderFolders
            }
        }
        .padding(.top, 4)
        .tidyBar(edge: .bottom) {
            // Where the plan's button will be, busy until there is a plan,
            // and the way out of a read that is taking too long.
            BeforeAfterActionBar {
                // Esc too: nothing has been decided yet, so there is nothing
                // to lose by it.
                Button(module: "Cancel", action: cancel)
                    .tidyButtonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                Button {} label: {
                    BeforeAfterBusyLabel(title: localised("Tidy"))
                }
                .tidyButtonStyle(.primary)
                .disabled(true)
            }
        }
    }

    /// The shape of a tree that has not arrived: grey folders and bars where
    /// the names will be.
    private var placeholderFolders: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach([150, 90, 60, 110, 80], id: \.self) { width in
                HStack(spacing: 8) {
                    BeforeAfterFolderGlyph(isGhost: true)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(.quaternary)
                        .frame(width: CGFloat(width), height: 12)
                }
            }
        }
        .padding(.leading, 19)
        .padding(.top, 6)
        .accessibilityHidden(true)
    }
}

/// Before & After — the tidy running. The field still shows the folder as the
/// plan found it, with every file on its way lit up, and the right shows the
/// folders they are going into.
///
/// The tidy reports nothing per file until it returns, so this shows what is
/// under way rather than a count of what has moved.
struct BeforeAfterTidyingView: View {
    let folderName: String
    let plan: TidyPlan?
    /// Said while the files move — a folder dropped meanwhile was not opened,
    /// and why — and cleared by pressing it.
    var notice: String?
    var dismissNotice: () -> Void = {}

    var body: some View {
        let field = plan.map(BeforeAfterTileField.tidying) ?? .reading(placeholders: 0)
        let folders = plan.map { TidiedFolder.list(plan: $0, failures: []) } ?? []
        let moving = plan?.movingCount ?? 0
        let folderCount = plan?.destinationFolderCount ?? 0

        VStack(alignment: .leading, spacing: 8) {
            if let notice {
                BeforeAfterNoticeBar(text: notice, dismiss: dismissNotice)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            }
            panes(field: field, folders: folders, moving: moving, folderCount: folderCount)
        }
        .tidyBar(edge: .bottom) {
            BeforeAfterActionBar {
                Button {} label: {
                    BeforeAfterBusyLabel(title: localised("Tidying"))
                }
                .tidyButtonStyle(.primary)
                .disabled(true)
            }
        }
    }

    private func panes(
        field: BeforeAfterTileField,
        folders: [TidiedFolder],
        moving: Int,
        folderCount: Int
    ) -> some View {
        BeforeAfterPanes {
            VStack(alignment: .leading, spacing: 10) {
                BeforeAfterPaneHeader(
                    title: localised("\(folderName) now"),
                    detail: localised("\(field.tiles.count) items")
                )
                BeforeAfterTileFieldView(
                    field: field,
                    summary: localised("Moving \(moving) files into \(folderCount) folders"),
                    highlightsMoving: true
                )
                Label {
                    Text(module: "Each move is written down before it happens, so the tidy can be undone.")
                } icon: {
                    Image(systemName: "list.bullet.clipboard")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        } after: {
            VStack(alignment: .leading, spacing: 8) {
                Text(localised("Moving \(moving) files into \(folderCount) folders"))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Theme.mint)
                    .accessibilityLabel(Text(module: "Tidying"))
                BeforeAfterStatusTree(folders: folders, mark: .none)
                    .padding(.top, 6)
            }
        }
        .padding(.top, 4)
    }
}

/// The After tree once the plan has been handed over: the same blue folders,
/// with their counts, and a mark for each once the tidy has filled it.
struct BeforeAfterStatusTree<Footer: View>: View {
    enum Mark {
        case none
        case done
    }

    let folders: [TidiedFolder]
    let mark: Mark
    @ViewBuilder var footer: Footer

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(folders) { folder in
                    row(name: BeforeAfterTree.folderName(of: folder), count: folder.count, depth: 0)
                    ForEach(folder.subfolders) { subfolder in
                        row(name: subfolder.title, count: subfolder.count, depth: 1)
                    }
                }
                footer
            }
            .padding(.bottom, 12)
        }
    }

    private func row(name: String, count: Int, depth: Int) -> some View {
        HStack(spacing: 8) {
            switch mark {
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.mintMark)
                    .frame(width: 18)
                    .accessibilityLabel(Text(module: "Done"))
            case .none:
                EmptyView()
            }
            BeforeAfterFolderGlyph()
            Text(verbatim: name)
                .fontWeight(depth == 0 ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(count, format: .number)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.leading, CGFloat(depth) * 26)
        .padding(.vertical, 3)
        .padding(.trailing, 6)
        .accessibilityElement(children: .combine)
    }
}

extension BeforeAfterStatusTree where Footer == EmptyView {
    init(folders: [TidiedFolder], mark: Mark) {
        self.init(folders: folders, mark: mark) { EmptyView() }
    }
}

#if DEBUG
#Preview("Before & After — Scanning", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.scanning, layout: .beforeAfter)
}

#Preview("Before & After — Tidying", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.tidying, layout: .beforeAfter)
}
#endif
