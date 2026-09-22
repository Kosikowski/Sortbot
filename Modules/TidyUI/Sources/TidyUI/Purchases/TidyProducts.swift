public import PurchaseCore

/// What the app sells, written once. The store is asked for exactly these,
/// counts only these as owned, and finishes only their transactions.
public enum TidyProducts {
    /// One purchase, for good: unlimited tidies. Shared with the family, as a
    /// one-time purchase of a utility should be.
    public static let unlock: ProductID = "com.mateuszkosikowski.TidyFolder.unlock"

    public static let catalogue: Catalogue = [.unlock(unlock)]
}
