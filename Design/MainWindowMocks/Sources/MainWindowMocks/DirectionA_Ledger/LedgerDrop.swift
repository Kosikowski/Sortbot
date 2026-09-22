import SwiftUI

/// Ledger — Drop. The empty state is the hero, but a composed one: a small
/// still life of the app icon's idea (a folder, with a photo, a page and a
/// sound file waiting above it) in monochrome, the promise in words, one
/// button, and the folders already granted.
public struct LedgerDropState: View {
    public init() {}
    public var body: some View {
        LedgerDropView(isTargeted: false)
    }
}

/// Shared by Drop, Drop-targeted and Failure: a failure keeps the drop target
/// live and the recent folders in reach, so a refusal is never a dead end.
struct LedgerDropView: View {
    let isTargeted: Bool
    var failure: RefusedFolderCard? = nil
    @Environment(\.mockStrings) private var s
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MockWindow(title: s.appName) {
            VStack(spacing: 18) {
                dropCard
                recents
                Label(s.privacyLine, systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .containerShape(.rect(cornerRadius: 26))
    }

    private var dropCard: some View {
        VStack(spacing: 14) {
            if let failure {
                failure
            } else {
                DropStillLife(isTargeted: isTargeted)
                    .padding(.bottom, 4)
                VStack(spacing: 6) {
                    Text(isTargeted ? s.dropReleaseTitle : s.dropTitle)
                        .font(.title.weight(.semibold))
                    Text(isTargeted ? s.dropReleaseSubtitle : s.dropSubtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(s.chooseFolder) {}
                    .tidyButtonStyle(.secondary)
                    .controlSize(.large)
                    .padding(.top, 4)
                    .opacity(isTargeted ? 0 : 1)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(14)))
                .fill(isTargeted ? AnyShapeStyle(Theme.mintWash) : AnyShapeStyle(.clear))
        }
        .overlay {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(14)))
                .stroke(
                    isTargeted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary),
                    style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.25, dash: isTargeted ? [] : [6, 5])
                )
        }
        .scaleEffect(isTargeted && !reduceMotion ? 1.01 : 1)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0.2), value: isTargeted)
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(failure == nil ? s.recent : s.tryOneOfThese)
                .font(.callout)
                .foregroundStyle(.secondary)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(SampleData.recents(s)) { folder in
                    RecentFolderChip(folder: folder)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isTargeted ? 0.35 : 1)
    }
}

/// The hero: three sheets above a folder, the icon's idea drawn in SF Symbols.
/// On drag-over the sheets drop toward the folder and it opens to receive them.
struct DropStillLife: View {
    let isTargeted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: -6) {
                sheet("photo", angle: -12)
                sheet("doc.text", angle: 0)
                    .offset(y: -8)
                sheet("waveform", angle: 12)
            }
            .offset(y: isTargeted && !reduceMotion ? -26 : -40)

            Image(systemName: isTargeted ? "folder.fill.badge.plus" : "folder.fill")
                .font(.system(size: 64, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isTargeted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 140, height: 104)
        .accessibilityHidden(true)
    }

    private func sheet(_ symbol: String, angle: Double) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Theme.contentBackground)
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(.tertiary, lineWidth: 1)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 30, height: 38)
            .rotationEffect(.degrees(angle), anchor: .bottom)
    }
}

#Preview("Ledger — Drop", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerDropState()
}

#Preview("Ledger — Drop (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerDropState()
        .preferredColorScheme(.dark)
}
