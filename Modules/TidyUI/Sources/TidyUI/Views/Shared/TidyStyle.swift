internal import SwiftUI

extension EnvironmentValues {
    /// Set only by the render tests. Offscreen capture draws Liquid Glass and
    /// glass buttons as nothing at all, and native controls in their inactive
    /// grey, so the PNGs could not show hierarchy. With this on, the few glass
    /// pieces swap to a close flat approximation. The app and the Xcode canvas
    /// never set it and always use the real APIs.
    @Entry var isSnapshotRendering = false
}

enum TidyButtonRole {
    /// `.glassProminent`, tinted deep mint: the single forward action.
    case primary
    /// `.glass`: everything else.
    case secondary
}

extension View {
    /// `.buttonStyle(.glass)` or `.glassProminent`, or their render stand-in.
    func tidyButtonStyle(_ role: TidyButtonRole) -> some View {
        modifier(TidyButtonStyleModifier(role: role))
    }

    /// A custom floating glass surface (the action bar, toolbar pods), or its
    /// render stand-in. Only for the navigation layer, never for content.
    func tidyGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(TidyGlassModifier(shape: shape, interactive: interactive))
    }

    /// A native checkbox, or a render stand-in that draws its active state.
    func tidyCheckbox() -> some View {
        modifier(TidyCheckboxModifier())
    }
}

private struct TidyButtonStyleModifier: ViewModifier {
    let role: TidyButtonRole
    @Environment(\.isSnapshotRendering) private var isSnapshot

    func body(content: Content) -> some View {
        if isSnapshot {
            content.buttonStyle(ApproximateGlassButtonStyle(role: role))
        } else {
            switch role {
            case .primary:
                content
                    .buttonStyle(.glassProminent)
                    .tint(Theme.mintFill)
            case .secondary:
                content.buttonStyle(.glass)
            }
        }
    }
}

private struct TidyGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.isSnapshotRendering) private var isSnapshot

    func body(content: Content) -> some View {
        if isSnapshot {
            content.background { ApproximateGlass(shape: shape) }
        } else {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        }
    }
}

private struct TidyCheckboxModifier: ViewModifier {
    @Environment(\.isSnapshotRendering) private var isSnapshot

    func body(content: Content) -> some View {
        if isSnapshot {
            content.toggleStyle(ApproximateCheckboxStyle())
        } else {
            content.toggleStyle(.checkbox)
        }
    }
}

// MARK: - Render stand-ins

/// Regular glass, flattened: a pale lens with a hairline rim and a soft shadow.
struct ApproximateGlass<S: Shape>: View {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        shape
            .fill(isDark ? Color(white: 0.24).opacity(0.92) : Color.white.opacity(0.9))
            .overlay {
                shape.stroke(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(isDark ? 0.45 : 0.12), radius: 10, y: 3)
    }
}

private struct ApproximateGlassButtonStyle: ButtonStyle {
    let role: TidyButtonRole
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isLarge = controlSize == .large || controlSize == .extraLarge
        let label = configuration.label
            .font(isLarge ? .body.weight(.medium) : .body)
            .padding(.horizontal, isLarge ? 18 : 14)
            .frame(minHeight: isLarge ? 36 : 28)

        switch role {
        case .primary:
            label
                .foregroundStyle(.white)
                .background(Capsule().fill(isEnabled ? Theme.mintFill : Color.gray.opacity(0.45)))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        case .secondary:
            label
                .foregroundStyle(isEnabled ? .primary : .tertiary)
                .background(ApproximateGlass(shape: Capsule()))
        }
    }
}

