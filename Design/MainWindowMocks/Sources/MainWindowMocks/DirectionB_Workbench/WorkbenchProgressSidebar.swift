import SwiftUI

/// The plan sidebar while something is under way (reading, moving) or once
/// it is done: the same rows in the same places, with a status mark in place
/// of the checkbox-driven count. Keeping the rows where they were is what lets
/// the eye follow a folder from plan to receipt.
struct WorkbenchProgressSidebar: View {
    struct Row: Identifiable {
        var id: String { title }
        let symbol: String
        let title: String
        let trailing: Trailing
    }

    enum Trailing {
        case count(String)
        case done(String)
        case moving(String)
        case waiting(String)
        case placeholder
        case warning(String)
    }

    let folderName: String
    let folderDetail: String
    var topRow: (title: String, symbol: String, trailing: Trailing)? = nil
    var sectionTitle: String
    let rows: [Row]
    var secondSectionTitle: String? = nil
    var secondRows: [Row] = []
    @Environment(\.mockStrings) private var s

    var body: some View {
        List {
            WorkbenchFolderHeader(name: folderName, detail: folderDetail)
            if let topRow {
                row(Row(symbol: topRow.symbol, title: topRow.title, trailing: topRow.trailing))
            }
            Section(sectionTitle) {
                ForEach(rows) { row($0) }
            }
            if let secondSectionTitle, !secondRows.isEmpty {
                Section(secondSectionTitle) {
                    ForEach(secondRows) { row($0) }
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func row(_ row: Row) -> some View {
        switch row.trailing {
        case .placeholder:
            Label("Placeholder", systemImage: "doc")
                .redacted(reason: .placeholder)
        default:
            HStack {
                Label(row.title, systemImage: row.symbol)
                    .foregroundStyle(isWaiting(row.trailing) ? .secondary : .primary)
                Spacer()
                trailing(row.trailing)
            }
        }
    }

    private func isWaiting(_ trailing: Trailing) -> Bool {
        if case .waiting = trailing { return true }
        return false
    }

    @ViewBuilder
    private func trailing(_ trailing: Trailing) -> some View {
        switch trailing {
        case let .count(text):
            SidebarCount(text: text)
        case let .done(text):
            HStack(spacing: 4) {
                Text(text).monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.mintMark)
            }
            .font(.callout)
            .accessibilityElement(children: .combine)
        case let .moving(text):
            HStack(spacing: 6) {
                Text(text).monospacedDigit().foregroundStyle(.secondary)
                ProgressView().controlSize(.mini)
            }
            .font(.callout)
        case let .waiting(text):
            HStack(spacing: 4) {
                Text(text).monospacedDigit().foregroundStyle(.tertiary)
                Image(systemName: "circle.dashed").foregroundStyle(.tertiary)
            }
            .font(.callout)
        case let .warning(text):
            SidebarCount(text: text, emphasised: true)
        case .placeholder:
            EmptyView()
        }
    }
}
