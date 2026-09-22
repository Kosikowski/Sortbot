import SwiftUI

/// A stand-in for the real window's title bar, so a preview shows the whole
/// window: traffic lights, the navigation title and subtitle, and the trailing
/// toolbar pod. The real window gets all of this from `.navigationTitle`,
/// `.navigationSubtitle` and `.toolbar`; the canvas and the renderer draw
/// neither for a bare view, hence the stand-in.
struct MockWindow<Content: View, Toolbar: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var toolbar: Toolbar

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tidyBar(edge: .top, spacing: 0) {
                TitleBar(title: title, subtitle: subtitle) { toolbar }
            }
            .background(Theme.windowBackground)
            .tint(Theme.mint)
    }
}

extension MockWindow where Toolbar == StandardToolbar {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
        self.toolbar = StandardToolbar()
    }
}

/// History and Settings, grouped on one glass pod as the spec asks.
struct StandardToolbar: View {
    @Environment(\.mockStrings) private var s

    var body: some View {
        ToolbarPod {
            ToolbarIcon(symbol: "clock.arrow.circlepath", label: s.history)
            ToolbarIcon(symbol: "gearshape", label: s.settings)
        }
    }
}

struct TitleBar<Toolbar: View>: View {
    var title: String
    var subtitle: String?
    var leadingInset: CGFloat = 0
    var showsTrafficLights = true
    @ViewBuilder var toolbar: Toolbar

    var body: some View {
        HStack(spacing: 0) {
            if showsTrafficLights {
                TrafficLights()
                    .padding(.trailing, 22)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            toolbar
        }
        .padding(.leading, showsTrafficLights ? 20 : 16)
        .padding(.leading, leadingInset)
        .padding(.trailing, 10)
        .frame(height: 52)
    }
}

struct TrafficLights: View {
    var body: some View {
        HStack(spacing: 8) {
            light(0xFF5F57)
            light(0xFEBC2E)
            light(0x28C840)
        }
        .accessibilityHidden(true)
    }

    private func light(_ hex: UInt32) -> some View {
        Circle()
            .fill(Color(nsColor: NSColor(hex: hex)))
            .overlay { Circle().stroke(.black.opacity(0.12), lineWidth: 0.5) }
            .frame(width: 12, height: 12)
    }
}

/// Toolbar items sharing one glass capsule, the macOS 26 default for
/// adjacent items.
struct ToolbarPod<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 0) { content }
                .padding(.horizontal, 4)
                .frame(height: 34)
                .tidyGlass(in: Capsule())
        }
    }
}

/// An icon-only toolbar button. Icon-only, so it carries its label for
/// VoiceOver and its help tag for the pointer.
struct ToolbarIcon: View {
    let symbol: String
    let label: String
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 15, weight: .regular))
                .frame(width: 32, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .help(label)
    }
}
