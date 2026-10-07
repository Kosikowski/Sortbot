internal import SwiftUI
internal import TidyDomain

// The Workbench's lists of files, drawn in lazy stacks rather than in SwiftUI
// tables: a `Table` or `List` handed a few hundred rows at once makes AppKit
// warn of a reentrant table delegate — see `lazyListRow()`.

/// How a folder's files are ordered: as the plan lists them, or by a column.
struct WorkbenchSort: Equatable {
    enum Column: Equatable {
        case name
        case size
    }

    var column: Column
    var isAscending: Bool

    /// The files in this order, or as they came when there is none. Names in
    /// the Finder's order, with numbers counted rather than spelt out — "file
    /// 2" before "file 10" — and sizes by bytes; ties keep the plan's order.
    static func sorted(_ entries: [PlanEntry], by sort: WorkbenchSort?) -> [PlanEntry] {
        guard let sort else { return entries }
        let ordered = entries.enumerated().sorted { left, right in
            let order: ComparisonResult = switch sort.column {
            case .name:
                left.element.candidate.name.localizedStandardCompare(right.element.candidate.name)
            case .size:
                left.element.candidate.byteSize == right.element.candidate.byteSize
                    ? .orderedSame
                    : left.element.candidate.byteSize < right.element.candidate.byteSize
                        ? .orderedAscending : .orderedDescending
            }
            if order == .orderedSame { return left.offset < right.offset }
            return sort.isAscending ? order == .orderedAscending : order == .orderedDescending
        }
        return ordered.map(\.element)
    }

    /// The order after a column's heading is clicked: that column, ascending,
    /// or the other way round when it is already the column.
    static func clicking(_ column: Column, in current: WorkbenchSort?) -> WorkbenchSort {
        guard let current, current.column == column else {
            return WorkbenchSort(column: column, isAscending: true)
        }
        return WorkbenchSort(column: column, isAscending: !current.isAscending)
    }
}

/// A folder's four columns — tick, name, where it lands, size — laid out by
/// the same arithmetic for its headings and for every row, so they line up
/// whatever a cell holds: a cell with more to say than room is cut short
/// rather than pushing its row out of line.
///
/// The tick and the size are fixed; the name and where it lands share the
/// rest as the table that came before shared it, each with a floor.
struct WorkbenchColumnsLayout: Layout {
    static let spacing: CGFloat = 10
    static let tick: CGFloat = 22
    static let size: CGFloat = 64
    static let nameShare: CGFloat = 0.56
    static let nameFloor: CGFloat = 140
    static let landingFloor: CGFloat = 110

    /// Each column's width, in order, for a row this wide.
    static func widths(for total: CGFloat) -> [CGFloat] {
        let shared = max(0, total - tick - size - spacing * 3)
        let name = max(nameFloor, (shared * nameShare).rounded(.down))
        let landing = max(landingFloor, shared - name)
        return [tick, name, landing, size]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = Self.widths(for: proposal.width ?? Self.idealWidth)
        let height = zip(subviews, widths)
            .map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
            .max() ?? 0
        return CGSize(width: widths.reduce(0, +) + Self.spacing * 3, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, Self.widths(for: bounds.width)) {
            subview.place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width + Self.spacing
        }
    }

    /// The width a row asks for when nothing is offered: the table's.
    private static let idealWidth: CGFloat = tick + 220 + 170 + size + spacing * 3
}

/// A column's heading that sorts by it, with the arrow a table draws.
struct WorkbenchSortHeading: View {
    let title: String
    let column: WorkbenchSort.Column
    @Binding var sort: WorkbenchSort?

    var body: some View {
        let isSorting = sort?.column == column
        Button {
            sort = WorkbenchSort.clicking(column, in: sort)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if isSorting {
                    Image(systemName: sort?.isAscending == true ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(module: "Sort by \(title)"))
        .accessibilityValue(
            isSorting
                ? (sort?.isAscending == true ? Text(module: "Ascending") : Text(module: "Descending"))
                : Text(verbatim: "")
        )
    }
}

/// The moves of a tidy, in progress or done: the file, and where it is going
/// or went. One row a file, however many there are.
struct WorkbenchMovesList: View {
    /// The heading over the files: "Moving", or "Moved".
    let filesHeading: String
    /// The heading over where they go: "To", or "Now in".
    let placeHeading: String
    let moves: [WorkbenchMove]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(moves) { move in
                        HStack(spacing: 12) {
                            HStack(spacing: 6) {
                                WorkbenchFileIcon(candidate: move.candidate)
                                Text(move.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(move.nowIn)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        // One sentence to VoiceOver, as a table's row was read.
                        .accessibilityElement(children: .combine)
                        .lazyListRow(inset: 16)
                    }
                } header: {
                    HStack(spacing: 12) {
                        Text(filesHeading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(placeHeading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .lazyListSectionHeader(inset: 16)
                }
            }
            .padding(.bottom, 8)
        }
        .lazyListScroller()
        .accessibilityIdentifier("workbench.moves")
    }
}
