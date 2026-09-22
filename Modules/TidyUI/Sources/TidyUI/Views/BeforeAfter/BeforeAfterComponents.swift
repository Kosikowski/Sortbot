internal import Foundation
internal import SwiftUI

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
        let id: String
        let name: String
        var depth = 0
    }

    let folders: [Folder]
    let note: String
    var isDimmed = true
    /// Stretch to the height offered, to sit level with the pane beside it.
    var fillsHeight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(folders) { folder in
                HStack(spacing: 8) {
                    BeforeAfterFolderGlyph(isGhost: isDimmed)
                    Text(verbatim: folder.name)
                        .foregroundStyle(isDimmed ? .tertiary : .secondary)
                        .lineLimit(1)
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
        .animation(.snappy(duration: 0.25), value: isDimmed)
        .accessibilityElement(children: .combine)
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
