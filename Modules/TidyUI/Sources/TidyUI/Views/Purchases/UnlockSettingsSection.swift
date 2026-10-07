internal import PurchaseCore
internal import PurchaseUI
internal import SwiftUI

/// Where the unlock stands, in Settings › Pro.
struct UnlockSettingsSection: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(\.purchaseState) private var purchases

    /// This section's own, as the store package asks of any result.
    @State private var notice: String?

    var body: some View {
        Section(module: "Sortbot") {
            switch viewModel.tidyAccess {
            case nil:
                // The store has not answered: say neither "unlocked" nor "free".
                ProgressView()
                    .controlSize(.small)
            case .unlocked?:
                Label(
                    module: "Unlocked. Thank you for buying Sortbot.",
                    systemImage: "checkmark.seal"
                )
            case let .free(remaining)?:
                Text(localised("\(remaining) free tidies left"))
                purchaseRow
            case .exhausted?:
                Text(module: "You’ve used your free tidies. Previews, undo and history stay free.")
                purchaseRow
            }

            // From the store rather than from the purchase's answer, as the
            // unlock sheet says it, so it goes when the approval comes.
            if UnlockWording.isAwaitingApproval(purchases) {
                Text(module: "Waiting for approval.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await viewModel.refreshTidyAccess() }
        .onChange(of: purchases?.standing) {
            Task { await viewModel.refreshTidyAccess() }
        }
    }

    private var purchaseRow: some View {
        HStack {
            PurchaseButton(TidyProducts.unlock) { result in
                switch result {
                case let .success(completion):
                    notice = UnlockWording.notice(for: completion)
                    Task { await viewModel.refreshTidyAccess() }
                case let .failure(error):
                    notice = UnlockWording.sentence(for: error)
                }
            } label: {
                Text(UnlockView.buyTitle(price: price))
            }
            Spacer()
            RestorePurchasesButton { result in
                switch result {
                case .success(.completed):
                    Task { await viewModel.refreshTidyAccess() }
                case .success(.cancelled):
                    break
                case let .failure(error):
                    notice = UnlockWording.sentence(for: error)
                }
            } label: {
                Text(module: "Restore Purchases")
            }
        }
    }

    private var price: String? {
        purchases?.products.first { $0.id == TidyProducts.unlock }?.displayPrice
    }
}
