import SwiftUI

/// Workbench — Tidying. Each sidebar row ticks off as its folder fills; the
/// detail is a live log of the last moves, newest first — the journal being
/// written, which is exactly what makes the tidy undoable.
public struct WorkbenchTidyingState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    private var log: [MoveRecord] {
        let pdfs = "\(s.sorted)/PDFs"
        let images = "\(s.sorted)/\(s.pick("Images", "Obrazy"))"
        return [
            MoveRecord(name: "bank-statement-09.pdf", kind: .pdf, to: pdfs),
            MoveRecord(name: "bank-statement-08.pdf", kind: .pdf, to: pdfs),
            MoveRecord(name: "menu.pdf", kind: .pdf, to: pdfs),
            MoveRecord(name: "lease-agreement-signed.pdf", kind: .pdf, to: pdfs),
            MoveRecord(name: "Swift Concurrency.pdf", kind: .pdf, to: pdfs),
            MoveRecord(name: "Invoice 2026-0932.pdf", kind: .pdf, to: pdfs),
            MoveRecord(name: "Apple Store receipt.pdf", kind: .pdf, to: pdfs),
            MoveRecord(name: "report.pdf", kind: .pdf, to: "\(pdfs)/report 2.pdf"),
            MoveRecord(name: "family.jpg", kind: .image, to: images),
            MoveRecord(name: "sunset.HEIC", kind: .image, to: images),
            MoveRecord(name: "moodboard.jpg", kind: .image, to: images),
        ]
    }

    public var body: some View {
        WorkbenchWindow(title: s.tidying(s.downloads), subtitle: s.movedOf(73, 128)) {
            WorkbenchProgressSidebar(
                folderName: s.downloads,
                folderDetail: s.movedOf(73, 128),
                sectionTitle: s.willMoveSection,
                rows: [
                    .init(symbol: "camera.viewfinder", title: s.screenshotsFolder, trailing: .done("16")),
                    .init(symbol: "photo", title: s.pick("Images", "Obrazy"), trailing: .done("47")),
                    .init(symbol: "doc.richtext", title: s.pick("PDFs", "Pliki PDF"), trailing: .moving(s.ofTotal(10, 25))),
                    .init(symbol: "doc.text", title: s.pick("Documents", "Dokumenty"), trailing: .waiting("16")),
                    .init(symbol: "archivebox", title: s.pick("Archives", "Archiwa"), trailing: .waiting("14")),
                    .init(symbol: "shippingbox", title: s.pick("Installers", "Instalatory"), trailing: .waiting("10")),
                ]
            )
        } detail: {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    CountSentence(parts: s.tidyingParts(73, of: 128))
                    ProgressView(value: 73, total: 128)
                        .tint(Theme.mint)
                        .accessibilityLabel(s.movedOf(73, 128))
                    HStack(spacing: 6) {
                        Text(s.nowMoving)
                            .foregroundStyle(.tertiary)
                        FileKindIcon(kind: .pdf)
                        Text(verbatim: "boarding-pass-KRK-LHR.pdf")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                .padding(.horizontal, 20)

                Table(log) {
                    TableColumn(s.pick("Just moved", "Właśnie przeniesione")) { entry in
                        HStack(spacing: 6) {
                            FileKindIcon(kind: entry.kind)
                            Text(entry.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    TableColumn(s.pick("Now in", "Teraz w")) { entry in
                        Text(entry.to)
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
                Label(s.tidyingNote, systemImage: "list.bullet.clipboard")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } actions: {
                Button {} label: {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(s.pick("Tidying…", "Porządkowanie…"))
                    }
                }
                .tidyButtonStyle(.primary)
                .disabled(true)
            }
        }
    }
}

#Preview("Workbench — Tidying", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchTidyingState()
}

#Preview("Workbench — Tidying (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchTidyingState()
        .preferredColorScheme(.dark)
}
