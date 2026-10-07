import Foundation
import PurchaseCore
import PurchaseTestKit
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

@Suite("TidyAccess — five free tidies, then the unlock")
struct TidyAccessTests {
    @Test("The unlock outranks any count")
    func unlockedIsUnlocked() {
        #expect(TidyAccess(isUnlocked: true, freeTidiesUsed: 40) == .unlocked)
    }

    @Test("Free tidies count down to none", arguments: [(0, 5), (1, 4), (4, 1)])
    func freeTidiesCountDown(used: Int, remaining: Int) {
        #expect(TidyAccess(isUnlocked: false, freeTidiesUsed: used) == .free(remaining: remaining))
    }

    @Test("The fifth free tidy used leaves none", arguments: [5, 6])
    func exhausted(used: Int) {
        let access = TidyAccess(isUnlocked: false, freeTidiesUsed: used)
        #expect(access == .exhausted)
        #expect(!access.allowsTidy)
    }
}

@Suite("UnlockWording — every outcome said, or deliberately not")
struct UnlockWordingTests {
    /// Waiting for approval is said from the store, for as long as it is true;
    /// a notice said it a second time, and kept saying it after the approval.
    @Test("A cancellation says nothing, and nor does a purchase waiting for approval")
    func completions() {
        #expect(UnlockWording.notice(for: .cancelled) == nil)
        #expect(UnlockWording.notice(for: .pending) == nil)
    }

    @Test("Nothing is awaiting approval without a store to say so")
    @MainActor
    func noStoreAwaitsNothing() {
        #expect(!UnlockWording.isAwaitingApproval(nil))
    }

    /// The person may have been charged, so this must never read as a
    /// cancellation, nor be left unsaid.
    @Test("A purchase that could not be verified says what to do if charged")
    func unverifiedMentionsTheCharge() {
        #expect(UnlockWording.sentence(for: .unverified).contains("charged"))
    }

    @Test("The buy button shows the store's own price, or none while it is unknown")
    @MainActor
    func buyTitle() {
        #expect(UnlockView.buyTitle(price: "£9.99").contains("£9.99"))
        #expect(!UnlockView.buyTitle(price: nil).contains("£"))
    }
}

@Suite("The StoreKit file sells what the app declares")
struct StoreKitConfigurationTests {
    private static var configurationURL: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()  // TidyUITests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // TidyUI
            .deletingLastPathComponent()  // Modules
            .deletingLastPathComponent()  // the repository
            .appending(path: "StoreKit/Sortbot.storekit")
    }

    @Test("Every product in the catalogue is in the file, as the catalogue declares it")
    func fileMatchesCatalogue() throws {
        let configuration = try StoreKitConfiguration(contentsOf: Self.configurationURL)
        configuration.expectNoProblems(against: TidyProducts.catalogue)
    }
}
