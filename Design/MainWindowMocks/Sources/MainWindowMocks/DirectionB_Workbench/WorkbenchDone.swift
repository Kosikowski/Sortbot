import SwiftUI

/// Workbench — Done. The sidebar becomes the receipt's table of contents —
/// every folder that received files, ticked, with its count — and the detail
/// is the receipt in full: the sentence, the two files that did not move and
/// why (first, never buried), then every move as a Table. Undo, Show in
/// Finder and New Tidy sit where Tidy sat a moment ago.
public struct WorkbenchDoneState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    private var moves: [MoveRecord] {
        let shots = "\(s.sorted)/\(s.screenshotsFolder)"
        let pl = s.language == .polish
        return [
            MoveRecord(name: pl ? "Zrzut ekranu 2026-09-22 o 10.15.44.png" : "Screenshot 2026-09-22 at 10.15.44.png", kind: .screenshot, to: "\(shots)/2026-09/2026-09-22 \(pl ? "Zrzut ekranu" : "Screenshot").png"),
            MoveRecord(name: pl ? "Zrzut ekranu 2026-09-19 o 17.02.09.png" : "Screenshot 2026-09-19 at 17.02.09.png", kind: .screenshot, to: "\(shots)/2026-09/2026-09-19 \(pl ? "Zrzut ekranu" : "Screenshot").png"),
            MoveRecord(name: "logo.png", kind: .image, to: "\(s.sorted)/\(s.pick("Images", "Obrazy"))/logo.png"),
            MoveRecord(name: "IMG_2231.HEIC", kind: .image, to: "\(s.sorted)/\(s.pick("Images", "Obrazy"))"),
            MoveRecord(name: "report.pdf", kind: .pdf, to: "\(s.sorted)/PDFs/report 2.pdf"),
            MoveRecord(name: "Apple Store receipt.pdf", kind: .pdf, to: "\(s.sorted)/PDFs"),
            MoveRecord(name: "Cover letter.pages", kind: .document, to: "\(s.sorted)/\(s.pick("Documents", "Dokumenty"))"),
            MoveRecord(name: "Photos backup.zip", kind: .archive, to: "\(s.sorted)/\(s.pick("Archives", "Archiwa"))"),
            MoveRecord(name: "Zoom.pkg", kind: .installer, to: "\(s.sorted)/\(s.pick("Installers", "Instalatory"))"),
            MoveRecord(name: "IMG_4401.HEIC", kind: .image, to: "\(s.sorted)/\(s.pick("Images", "Obrazy"))"),
            MoveRecord(name: "IMG_4402.HEIC", kind: .image, to: "\(s.sorted)/\(s.pick("Images", "Obrazy"))"),
            MoveRecord(name: "boarding-pass-KRK-LHR.pdf", kind: .pdf, to: "\(s.sorted)/PDFs"),
            MoveRecord(name: "notes.md", kind: .document, to: "\(s.sorted)/\(s.pick("Documents", "Dokumenty"))"),
            MoveRecord(name: "fonts.zip", kind: .archive, to: "\(s.sorted)/\(s.pick("Archives", "Archiwa"))"),
            MoveRecord(name: "Rectangle0.87.dmg", kind: .installer, to: "\(s.sorted)/\(s.pick("Installers", "Instalatory"))"),
        ]
    }

    public var body: some View {
        WorkbenchWindow(title: s.downloads, subtitle: s.receiptTitle) {
            WorkbenchProgressSidebar(
                folderName: s.downloads,
                folderDetail: s.pick("Tidied just now", "Uporządkowano przed chwilą"),
                sectionTitle: s.pick("Now in \(s.sorted)", "Teraz w \(s.sorted)"),
                rows: [
                    .init(symbol: "camera.viewfinder", title: s.screenshotsFolder, trailing: .done("16")),
                    .init(symbol: "photo", title: s.pick("Images", "Obrazy"), trailing: .done("47")),
                    .init(symbol: "doc.richtext", title: "PDFs", trailing: .done("25")),
                    .init(symbol: "doc.text", title: s.pick("Documents", "Dokumenty"), trailing: .done("16")),
                    .init(symbol: "archivebox", title: s.pick("Archives", "Archiwa"), trailing: .done("13")),
                    .init(symbol: "shippingbox", title: s.pick("Installers", "Instalatory"), trailing: .done("9")),
                ],
                secondSectionTitle: s.wontMoveSection,
                secondRows: [
                    .init(symbol: "exclamationmark.triangle", title: s.skipped, trailing: .warning("2")),
                ]
            )
        } detail: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Theme.mintMark)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.isTidy(s.downloads))
                            .font(.title2.weight(.semibold))
                        Text(s.sortedInto(SampleData.movedCount, 7, seconds: SampleData.seconds))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 6) {
                    Label(s.skippedFiles(2), systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .symbolRenderingMode(.multicolor)
                    ForEach(SampleData.receiptFailures(s)) { failure in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(failure.name)
                            Text(failure.reason).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .padding(.leading, 24)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.cautionWash))
                .padding(.horizontal, 16)

                Table(moves) {
                    TableColumn(s.pick("Moved (126)", "Przeniesione (126)")) { move in
                        HStack(spacing: 6) {
                            FileKindIcon(kind: move.kind)
                            Text(move.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    TableColumn(s.pick("Now in", "Teraz w")) { move in
                        Text(move.to)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .tableStyle(.inset)
            }
            .padding(.top, 4)
        } bar: {
            WorkbenchActionBar {
                Text(s.reversibleNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } actions: {
                Button {} label: { Label(s.undo, systemImage: "arrow.uturn.backward") }
                    .tidyButtonStyle(.secondary)
                    .keyboardShortcut("z", modifiers: .command)
                Button(s.showInFinder) {}
                    .tidyButtonStyle(.secondary)
                Button {} label: { Label(s.newTidy, systemImage: "wand.and.sparkles") }
                    .tidyButtonStyle(.primary)
            }
        }
    }
}

#Preview("Workbench — Done", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchDoneState()
}

#Preview("Workbench — Done (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchDoneState()
        .preferredColorScheme(.dark)
}

#Preview("Workbench — Done (Polish)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchDoneState()
        .polish()
}
