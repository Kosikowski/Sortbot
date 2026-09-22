import SwiftUI

/// Workbench — Undone. Back to the folder list, with Downloads selected and
/// saying what just happened to it; the detail confirms the restore and the
/// bar offers to redo it or start another.
public struct WorkbenchUndoneState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        WorkbenchWindow(title: s.downloads, subtitle: s.pick("Undone", "Cofnięte")) {
            WorkbenchRecentsSidebar(
                selected: s.downloads,
                selectedStatus: s.pick("Restored just now", "Przywrócono przed chwilą")
            )
        } detail: {
            VStack(spacing: 12) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(s.restored(SampleData.movedCount))
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                Text(s.backToHowItWas(s.downloads))
                    .foregroundStyle(.secondary)
                Text(s.foldersRemoved)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } bar: {
            WorkbenchActionBar {
                Text(s.pick("The undo is in History too.", "To cofnięcie jest też w Historii."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } actions: {
                Button {} label: { Label(s.redoTidy, systemImage: "arrow.uturn.forward") }
                    .tidyButtonStyle(.secondary)
                Button {} label: { Label(s.newTidy, systemImage: "wand.and.sparkles") }
                    .tidyButtonStyle(.primary)
            }
        }
    }
}

#Preview("Workbench — Undone", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchUndoneState()
}

#Preview("Workbench — Undone (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchUndoneState()
        .preferredColorScheme(.dark)
}
