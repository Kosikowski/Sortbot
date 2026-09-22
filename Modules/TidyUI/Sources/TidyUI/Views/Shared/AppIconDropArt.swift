internal import AppKit
internal import SwiftUI

/// The drop card's picture: the app icon, which lifts and gains a mint plus
/// while a folder is held over the window.
struct AppIconDropArt: View {
    let isTargeted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A copy of the app target's icon, because outside the app — in previews
    /// and `RenderWindowTests` — the application icon is a generic one.
    @MainActor private static let icon: NSImage =
        Bundle.module.image(forResource: "AppIconArt") ?? NSApplication.shared.applicationIconImage

    var body: some View {
        Image(nsImage: Self.icon)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .overlay(alignment: .bottomTrailing) {
                if isTargeted {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Theme.mintMark)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .scaleEffect(isTargeted && !reduceMotion ? 1.06 : 1)
            .frame(width: 104, height: 104)
            .accessibilityHidden(true)
    }
}
