public import Foundation
public import TidyUI

/// App policy over the store's facts: whether a tidy may run, and the free
/// tidies it uses up or gives back.
public protocol TidyAccessGating: Sendable {
    func access() async -> TidyAccess
    /// Counts a finished tidy against the free ones.
    func useFreeTidy(_ recordID: UUID) async
    /// Gives back the free tidy a tidy used: it was undone in full, and so
    /// delivered nothing.
    func returnFreeTidy(_ recordID: UUID) async
}
