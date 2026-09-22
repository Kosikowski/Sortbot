internal import SwiftUI

/// The Workbench frame: a sidebar beside a detail, with every state's actions
/// in a bar under the detail, so the forward action is always in one place.
///
/// In the app this is a real `NavigationSplitView`, whose sidebar macOS 26
/// floats as glass under the window's own title bar and toolbar. Offscreen
/// capture draws that sidebar blank, so the render stand-in is the same
/// sidebar, clipped to the floating panel's shape.
struct WorkbenchSplit<Sidebar: View, Detail: View, Bar: View>: View {
    @ViewBuilder var sidebar: Sidebar
    @ViewBuilder var detail: Detail
    @ViewBuilder var bar: Bar
    @Environment(\.isSnapshotRendering) private var isSnapshot

    static var sidebarWidth: CGFloat { 224 }

    var body: some View {
        if isSnapshot {
            HStack(spacing: 0) {
                sidebar
                    .safeAreaPadding(.top, 10)
                    .frame(width: Self.sidebarWidth)
                    .background(.background.secondary)
                    .clipShape(.rect(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                    }
                    .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
                    .padding(8)
                detailColumn
            }
            .tint(Theme.mint)
        } else {
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 200, ideal: Self.sidebarWidth, max: 320)
            } detail: {
                detailColumn
            }
            .tint(Theme.mint)
        }
    }

    private var detailColumn: some View {
        detail
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tidyBar(edge: .bottom, spacing: 0) { bar }
    }
}

/// The bar under the detail: a sentence on the left and the actions on the
/// right, as glass buttons.
struct WorkbenchActionBar<Leading: View, Actions: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            // The sentence is a courtesy: when a longer language leaves it no
            // room, it goes rather than squeezing into a column of one word.
            ViewThatFits(in: .horizontal) {
                leading
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(minWidth: 170, alignment: .leading)
                Color.clear.frame(width: 1, height: 1)
            }
            .layoutPriority(-1)
            Spacer(minLength: 8)
            // The buttons never wrap or truncate: the primary label is the
            // contract, so the sentence beside it gives way instead.
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) { actions }
                    .controlSize(.large)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .padding(.bottom, 14)
        .padding(.top, 6)
        .background {
            // A table scrolls under the bar without the scroll edge effect a
            // List gets, and its rows would run straight through the sentence.
            // The fade gives every state the same soft edge.
            LinearGradient(
                stops: [
                    .init(color: Theme.windowBackground.opacity(0), location: 0),
                    .init(color: Theme.windowBackground.opacity(0.94), location: 0.35),
                    .init(color: Theme.windowBackground, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .padding(.top, -16)
            .allowsHitTesting(false)
        }
    }
}

extension WorkbenchActionBar where Leading == EmptyView {
    init(@ViewBuilder actions: () -> Actions) {
        self.init(leading: { EmptyView() }, actions: actions)
    }
}

/// The disabled forward button of a state that is still working.
struct WorkbenchBusyButton: View {
    let title: String

    var body: some View {
        Button {} label: {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(title)
            }
        }
        .tidyButtonStyle(.primary)
        .disabled(true)
    }
}

/// The sidebar's first row once a folder is open: which folder, and one fact
/// about where it has got to.
struct WorkbenchFolderHeader: View {
    let name: String
    let detail: String
    var symbol = "folder"

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A sidebar row's trailing count, drawn the way a macOS sidebar badge is.
/// Emphasised in the caution colour where the count is of things to check;
/// the row's own words say so too, so the colour is never the only signal.
struct WorkbenchSidebarCount: View {
    let text: String
    var isEmphasised = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(isEmphasised ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .background {
                Capsule().fill(
                    isEmphasised
                        ? AnyShapeStyle(Theme.caution)
                        : AnyShapeStyle(.quaternary.opacity(0.6))
                )
            }
    }
}

/// A sidebar row: the folder's symbol and name, then whatever the state has to
/// say about it on the right.
struct WorkbenchSidebarRow<Trailing: View>: View {
    let title: String
    let symbol: String
    var isDimmed = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Label(title, systemImage: symbol)
                .foregroundStyle(isDimmed ? .secondary : .primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

/// The detail's own heading. The window's title names the folder; this names
/// the part of it the detail is showing.
struct WorkbenchDetailHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            accessory
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }
}

extension WorkbenchDetailHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}
