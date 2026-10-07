internal import SwiftUI

/// The empty state is the hero: it teaches the whole app in one screen, and
/// carries the promise the product is built on.
struct DropView: View {
    @Bindable var viewModel: MainViewModel
    @State private var isChoosingFolder = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 20) {
            dropCard
            recentChips
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileImporter(
            isPresented: $isChoosingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            // The open panel is itself the permission grant — no dialog of ours
            // needs to ask for access first.
            guard case let .success(url) = result else { return }
            Task { await viewModel.open(url: url, origin: .fileImporter) }
        }
    }

    private var dropCard: some View {
        VStack(spacing: 10) {
            Image(systemName: viewModel.isDropTargeted ? "folder.badge.plus" : "folder")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(viewModel.isDropTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))

            Text(module: "Drop a folder to tidy")
                .font(.title2.weight(.semibold))

            Text(module: "Files are sorted into neat subfolders.\nNothing moves until you approve it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(module: "Choose Folder…") { isChoosingFolder = true }
                .buttonStyle(.glass)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
        .background {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(12)))
                .fill(viewModel.isDropTargeted ? AnyShapeStyle(.tint.opacity(0.08)) : AnyShapeStyle(.clear))
        }
        .overlay {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(12)))
                .stroke(
                    viewModel.isDropTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                    style: StrokeStyle(lineWidth: 1, dash: viewModel.isDropTargeted ? [] : [4])
                )
        }
        .containerShape(.rect(cornerRadius: 16))
        // Grows to meet the folder, unless the person has asked for less
        // motion: then only its colours change, and fade rather than spring.
        .scaleEffect(viewModel.isDropTargeted && !reduceMotion ? 1.02 : 1)
        .animation(.change(.spring(duration: 0.25), reduceMotion: reduceMotion), value: viewModel.isDropTargeted)
    }

    @ViewBuilder
    private var recentChips: some View {
        if !viewModel.recentFolders.isEmpty {
            HStack(spacing: 8) {
                Text(module: "Recent")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(viewModel.recentFolders) { folder in
                    Button {
                        Task { await viewModel.openRecent(folder) }
                    } label: {
                        Label(folder.displayName, systemImage: folder.hasLostAccess ? "questionmark.folder" : "folder")
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .help(
                        folder.hasLostAccess
                            ? Text(module: "Access was lost — open it again to re-grant")
                            : Text(verbatim: folder.path)
                    )
                }
            }
        }
    }
}

#if DEBUG
#Preview("Drop", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.drop)
}

#Preview("Drop — dragging a folder over", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.dragging)
}

#Preview("Drop — dark", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.drop).preferredColorScheme(.dark)
}
#endif
