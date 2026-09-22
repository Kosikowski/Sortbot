import SwiftUI

// Direction B — Workbench.
//
// A split view. The sidebar is the plan's table of contents — every
// destination folder with its count, plus "Needs a look", the short list of
// files where the app made a choice on the user's behalf. The detail is a
// Table of the selected folder's files, or that review queue. The action bar
// sits under the detail in every state, so the eye never hunts for actions.

/// The Workbench window: a floating sidebar and a detail with its own title
/// bar and a bottom action bar.
///
/// In the canvas this is a real `NavigationSplitView`, whose sidebar macOS 26
/// floats as glass. Offscreen capture draws that sidebar blank, so the render
/// stand-in is the same List, clipped to the floating panel's shape.
struct WorkbenchWindow<Sidebar: View, Detail: View, Bar: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var sidebar: Sidebar
    @ViewBuilder var detail: Detail
    @ViewBuilder var bar: Bar
    @Environment(\.isSnapshotRendering) private var isSnapshot

    static var sidebarWidth: CGFloat { 224 }

    var body: some View {
        Group {
            if isSnapshot {
                HStack(spacing: 0) {
                    sidebar
                        .safeAreaPadding(.top, 44)
                        .frame(width: Self.sidebarWidth)
                        .clipShape(.rect(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                        }
                        .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
                        .padding(8)
                    detailColumn
                }
            } else {
                NavigationSplitView(columnVisibility: .constant(.all)) {
                    sidebar
                        .navigationSplitViewColumnWidth(Self.sidebarWidth)
                } detail: {
                    detailColumn
                }
            }
        }
        .overlay(alignment: .topLeading) {
            TrafficLights().padding(.leading, 22).padding(.top, 22)
        }
        .background(Theme.windowBackground)
        .tint(Theme.mint)
    }

    private var detailColumn: some View {
        detail
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tidyBar(edge: .top, spacing: 0) {
                TitleBar(title: title, subtitle: subtitle, showsTrafficLights: false) {
                    StandardToolbar()
                }
            }
            .tidyBar(edge: .bottom, spacing: 0) {
                bar
            }
    }
}

/// The bar under the detail: a sentence on the left, sitting on the scroll
/// edge, and the actions on the right as glass buttons. Every Workbench state
/// puts its actions here, so the eye never has to hunt for them.
struct WorkbenchActionBar<Leading: View, Actions: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            // The sentence is a courtesy: when a longer language leaves it no
            // room, it goes rather than squeezing into a column.
            ViewThatFits(in: .horizontal) {
                leading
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
        .padding(.top, 4)
    }
}

/// The sidebar's first row in every state that has a folder: which folder,
/// how big, and a way back out.
struct WorkbenchFolderHeader: View {
    let name: String
    let detail: String
    var symbol = "arrow.down.circle"
    @Environment(\.mockStrings) private var s

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// A sidebar row's trailing count, drawn the way a macOS sidebar badge is.
struct SidebarCount: View {
    let text: String
    var emphasised = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(emphasised ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .background {
                Capsule().fill(emphasised ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(.quaternary.opacity(0.6)))
            }
    }
}
