import SwiftUI

/// Ledger — Undone. The receipt, reversed: the same place on screen, the
/// check replaced by the undo mark in the quiet colour, the count of what was
/// put back, and the one thing a person wonders next — whether the folders
/// the tidy made are still lying about.
public struct LedgerUndoneState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        MockWindow(title: s.downloads, subtitle: s.pick("Undone", "Cofnięte")) {
            VStack(spacing: 14) {
                Spacer(minLength: 0)
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text(s.restored(SampleData.movedCount))
                        .font(.title.weight(.semibold))
                        .monospacedDigit()
                    Text(s.backToHowItWas(s.downloads))
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Text(s.foldersRemoved)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                .accessibilityElement(children: .combine)

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {} label: { Label(s.redoTidy, systemImage: "arrow.uturn.forward") }
                            .tidyButtonStyle(.secondary)
                        Button {} label: { Label(s.newTidy, systemImage: "wand.and.sparkles") }
                            .tidyButtonStyle(.primary)
                    }
                    .controlSize(.large)
                }
                .padding(.top, 6)
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .padding(20)
        }
    }
}

#Preview("Ledger — Undone", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerUndoneState()
}

#Preview("Ledger — Undone (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerUndoneState()
        .preferredColorScheme(.dark)
}
