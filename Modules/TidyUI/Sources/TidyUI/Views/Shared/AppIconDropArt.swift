internal import AppKit
internal import CoreImage
internal import CoreImage.CIFilterBuiltins
internal import SwiftUI

/// The drop card's picture: the app icon in grey, quiet like the rest of the
/// empty window, which takes its colour, lifts and gains a mint plus while a
/// folder is held over the window.
struct AppIconDropArt: View {
    let isTargeted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A copy of the app target's icon, because outside the app — in previews
    /// and `RenderWindowTests` — the application icon is a generic one.
    @MainActor private static let icon: NSImage =
        Bundle.module.image(forResource: "AppIconArt") ?? NSApplication.shared.applicationIconImage

    /// Made once rather than filtered live, so window renders show it too.
    @MainActor private static let greyIcon: NSImage = icon.greyscaled() ?? icon

    var body: some View {
        ZStack {
            picture(Self.icon)
            picture(Self.greyIcon)
                .opacity(isTargeted ? 0 : 1)
        }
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

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
    }
}

private extension NSImage {
    /// The same picture with its colour taken out and its transparency kept.
    func greyscaled() -> NSImage? {
        guard let source = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let filter = CIFilter.colorControls()
        filter.inputImage = CIImage(cgImage: source)
        filter.saturation = 0
        guard let output = filter.outputImage,
              let grey = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return NSImage(cgImage: grey, size: size)
    }
}
