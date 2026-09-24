#if DEBUG
import Foundation
import PurchaseCore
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

@Suite("Settings › StoreKit — the choice itself")
struct StoreKitTestStoreChoiceTests {
    @Test("Every store the picker offers is named, and no two alike")
    func titles() {
        let titles = StoreKitTestStore.allCases.map(\.title)
        #expect(Set(titles).count == StoreKitTestStore.allCases.count)
        #expect(titles.allSatisfy { !$0.isEmpty })
        #expect(StoreKitTestStore.allCases.allSatisfy { $0.id == $0 })
    }

    /// Only the App Store adds nothing; a simulated store with no scenario
    /// would be the App Store under another name.
    @Test("Only the App Store starts without a scenario")
    func onlyTheAppStoreHasNoScenario() {
        #expect(StoreKitTestStore.allCases.filter { $0.scenario == nil } == [.appStore])
    }

    /// The package crashes on a scenario it cannot read at every launch after,
    /// so a saved value this build does not know must not become one.
    @Test("A saved choice this build does not know is read as the App Store")
    func unknownChoice() {
        let defaults = freshDefaults()
        defaults.set("simulatedSomethingRemoved", forKey: "StoreKitTestStore")

        #expect(StoreKitTestStore.chosen(in: defaults) == .appStore)
        #expect(StoreKitTestStore.launchEnvironment([:], defaults: defaults).isEmpty)
    }
}

/// Free tidies that cannot be written, as a full disk would leave them.
private actor UnwritableFreeTidies: FreeTidyTesting {
    struct Refusal: Error {}

    private(set) var refuses = true
    private var used: Set<UUID> = [UUID()]

    func allowWrites() { refuses = false }
    func freeTidiesUsed() -> Set<UUID> { used }

    func useFreeTidies(_ count: Int) throws {
        if refuses { throw Refusal() }
        used.formUnion((0 ..< count).map { _ in UUID() })
    }

    func forgetFreeTidies() throws {
        if refuses { throw Refusal() }
        used = []
    }
}

/// A gate whose store has not answered, until the test lets it.
@MainActor
private func heldGate(freeTidies: any FreeTidyStoring) -> (StoreTidyAccessGate, SimulatedStoreFront) {
    let front = SimulatedStoreFront(catalogue: TidyProducts.catalogue)
    front.ownershipGate.close()
    let store = PurchaseStore(catalogue: TidyProducts.catalogue, front: front)
    return (StoreTidyAccessGate(store: store, freeTidies: freeTidies), front)
}

@MainActor
private final class Announcements {
    var count = 0
}

private func scratch() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "StoreKitTestingTests-\(UUID().uuidString)")
}

@MainActor
@Suite("Settings › StoreKit — the panel's own state", .timeLimit(.minutes(1)))
struct StoreKitTestingStateTests {
    private func launch() -> StoreLaunch {
        StoreLaunch.make(
            catalogue: TidyProducts.catalogue,
            arguments: ["-PurchaseScenario", StoreKitTestStore.simulated.scenario!],
            environment: [:]
        )
    }

    @Test("The store picked for the next launch is saved, and the next panel opens on it")
    func nextLaunchIsSaved() throws {
        let defaults = freshDefaults()
        let directory = scratch()
        defer { try? FileManager().removeItem(at: directory) }
        let stateStore = try AppStateStore(directory: directory)
        let gate = StoreTidyAccessGate(store: launch().store, freeTidies: stateStore)
        let testing = StoreKitTesting(launch: launch(), freeTidies: stateStore, gate: gate, defaults: defaults, changed: {})

        testing.nextLaunch = .simulatedNotAnswering

        #expect(StoreKitTestStore.chosen(in: defaults) == .simulatedNotAnswering)
        let reopened = StoreKitTesting(launch: launch(), freeTidies: stateStore, gate: gate, defaults: defaults, changed: {})
        #expect(reopened.nextLaunch == .simulatedNotAnswering)
    }

    /// A store told never to answer never does, and the count must not wait
    /// behind it.
    @Test("The count is shown while the store has still not answered")
    func countBeforeTheStoreAnswers() async throws {
        let directory = scratch()
        defer { try? FileManager().removeItem(at: directory) }
        let stateStore = try AppStateStore(directory: directory)
        try await stateStore.useFreeTidies(2)
        let (gate, front) = heldGate(freeTidies: stateStore)
        let testing = StoreKitTesting(launch: launch(), freeTidies: stateStore, gate: gate, defaults: freshDefaults(), changed: {})

        let refreshing = Task { await testing.refresh() }
        while testing.freeTidiesUsed != 2 {
            await Task.yield()
        }
        #expect(testing.access == nil)

        front.ownershipGate.open()
        await refreshing.value
        #expect(testing.access == .free(remaining: TidyAccess.freeTidies - 2))
    }

    @Test("A change that could not be saved says so, still asks again, and the next that works clears it")
    func failedChange() async throws {
        let freeTidies = UnwritableFreeTidies()
        let directory = scratch()
        defer { try? FileManager().removeItem(at: directory) }
        let stateStore = try AppStateStore(directory: directory)
        let announced = Announcements()
        let testing = StoreKitTesting(
            launch: launch(),
            freeTidies: freeTidies,
            gate: StoreTidyAccessGate(store: launch().store, freeTidies: stateStore),
            defaults: freshDefaults(),
            changed: { announced.count += 1 }
        )

        await testing.useFreeTidy()
        #expect(testing.failure?.hasPrefix("The free tidies could not be changed") == true)
        #expect(testing.freeTidiesUsed == 1)
        #expect(testing.access != nil)
        #expect(announced.count == 1)

        await freeTidies.allowWrites()
        await testing.forgetFreeTidies()
        #expect(testing.failure == nil)
        #expect(testing.freeTidiesUsed == 0)
    }

    @Test("Use One, Use All and Start Over are what the app's own state holds afterwards")
    func changesArePersisted() async throws {
        let directory = scratch()
        defer { try? FileManager().removeItem(at: directory) }
        let stateStore = try AppStateStore(directory: directory)
        let testing = StoreKitTesting(
            launch: launch(),
            freeTidies: stateStore,
            gate: StoreTidyAccessGate(store: launch().store, freeTidies: stateStore),
            defaults: freshDefaults(),
            changed: {}
        )

        await testing.useAllFreeTidies()
        #expect(try await AppStateStore(directory: directory).freeTidiesUsed().count == TidyAccess.freeTidies)

        await testing.forgetFreeTidies()
        #expect(try await AppStateStore(directory: directory).currentState().storedFreeTidies == nil)
    }
}
#endif
