import SwiftUI

/// Before & After — Drop. The layout teaches the app before anything is in
/// it: the "Now" slot on the left is the drop target, and on the right a
/// faint tree of the folders a tidy makes waits to be filled. No onboarding;
/// the empty window is the explanation.
public struct BeforeAfterDropState: View {
    public init() {}
    public var body: some View {
        BeforeAfterDropView(isTargeted: false)
    }
}

/// Shared by Drop, Drop-targeted and Failure.
struct BeforeAfterDropView: View {
    let isTargeted: Bool
    var failure: RefusedFolderCard? = nil
    @Environment(\.mockStrings) private var s
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MockWindow(title: s.appName) {
            VStack(alignment: .leading, spacing: 14) {
                BeforeAfterPanes {
                    VStack(alignment: .leading, spacing: 10) {
                        PaneHeader(title: s.pick("Now", "Teraz"), detail: s.pick("A folder as it is", "Folder taki, jaki jest"))
                        dropZone
                    }
                } after: {
                    VStack(alignment: .leading, spacing: 10) {
                        PaneHeader(title: s.pick("After", "Potem"), detail: s.pick("The same files, in folders", "Te same pliki, w folderach"))
                        GhostTree(
                            note: s.pick(
                                "Tidy Folders sorts a folder into subfolders like these, and shows you every file before anything moves.",
                                "Tidy Folders porządkuje folder w podfoldery takie jak te i pokazuje każdy plik, zanim cokolwiek się przeniesie."
                            ),
                            dimmed: !isTargeted,
                            fills: true
                        )
                    }
                }
                .frame(height: 332)

                VStack(alignment: .leading, spacing: 8) {
                    Text(failure == nil ? s.recent : s.tryOneOfThese)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(SampleData.recents(s)) { RecentFolderChip(folder: $0) }
                    }
                }
                .padding(.horizontal, 16)
                .opacity(isTargeted ? 0.35 : 1)

                Spacer(minLength: 0)
                Label(s.privacyLine, systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
    }

    private var dropZone: some View {
        VStack(spacing: 12) {
            if let failure {
                failure
            } else {
                DropStillLife(isTargeted: isTargeted)
                VStack(spacing: 4) {
                    Text(isTargeted ? s.dropReleaseTitle : s.dropTitle)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text(isTargeted ? s.dropReleaseSubtitle : s.pick("Nothing moves until you approve it.", "Nic się nie przeniesie, dopóki tego nie zatwierdzisz."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(s.chooseFolder) {}
                    .tidyButtonStyle(.secondary)
                    .opacity(isTargeted ? 0 : 1)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isTargeted ? AnyShapeStyle(Theme.mintWash) : AnyShapeStyle(.quaternary.opacity(0.3)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    isTargeted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary),
                    style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.25, dash: isTargeted ? [] : [6, 5])
                )
        }
        .scaleEffect(isTargeted && !reduceMotion ? 1.01 : 1)
    }
}

#Preview("Before & After — Drop", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterDropState()
}

#Preview("Before & After — Drop (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterDropState()
        .preferredColorScheme(.dark)
}
