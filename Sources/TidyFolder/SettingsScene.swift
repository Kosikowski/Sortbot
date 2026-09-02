import SwiftUI
import TidyUI

/// Hosts the settings window's view model, which can only be built
/// asynchronously (it reads persisted state and the live login-item status).
struct SettingsHostView: View {
    let makeViewModel: () async -> SettingsViewModel

    @State private var viewModel: SettingsViewModel?

    var body: some View {
        Group {
            if let viewModel {
                SettingsView(viewModel: viewModel)
            } else {
                ProgressView()
                    .frame(width: 520, height: 420)
            }
        }
        .task {
            guard viewModel == nil else { return }
            viewModel = await makeViewModel()
        }
    }
}
