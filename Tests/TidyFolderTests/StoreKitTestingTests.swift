#if DEBUG
import Foundation
import PurchaseLaunch
import PurchaseTestKit
import Testing
import TidyPersistence
import TidyUI
@testable import TidyFolder

/// One domain per test, emptied first: a name made up per run would leave a
/// file behind in the app's container every time the tests ran.
private func freshDefaults(_ test: String = #function) -> UserDefaults {
    let name = "StoreKitTestingTests.\(test)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Suite("Settings › StoreKit — which store the next launch runs on")
struct StoreKitTestStoreTests {

    /// The package crashes on a scenario it cannot read, at every launch after
    /// the choice was saved, so each one is read here first.
    @Test("Every simulated store starts from a scenario the package reads", arguments: [
        StoreKitTestStore.simulated,
        .simulatedUnlocked,
        .simulatedFamilyShared,
        .simulatedNotAnswering,
    ])
    func scenariosParse(store: StoreKitTestStore) throws {
        let text = try #require(store.scenario)
        _ = try Scenario(parsing: text, catalogue: TidyProducts.catalogue)
    }

    @Test("Nothing chosen is the App Store, which adds nothing to the launch")
    func appStoreByDefault() {
        let defaults = freshDefaults()
        #expect(StoreKitTestStore.chosen(in: defaults) == .appStore)
        let environment = StoreKitTestStore.launchEnvironment(["HOME": "/"], defaults: defaults)
        #expect(environment == ["HOME": "/"])
    }

    @Test("A store chosen is the one the next launch is given")
    func choiceReachesTheLaunch() {
        let defaults = freshDefaults()
        StoreKitTestStore.simulatedUnlocked.choose(in: defaults)

        let environment = StoreKitTestStore.launchEnvironment([:], defaults: defaults)

        #expect(environment["PURCHASE_SCENARIO"] == StoreKitTestStore.simulatedUnlocked.scenario)
    }

    @Test("A scenario the scheme already gives wins over the one chosen here")
    func schemeWins() {
        let defaults = freshDefaults()
        StoreKitTestStore.simulatedUnlocked.choose(in: defaults)

        let environment = StoreKitTestStore.launchEnvironment(
            ["PURCHASE_SCENARIO": "purchase=pending"], defaults: defaults
        )

        #expect(environment["PURCHASE_SCENARIO"] == "purchase=pending")
    }
}

@MainActor
@Suite("Settings › StoreKit — the free tidies")
struct StoreKitTestingModelTests {
    private final class Counter {
        var calls = 0
    }

    private func makeTesting(
        scenario: String = "purchase=succeeds",
        counter: Counter = Counter(),
        test: String = #function
    ) throws -> (StoreKitTesting, AppStateStore) {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "StoreKitTestingTests-\(UUID().uuidString)")
        let stateStore = try AppStateStore(directory: directory)
        let launch = StoreLaunch.make(
            catalogue: TidyProducts.catalogue,
            arguments: ["-PurchaseScenario", scenario],
            environment: [:]
        )
        let testing = StoreKitTesting(
            launch: launch,
            freeTidies: stateStore,
            gate: StoreTidyAccessGate(store: launch.store, freeTidies: stateStore),
            defaults: freshDefaults(test),
            changed: { counter.calls += 1 }
        )
        return (testing, stateStore)
    }

    @Test("Use All puts the unlock on the next Tidy, and Start Over takes it off")
    func useAllThenStartOver() async throws {
        let (testing, _) = try makeTesting()
        await testing.useFreeTidy()
        #expect(testing.access == .free(remaining: TidyAccess.freeTidies - 1))

        await testing.useAllFreeTidies()
        #expect(testing.freeTidiesUsed == TidyAccess.freeTidies)
        #expect(testing.access == .exhausted)

        await testing.forgetFreeTidies()
        #expect(testing.freeTidiesUsed == 0)
        #expect(testing.access == .free(remaining: TidyAccess.freeTidies))
    }

    @Test("Use All on a count already past the free ones adds none")
    func useAllIsBounded() async throws {
        let (testing, stateStore) = try makeTesting()
        try await stateStore.useFreeTidies(TidyAccess.freeTidies + 2)
        await testing.refresh()

        await testing.useAllFreeTidies()

        #expect(testing.freeTidiesUsed == TidyAccess.freeTidies + 2)
    }

    @Test("Every change tells the main window to ask again")
    func changesAreAnnounced() async throws {
        let counter = Counter()
        let (testing, _) = try makeTesting(counter: counter)

        await testing.useFreeTidy()
        await testing.useAllFreeTidies()
        await testing.forgetFreeTidies()

        #expect(counter.calls == 3)
    }

    @Test("An owner is unlocked whatever the count says")
    func ownerIsUnlocked() async throws {
        let (testing, _) = try makeTesting(scenario: StoreKitTestStore.simulatedUnlocked.scenario!)

        await testing.useAllFreeTidies()

        #expect(testing.access == .unlocked)
    }

    @Test("Unlocked by Family Sharing is unlocked")
    func familySharedIsUnlocked() async throws {
        let (testing, _) = try makeTesting(
            scenario: StoreKitTestStore.simulatedFamilyShared.scenario!
        )

        await testing.useAllFreeTidies()

        #expect(testing.access == .unlocked)
    }
}
#endif
