internal import SwiftUI

/// What an inset SwiftUI `List` gave the lists of files, for those drawn in a
/// `LazyVStack` instead.
///
/// A `List` or `Table` is an NSTableView underneath, and one handed 250 rows
/// or more in one update makes AppKit log a reentrant operation in its
/// delegate — a warning AppKit says will become an assert. A folder of a few
/// hundred files is an ordinary thing to tidy, so the plans, the queue, the
/// receipt and the progress list are stacks instead, which no table backs.
/// `Spikes/ListReentrancy` shows the warning with nothing of Sortbot's in it.
///
/// A list of folders, which a few hundred files cannot reach, can stay a
/// `List`: the Workbench's sidebar and the recent folders do.
extension View {
    /// A row, inset as an inset list's are, with a hairline under it.
    func lazyListRow(inset: CGFloat = LazyListMetrics.inset) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, inset)
            .padding(.vertical, LazyListMetrics.rowPadding)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1 / 2)
                    .padding(.horizontal, inset)
                    .accessibilityHidden(true)
            }
    }

    /// A section's header, pinned while its rows scroll beneath it, on the
    /// list's own background so they do not show through.
    func lazyListSectionHeader(inset: CGFloat = LazyListMetrics.inset) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, inset)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .background(Theme.contentBackground)
    }

    /// The scroll view a lazy list sits in: the inset list's background, and
    /// the soft edge under the bar at the bottom of the window.
    func lazyListScroller() -> some View {
        background(Theme.contentBackground)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
    }
}

enum LazyListMetrics {
    /// How far rows and headers sit in from the edges, as an inset list's do.
    static let inset: CGFloat = 20
    static let rowPadding: CGFloat = 5
}
