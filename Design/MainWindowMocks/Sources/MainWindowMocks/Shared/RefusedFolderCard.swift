import SwiftUI

/// A refused folder, said where the content would be: what happened, why,
/// that nothing changed, and the way on. Never an alert.
struct RefusedFolderCard: View {
    var showsButton = true
    @Environment(\.mockStrings) private var s

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "xmark.octagon")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(s.cantTidyHome)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(s.cantTidyHomeWhy)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .fixedSize(horizontal: false, vertical: true)
                Text(s.nothingChanged)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
            if showsButton {
                Button(s.chooseAnotherFolder) {}
                    .tidyButtonStyle(.secondary)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
    }
}
