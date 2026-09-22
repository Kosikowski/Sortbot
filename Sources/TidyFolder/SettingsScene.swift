import PurchaseCore
import PurchaseUI
import SwiftUI
import TidyUI

/// Hosts the settings window's view model, which can only be built
/// asynchronously (it reads persisted state and the live login-item status).
struct SettingsHostView: View {
    let makeViewModel: () async -> SettingsViewModel
    /// The store the unlock is shown and bought from, once the app has one.
    let purchaseStore: () async -> PurchaseStore

    @State private var viewModel: SettingsViewModel?
    @State private var store: PurchaseStore?

    var body: some View {
        Group {
            if let viewModel, let store {
                SettingsView(viewModel: viewModel)
                    .purchaseStore(store)
            } else {
                ProgressView()
                    .frame(width: 520, height: 420)
            }
        }
        .task {
            guard viewModel == nil else { return }
            store = await purchaseStore()
            viewModel = await makeViewModel()
        }
    }
}
