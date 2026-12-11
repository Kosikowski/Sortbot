// Settings › StoreKit: trying out purchases in a debug build. None of this is in a
// release build, which has no simulated store to switch to and no free tidies to
// hand back. Its text is English only, and verbatim, because nobody outside
// development ever reads it.
#if DEBUG
import AppKit
import Foundation
import PurchaseCore
import PurchaseDebugUI
import PurchaseLaunch
import SwiftUI
import TidyPersistence
import TidyUI
import TidyWorkflow

/// The store a debug build runs on from its next launch.
///
/// Chosen from a short list rather than typed: the store package crashes on a
/// scenario it cannot read, and a typo saved here would crash every launch after.
enum StoreKitTestStore: String, CaseIterable, Identifiable {
    case appStore
    case simulated
    case simulatedUnlocked
    case simulatedFamilyShared
    case simulatedNotAnswering

    var id: Self { self }

    var title: String {
        switch self {
        case .appStore: "App Store (the scheme’s StoreKit file)"
        case .simulated: "Simulated, nothing bought"
        case .simulatedUnlocked: "Simulated, already unlocked"
        case .simulatedFamilyShared: "Simulated, unlocked by Family Sharing"
        case .simulatedNotAnswering: "Simulated, store never answers"
        }
    }

    /// What the simulated store starts with, in the package's scenario language.
    /// Nil for the App Store.
    var scenario: String? {
        let unlock = TidyProducts.unlock.rawValue
        return switch self {
        case .appStore: nil
        case .simulated: "purchase=succeeds"
        case .simulatedUnlocked: "owns=\(unlock)"
        case .simulatedFamilyShared: "owns=\(unlock)/family"
        case .simulatedNotAnswering: "ownership=held"
        }
    }

    private static let defaultsKey = "StoreKitTestStore"

    static func chosen(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .appStore
    }

    func choose(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }

    /// The environment `StoreLaunch` reads, with this store's scenario added.
    /// A scenario the scheme or the command line already gives wins.
    static func launchEnvironment(
        _ environment: [String: String],
        defaults: UserDefaults = .standard
    ) -> [String: String] {
        guard environment[environmentKey] == nil,
              let scenario = chosen(in: defaults).scenario else { return environment }
        return environment.merging([environmentKey: scenario]) { current, _ in current }
    }

    private static let environmentKey = "PURCHASE_SCENARIO"
}

/// The free tidies, as a debug build may change them.
protocol FreeTidyTesting: Sendable {
    func freeTidiesUsed() async -> Set<UUID>
    func useFreeTidies(_ count: Int) async throws
    func forgetFreeTidies() async throws
}

extension AppStateStore: FreeTidyTesting {
    /// Stand-ins for tidies that never ran, which undo cannot give back.
    func useFreeTidies(_ count: Int) throws {
        let standIns = (0..<count).map { _ in UUID() }
        try update { state in
            state.storedFreeTidies = (state.storedFreeTidies ?? []) + standIns
        }
    }

    func forgetFreeTidies() throws {
        try update { $0.storedFreeTidies = nil }
    }
}

/// What Settings › StoreKit shows and changes.
@MainActor
@Observable
final class StoreKitTesting {
    let launch: StoreLaunch
    private(set) var access: TidyAccess?
    private(set) var freeTidiesUsed = 0
    private(set) var failure: String?

    var nextLaunch: StoreKitTestStore {
        didSet { nextLaunch.choose(in: defaults) }
    }

    @ObservationIgnored private let freeTidies: any FreeTidyTesting
    @ObservationIgnored private let gate: any TidyAccessGating
    @ObservationIgnored private let defaults: UserDefaults
    /// Tells whatever else shows the free tidies — the main window — to ask again.
    @ObservationIgnored private let changed: @MainActor () async -> Void

    init(
        launch: StoreLaunch,
        freeTidies: any FreeTidyTesting,
        gate: any TidyAccessGating,
        defaults: UserDefaults = .standard,
        changed: @escaping @MainActor () async -> Void
    ) {
        self.launch = launch
        self.freeTidies = freeTidies
        self.gate = gate
        self.defaults = defaults
        self.changed = changed
        nextLaunch = StoreKitTestStore.chosen(in: defaults)
    }

    /// The count first: the access waits for the store, which a store told
    /// never to answer never does.
    func refresh() async {
        freeTidiesUsed = await freeTidies.freeTidiesUsed().count
        access = await gate.access()
    }

    func useFreeTidy() async {
        await change { try await $0.useFreeTidies(1) }
    }

    /// Puts the unlock on the next Tidy.
    func useAllFreeTidies() async {
        let left = max(0, TidyAccess.freeTidies - freeTidiesUsed)
        await change { try await $0.useFreeTidies(left) }
    }

    func forgetFreeTidies() async {
        await change { try await $0.forgetFreeTidies() }
    }

