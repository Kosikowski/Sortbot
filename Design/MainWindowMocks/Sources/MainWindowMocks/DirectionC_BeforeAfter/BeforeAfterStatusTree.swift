import SwiftUI

/// The After tree while something is happening to it, or once it has: the
/// same blue folders in the same order, each with a status in place of its
/// checkbox. The left pane's tiles and these rows change together.
struct AfterStatusTree: View {
    enum Status {
        case counting(Int)
        case done(Int)
        case moving(Int, of: Int)
        case waiting(Int)
        case placeholder
    }

    struct Row: Identifiable {
        var id: String { title }
        let title: String
        var depth = 0
        let status: Status
    }

    let rows: [Row]
    var footer: [(symbol: String, title: String, detail: String)] = []
    @Environment(\.mockStrings) private var s

    var body: some View {
        List {
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    statusMark(row.status)
                        .frame(width: 18)
                    if case .placeholder = row.status {
                        Label("Placeholder folder", systemImage: "folder.fill")
                            .redacted(reason: .placeholder)
                    } else {
                        BlueFolder(isGhost: isWaiting(row.status))
                        Text(row.title)
                            .fontWeight(row.depth == 0 ? .semibold : .regular)
                            .foregroundStyle(isWaiting(row.status) ? .secondary : .primary)
                        Spacer(minLength: 8)
                        Text(countText(row.status))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(.leading, CGFloat(row.depth) * 22)
                .padding(.vertical, 2)
                .listRowSeparator(.hidden)
            }
            if !footer.isEmpty {
                ForEach(footer, id: \.title) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: item.symbol)
                            .foregroundStyle(Theme.caution)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                            Text(item.detail)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
    }

    private func isWaiting(_ status: Status) -> Bool {
        if case .waiting = status { return true }
        return false
    }

    private func countText(_ status: Status) -> String {
        switch status {
        case let .counting(n), let .done(n), let .waiting(n): "\(n)"
        case let .moving(n, total): s.ofTotal(n, total)
        case .placeholder: ""
        }
    }

    @ViewBuilder
    private func statusMark(_ status: Status) -> some View {
        switch status {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.mintMark)
                .accessibilityLabel(s.done)
        case .moving:
            ProgressView().controlSize(.small)
        case .waiting:
            Image(systemName: "circle.dashed")
                .foregroundStyle(.tertiary)
                .accessibilityLabel(s.waiting)
        case .counting, .placeholder:
            Color.clear
        }
    }
}
