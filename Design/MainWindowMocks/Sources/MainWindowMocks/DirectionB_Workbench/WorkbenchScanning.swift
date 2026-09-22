import SwiftUI

/// Workbench — Scanning. The sidebar builds itself as the folder is read —
/// each destination appears with its first file and counts up — while the
/// detail keeps one number large and says plainly that nothing is moving.
public struct WorkbenchScanningState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        WorkbenchWindow(title: s.downloads, subtitle: s.stillReading) {
            WorkbenchProgressSidebar(
                folderName: s.downloads,
                folderDetail: s.foundSoFar(97),
                topRow: (s.needsALook, "hand.raised", .moving("")),
                sectionTitle: s.sortingIntoCategories,
                rows: [
                    .init(symbol: "camera.viewfinder", title: s.screenshotsFolder, trailing: .count("16")),
                    .init(symbol: "photo", title: s.pick("Images", "Obrazy"), trailing: .count("34")),
                    .init(symbol: "doc.richtext", title: s.pick("PDFs", "Pliki PDF"), trailing: .count("19")),
                    .init(symbol: "doc.text", title: s.pick("Documents", "Dokumenty"), trailing: .count("11")),
                    .init(symbol: "archivebox", title: s.pick("Archives", "Archiwa"), trailing: .count("6")),
                    .init(symbol: "shippingbox", title: s.pick("Installers", "Instalatory"), trailing: .count("4")),
                    .init(symbol: "doc", title: "…", trailing: .placeholder),
                ]
            )
        } detail: {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.large)
                    .padding(.bottom, 6)
                Text("97")
                    .font(.system(size: 56, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(s.pick("items found so far", "elementy znalezione na razie"))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Label(s.readingNote, systemImage: "eye")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } bar: {
            WorkbenchActionBar {
                Text(s.reading(s.downloads))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } actions: {
                Button(s.cancel) {}
                    .tidyButtonStyle(.secondary)
                Button {} label: {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(s.tidy)
                    }
                }
                .tidyButtonStyle(.primary)
                .disabled(true)
            }
        }
    }
}

#Preview("Workbench — Scanning", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchScanningState()
}

#Preview("Workbench — Scanning (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchScanningState()
        .preferredColorScheme(.dark)
}