    private func change(_ body: (any FreeTidyTesting) async throws -> Void) async {
        do {
            try await body(freeTidies)
            failure = nil
        } catch {
            failure = "The free tidies could not be changed: \(error.localizedDescription)"
        }
        freeTidiesUsed = await freeTidies.freeTidiesUsed().count
        await changed()
        access = await gate.access()
    }
}

/// Settings › StoreKit.
struct StoreKitTestingTab: View {
    @Bindable var testing: StoreKitTesting
    /// Tells the settings window to ask again, for General's own count.
    let changed: () async -> Void

    @State private var isShowingPanel = false

    private var store: PurchaseStore { testing.launch.store }

    var body: some View {
        Form {
            freeTidies
            thisLaunch
            nextLaunch
        }
        .formStyle(.grouped)
        .task { await testing.refresh() }
        // A refund, a delivery or an approval from the panel changes what is
        // owned without anything here being pressed.
        .onChange(of: store.standing) {
            Task { await testing.refresh() }
        }
        .sheet(isPresented: $isShowingPanel) {
            VStack(spacing: 0) {
                PurchaseDebugPanel(testing.launch)
                Divider()
                HStack {
                    Spacer()
                    Button { isShowingPanel = false } label: { Text(verbatim: "Done") }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
            .frame(width: 560, height: 640)
        }
    }

    private var freeTidies: some View {
        Section {
            LabeledContent {
                Text(verbatim: "\(testing.freeTidiesUsed) of \(TidyAccess.freeTidies)")
            } label: {
                Text(verbatim: "Used")
            }
            LabeledContent {
                Text(verbatim: accessSummary)
            } label: {
                Text(verbatim: "Tidy is")
            }
            HStack {
                button("Use One") { await testing.useFreeTidy() }
                button("Use All") { await testing.useAllFreeTidies() }
                Spacer()
                button("Start Over") { await testing.forgetFreeTidies() }
            }
            if let failure = testing.failure {
                Text(verbatim: failure)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(verbatim: "Free tidies")
        } footer: {
            Text(verbatim: "Kept in the app’s own state, whichever store runs. Use All puts the unlock on the next Tidy; a tidy used up here is never given back by an undo.")
        }
    }

    private var thisLaunch: some View {
        Section {
            LabeledContent {
                Text(verbatim: testing.launch.isSimulated ? "Simulated store" : "App Store")
            } label: {
                Text(verbatim: "Running on")
            }
            LabeledContent {
                Text(verbatim: unlockSummary)
            } label: {
                Text(verbatim: "The unlock")
            }
            LabeledContent {
                Text(verbatim: price)
            } label: {
                Text(verbatim: "Price")
            }
            Button { isShowingPanel = true } label: {
                Text(verbatim: "Open Purchase Panel…")
            }
        } header: {
            Text(verbatim: "This launch")
        } footer: {
            Text(verbatim: testing.launch.isSimulated
                ? "The panel refunds, delivers from another device, approves Ask to Buy, holds the store’s answers back and scripts the next purchase."
                : "Run from Xcode, this is the scheme’s StoreKit file. Refunds, Ask to Buy and deleting the purchase are in Debug › StoreKit › Manage Transactions.")
        }
    }

    private var nextLaunch: some View {
        Section {
            Picker(selection: $testing.nextLaunch) {
                ForEach(StoreKitTestStore.allCases) { store in
                    Text(verbatim: store.title).tag(store)
                }
            } label: {
                Text(verbatim: "Store")
            }
            HStack {
                Spacer()
                Button { NSApplication.shared.terminate(nil) } label: {
                    Text(verbatim: "Quit Sortbot")
                }
            }
        } header: {
            Text(verbatim: "Next launch")
        } footer: {
            Text(verbatim: "Takes effect the next time the app opens. A -PurchaseScenario argument in the scheme wins over it.")
        }
    }

    private var accessSummary: String {
        switch testing.access {
        case nil: "Waiting for the store"
        case .unlocked?: "Unlocked"
        case let .free(remaining)?: "Free, \(remaining) left"
        case .exhausted?: "Behind the unlock"
        }
    }

    private var unlockSummary: String {
        switch store.standing.access(to: TidyProducts.unlock, at: store.clock.now) {
        case .unknown: "The store has not answered"
        case let .owned(owned) where owned.ownership == .familyShared: "Owned, by Family Sharing"
        case .owned: "Owned"
        case .none: "Not owned"
        case .onTrial, .subscribed, .nonRenewing: "Granted"
        }
    }

    private var price: String {
        store.products.first { $0.id == TidyProducts.unlock }?.displayPrice ?? "Not loaded"
    }

    private func button(_ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task {
                await action()
                await changed()
            }
        } label: {
            Text(verbatim: title)
        }
    }
}
#endif
