internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// How much of a tidy an undo put back, as a word or two for a place with
/// room for no more: beside the folder in a sidebar, under a pane's title.
///
/// Never "Undone" for an undo that left files where the tidy put them, which
/// is what every such place said.
enum UndoStatus {
    static func word(for receipt: UndoReceipt) -> String {
        switch receipt.state {
        case .fullyUndone: localised("Undone")
        case .partiallyUndone: localised("Partly undone")
        case .notUndone: localised("Not undone")
        }
    }
}

/// What an undo could not put back, beneath its headline, in every layout.
///
/// Shown only when there is something to say. A full undo needs no list, and
/// a partial one names the first few files and why each stayed — for a file
/// the Trash still holds, that reason is where to find it.
struct UndoAccount: View {
    let receipt: UndoReceipt
    var alignment: HorizontalAlignment = .center

    var body: some View {
        let lines = UndoWording.isComplete(receipt) ? [] : UndoWording.failureLines(receipt)
        let note = UndoWording.unrecordedNote(receipt)
        if !lines.isEmpty || note != nil {
            VStack(alignment: alignment, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                if let note {
                    Text(verbatim: note)
                        .padding(.top, lines.isEmpty ? 0 : 4)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(alignment == .leading ? .leading : .center)
            .frame(maxWidth: 480)
            .accessibilityElement(children: .combine)
        }
    }
}
