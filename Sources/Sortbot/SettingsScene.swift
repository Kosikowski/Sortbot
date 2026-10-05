import PurchaseUI
import SwiftUI
import TidyUI

/// Hosts the settings window, which can only be built once the app's root is:
/// its view model reads persisted state and the live login-item status, and
/// the unlock it shows is bought from the root's store.
struct SettingsHostView: View {
    let composition: () async -> AppComposition

    @State private var viewModel: SettingsViewModel?
    @State private var root: AppComposition?

    var body: some View {
        Group {
            if let viewModel, let root {
                settings(viewModel, root)
                    .purchaseStore(root.purchaseStore)
                    .environment(root.settingsNavigator)
            } else {
                ProgressView()
                    .frame(width: 640, height: 540)
            }
        }
        .task {
            guard viewModel == nil else { return }
            let root = await composition()
            viewModel = await root.makeSettingsViewModel()
            self.root = root
        }
    }

    @ViewBuilder
    private func settings(_ viewModel: SettingsViewModel, _ root: AppComposition) -> some View {
        // Not in a screenshot run either: the tab is development's, not the app's.
        #if DEBUG && !SCREENSHOTS
        SettingsView(viewModel: viewModel) {
            StoreKitTestingTab(testing: root.storeKitTesting) {
                await viewModel.refreshTidyAccess()
            }
        }
        #else
        SettingsView(viewModel: viewModel)
        #endif
    }
}
