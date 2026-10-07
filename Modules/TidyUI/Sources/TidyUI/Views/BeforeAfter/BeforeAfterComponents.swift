internal import Foundation
internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// The two panes and the arrow between them. The arrow is the whole idea of
/// the app in one glyph, so it sits where the eye crosses from one to the
/// other.
struct BeforeAfterPanes<Now: View, After: View>: View {
    @ViewBuilder var now: Now
    @ViewBuilder var after: After

    var body: some View {
        GeometryReader { proxy in
            let arrowWidth: CGFloat = 36
            let nowWidth = BeforeAfterTileMetrics.paneWidth(splitting: proxy.size.width - arrowWidth)
            HStack(alignment: .top, spacing: 0) {
                now
                    .frame(width: nowWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .environment(\.beforeAfterPaneWidth, nowWidth)
                Image(systemName: "arrow.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: arrowWidth)
                    .padding(.top, 14)
                    .accessibilityHidden(true)
                after
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, 16)
    }
}

/// A pane's heading: a name and one line under it.
struct BeforeAfterPaneHeader<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension BeforeAfterPaneHeader where Trailing == EmptyView {
    init(title: String, detail: String) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// A destination folder as Finder draws it: the app icon's blue folder. Blue
/// means "a folder" here, as it does in Finder; mint stays the action colour.
struct BeforeAfterFolderGlyph: View {
    var size: CGFloat = 16
    var isGhost = false

    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: size))
            .foregroundStyle(isGhost ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Theme.folderBlue))
            .frame(width: size + 6)
            .accessibilityHidden(true)
    }
}

/// Folders a tidy makes, drawn faint: the promise before a folder is chosen,
/// or what was taken away again after an undo.
struct BeforeAfterGhostTree: View {
    struct Folder: Identifiable {
        /// A name for the example folders, a tidied folder's own id after an
        /// undo: one list holds both a dated rule's folders and the folder
        /// they sit in, so a name or a directory alone can repeat.
        let id: AnyHashable
        let name: String
        var depth = 0
        /// Files an undo could not put back, still in this folder — which
        /// is therefore still there, and drawn as a folder, not a ghost.
        var stayed: [String] = []
    }

    let folders: [Folder]
    let note: String
    var isDimmed = true
    /// Stretch to the height offered, to sit level with the pane beside it.
    var fillsHeight = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(folders) { folder in
                let isKept = !folder.stayed.isEmpty
                HStack(spacing: 8) {
                    BeforeAfterFolderGlyph(isGhost: isDimmed && !isKept)
                    Text(verbatim: folder.name)
                        .foregroundStyle(isDimmed && !isKept ? .tertiary : .secondary)
                        .lineLimit(1)
                    if isKept {
                        Spacer(minLength: 8)
                        // Words beside the mark, so the colour is never the
                        // only sign that this folder is still there.
                        HStack(spacing: 4) {
                            Circle().fill(Theme.caution).frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                            Text(localised("\(folder.stayed.count) still here"))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .help(Text(verbatim: folder.stayed.formatted(.list(type: .and))))
                    }
                }
                .padding(.leading, CGFloat(folder.depth) * 24)
            }
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(16)
        .frame(
            maxWidth: .infinity,
            maxHeight: fillsHeight ? .infinity : nil,
            alignment: .topLeading
        )
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .animation(.change(.snappy(duration: 0.25), reduceMotion: reduceMotion), value: isDimmed)
        .accessibilityElement(children: .combine)
    }

    /// The folders a tidy filed into, by the names they had on disk, each
    /// with the files an undo of it left there.
    ///
    /// - Parameter failures: what the undo could not put back. Each is a move
    ///   run backwards, so its source is where the file still is. One whose
    ///   source and destination are the same is a replaced file that could
    ///   not come back out of the Trash, which is in no folder here.
    nonisolated static func folders(
        filedBy plan: TidyPlan,
        leftBehind failures: [MoveFailure] = []
    ) -> [Folder] {
        let stillThere = failures
            .map(\.operation)
            .filter { $0.sourceRelativePath != $0.destinationRelativePath }
            .map(\.sourceRelativePath)
        func stayed(in directory: String) -> [String] {
            stillThere
                .filter { path in
                    let parent = RelativePath.parent(of: path)
                    return parent == directory || (!directory.isEmpty && parent.hasPrefix(directory + "/"))
                }
                .map(RelativePath.lastComponent(of:))
        }
        return TidiedFolder.list(plan: plan, failures: []).flatMap { folder in
            [Folder(
                id: folder.id,
                name: BeforeAfterTree.folderName(of: folder),
                stayed: stayed(in: folder.directory)
            )] + folder.subfolders.map {
                Folder(id: $0.id, name: $0.title, depth: 1, stayed: stayed(in: $0.directory))
            }
        }
    }

    /// The folders an ordinary tidy of a Downloads folder makes, named as the
    /// app names them on disk — which is not translated, so neither are these.
    static func example(now: Date = .now, calendar: Calendar = .current) -> [Folder] {
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: now) ?? now
        let months = [now, lastMonth].map { date in
            let parts = calendar.dateComponents([.year, .month], from: date)
            return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
        }
        return [
            Folder(id: "Screenshots", name: "Screenshots"),
            Folder(id: months[0], name: months[0], depth: 1),
            Folder(id: months[1], name: months[1], depth: 1),
            Folder(id: "Images", name: "Images"),
            Folder(id: "PDFs", name: "PDFs"),
            Folder(id: "Documents", name: "Documents"),
            Folder(id: "Archives", name: "Archives")
        ]
    }
}

/// A caution, not a refusal: said in the content, in words, with a mark that
/// does not depend on colour to be read.
struct BeforeAfterCautionBanner: View {
    let text: String
    var symbol = "exclamationmark.triangle.fill"

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.caution)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.cautionWash)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.caution.opacity(0.28), lineWidth: 0.75)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Something the window wants said that is not worth leaving the screen for —
/// a folder handed over while files moved, and why it was not opened — with
/// the way to clear it.
struct BeforeAfterNoticeBar: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        // A real button, so a person using VoiceOver can reach it and clear it.
        Button(action: dismiss) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(text)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.quaternary.opacity(0.5))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(module: "Dismisses this message"))
    }
}

/// The receipt's and the undo's headline: a large mark, what happened, and one
/// line of detail.
struct BeforeAfterOutcomeHeader: View {
    let symbol: String
    let tint: AnyShapeStyle
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 30))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }
}

/// The buttons that move the window on, floating over the bottom edge: glass
/// buttons side by side, not buttons inside a glass capsule.
struct BeforeAfterActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) { content }
                .controlSize(.large)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.bottom, 14)
        .padding(.top, 4)
    }
}

/// A primary button that is busy: a spinner beside its word, and disabled.
struct BeforeAfterBusyLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(title)
        }
    }
}