/// The active-window checkbox: a small rounded square, filled mint when on or
/// mixed.
private struct ApproximateCheckboxStyle: ToggleStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.labelsVisibility) private var labelsVisibility

    func makeBody(configuration: Configuration) -> some View {
        let isFilled = configuration.isOn || configuration.isMixed
        HStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(isFilled ? AnyShapeStyle(Theme.mint) : AnyShapeStyle(colorScheme == .dark ? Color.white.opacity(0.1) : Color.white))
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .stroke(isFilled ? Color.clear : Color.primary.opacity(0.28), lineWidth: 0.75)
                if configuration.isMixed {
                    Image(systemName: "minus")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                } else if configuration.isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 14, height: 14)
            if labelsVisibility != .hidden {
                configuration.label
            }
        }
        // Heard as the checkbox it stands for, named by its label even when
        // the label is hidden, as a real one is: drawn as shapes alone, a
        // box whose label was hidden had no name to be found or pressed by.
        // The real style on the stand-in's stand-in, so it cannot come back
        // here. A mixed box is heard as off: these draw only the render
        // tests' windows, never the app's.
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
        }
    }
}

extension Animation {
    /// The fold's animation — a chevron turning, rows sliding in — or none,
    /// when the person has asked their Mac for less motion: the change then
    /// happens at once, which is what Reduce Motion is for.
    static func fold(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .snappy(duration: 0.2)
    }

    /// A state's look easing into another — a highlight, a target lit up:
    /// a short fade when motion is reduced, since a fade does not move.
    static func change(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : animation
    }
}

/// A file's size the way the Finder writes it, in every layout.
///
/// One format style for every row. The classic preview and the Workbench
/// each made a ByteCountFormatter for every row, every time it was drawn —
/// which every tick of a checkbox is.
enum FileSizeText {
    private static let style = ByteCountFormatStyle(style: .file)

    static func string(_ bytes: Int64) -> String {
        style.format(bytes)
    }
}

/// Content as tall as it is, up to `maxHeight`, and scrolling past that.
///
/// For a list whose length is the user's — the files a tidy could not move —
/// above something that has to keep its room: unbounded, 150 of them pushed
/// the Workbench's table of moves off the bottom of the window.
struct BoundedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        // As tall as the content, up to the height allowed, and scrolling past
        // it — worked out in the one layout pass. A frame with only a maximum
        // took the whole of that height whenever the screen had room to
        // spare, and drew two lines of failures in the middle of an empty box.
        CappedHeightLayout(maxHeight: maxHeight) {
            ScrollView {
                content
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// Its one child as tall as the child would like to be, and no taller than
/// `maxHeight`; as wide as it is offered.
private struct CappedHeightLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        // Asked with no height, a scroll view says how tall its content is.
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    /// `.safeAreaBar`, which insets scrolling content and extends the scroll
    /// edge effect under the bar. Offscreen capture draws that effect as a
    /// black slab over any List, so the render stand-in is a plain
    /// `.safeAreaInset` with the same layout.
    func tidyBar<Bar: View>(edge: VerticalEdge, spacing: CGFloat? = nil, @ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(TidyBarModifier(edge: edge, spacing: spacing, bar: bar()))
    }
}

private struct TidyBarModifier<Bar: View>: ViewModifier {
    let edge: VerticalEdge
    let spacing: CGFloat?
    let bar: Bar
    @Environment(\.isSnapshotRendering) private var isSnapshot

    func body(content: Content) -> some View {
        if isSnapshot {
            // A flat fade stands in for the soft scroll edge effect.
            content.safeAreaInset(edge: edge, spacing: spacing ?? 0) {
                bar.frame(maxWidth: .infinity).background {
                    LinearGradient(
                        stops: [
                            .init(color: Theme.windowBackground.opacity(0), location: 0),
                            .init(color: Theme.windowBackground.opacity(0.96), location: 0.32),
                            .init(color: Theme.windowBackground, location: 1),
                        ],
                        startPoint: edge == .bottom ? .top : .bottom,
                        endPoint: edge == .bottom ? .bottom : .top
                    )
                    .padding(edge == .bottom ? .top : .bottom, -18)
                }
            }
        } else {
            content.safeAreaBar(edge: edge, spacing: spacing) { bar }
        }
    }
}
