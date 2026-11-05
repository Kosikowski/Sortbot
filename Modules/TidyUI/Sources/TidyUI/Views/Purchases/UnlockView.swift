internal import PurchaseCore
internal import PurchaseUI
public import SwiftUI

/// The unlock, offered when a tidy is asked for that the free tidies no longer
/// cover — with the plan the person approved still behind it, which is the
/// point: they are asked to pay while looking at exactly what they will get.
struct UnlockView: View {
    @Bindable var viewModel: MainViewModel
    @Environment(\.purchaseState) private var purchases
    @Environment(\.unlockPriceInPictures) private var priceInPictures

    /// This sheet's own: a result is said by the view whose button was pressed.
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "wand.and.sparkles")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Theme.mintMark)
                    .frame(width: 52, height: 52)
                    .background(Theme.mintWash, in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(module: "Unlock Sortbot")
                        .font(.title2.bold())
                    Text(localised("You’ve used all \(TidyAccess.freeTidies) free sorts."))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                UnlockPoint(
                    symbol: "infinity",
                    text: localised("Sort as many folders as you like, as often as you like.")
                )
                UnlockPoint(
                    symbol: "checkmark.seal",
                    text: localised("One purchase, yours for good. No subscription.")
                )
                UnlockPoint(
                    symbol: "arrow.uturn.backward",
                    text: localised("Previews, undo and history stay free, always.")
                )
                UnlockPoint(
                    symbol: "person.2",
                    text: localised("Shared with your family through Family Sharing.")
                )
            }

            if UnlockWording.isAwaitingApproval(purchases) {
                Text(module: "Waiting for approval.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let notice {
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                RestorePurchasesButton { restored($0) } label: {
                    Text(module: "Restore Purchases")
                }
                .buttonStyle(.link)

                Spacer()

                Button(module: "Not Now") { viewModel.dismissUnlock() }
                    .keyboardShortcut(.cancelAction)
                    .tidyButtonStyle(.secondary)

                PurchaseButton(TidyProducts.unlock) { bought($0) } label: {
                    Text(Self.buyTitle(price: price))
                }
                .keyboardShortcut(.defaultAction)
                .tidyButtonStyle(.primary)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 460)
    }

    /// The store's own figure, currency and all, or none while it is unknown:
    /// a price made up here would be wrong somewhere.
    private var price: String? {
        priceInPictures ?? purchases?.products.first { $0.id == TidyProducts.unlock }?.displayPrice
    }

    static func buyTitle(price: String?) -> String {
        guard let price else { return localised("Unlock") }
        return localised("Unlock for \(price)")
    }

    private func bought(_ result: Result<PurchaseCompletion, PurchaseError>) {
        switch result {
        case let .success(completion):
            notice = UnlockWording.notice(for: completion)
            Task { await viewModel.settleUnlock() }
        case let .failure(error):
            notice = UnlockWording.sentence(for: error)
        }
    }

    private func restored(_ result: Result<RestoreOutcome, PurchaseError>) {
        switch result {
        case .success(.completed):
            Task {
                if await !viewModel.settleUnlock() {
                    notice = localised("There was nothing to restore for this Apple Account.")
                }
            }
        case .success(.cancelled):
            break
        case let .failure(error):
            notice = UnlockWording.sentence(for: error)
        }
    }
}

private struct UnlockPoint: View {
    let symbol: String
    let text: String

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(Theme.mint)
                .frame(width: 20)
        }
    }
}

#if DEBUG
#Preview("Unlock") {
    UnlockView(viewModel: MainViewModel(workflow: PreviewWorkflow(access: .exhausted)))
}
#endif

public extension EnvironmentValues {
    /// The price the screenshot build shows, because its simulated store has one
    /// of its own. Set only under `SCREENSHOTS`, so nil in every other build.
    @Entry var unlockPriceInPictures: String?
}
