#if DEBUG
internal import SwiftUI
internal import TidyDomain

// Every state of the Workbench window, driven by the real view model over the
// preview folder. The canvas draws the real split view and glass, which the
// render tests can only approximate.

#Preview("Workbench — Drop", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.drop, layout: .workbench)
}

#Preview("Workbench — Drop, dragging over", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.dragging, layout: .workbench)
}

#Preview("Workbench — Scanning", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.scanning, layout: .workbench)
}

#Preview("Workbench — Preview", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.preview, layout: .workbench)
}

#Preview("Workbench — Preview (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.preview, layout: .workbench)
        .preferredColorScheme(.dark)
}

#Preview("Workbench — Preview, Images", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchSelectionPreview(selection: .group(RuleID("builtin.images")))
}

#Preview("Workbench — Preview, Unsorted", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchSelectionPreview(selection: .unsorted)
}

#Preview("Workbench — Tidying", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.tidying, layout: .workbench)
}

#Preview("Workbench — Done", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.done, layout: .workbench)
}

#Preview("Workbench — Done (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.done, layout: .workbench)
        .preferredColorScheme(.dark)
}

#Preview("Workbench — Undone", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.undone, layout: .workbench)
}

#Preview("Workbench — Partly undone", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.partlyUndone, layout: .workbench)
}

#Preview("Workbench — Failure", traits: .fixedLayout(width: 820, height: 560)) {
    MainWindowPreview(.failure, layout: .workbench)
}

/// The preview with one part of the sidebar already selected, for the tables
/// the window does not open on.
private struct WorkbenchSelectionPreview: View {
    let selection: WorkbenchSelection
    @State private var viewModel = MainViewModel(workflow: PreviewWorkflow())

    var body: some View {
        WorkbenchWindowContent(viewModel: viewModel, selection: selection)
            .frame(
                width: MainWindowLayout.workbench.idealSize.width,
                height: MainWindowLayout.workbench.idealSize.height
            )
            .task {
                await viewModel.open(url: PreviewSamples.folder.url, origin: .fileImporter)
            }
    }
}
#endif
