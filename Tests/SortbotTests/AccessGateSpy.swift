import Foundation
import TidyUI
import TidyWorkflow

/// A gate that answers as told and writes down what it is asked to count.
/// A copy of the one in TidyWorkflowTests, for the app tests that compose
/// the workflow.
final class AccessGateSpy: TidyAccessGating, @unchecked Sendable {
    private let lock = NSLock()
    private var _used: [UUID] = []
    private var _returned: [UUID] = []
    private let answer: TidyAccess
    /// Asked, at each count, whether a quit would wait for it.
    var isHeld: @Sendable () -> Bool = { false }
    private var _countedWhileHeld: [Bool] = []

    init(_ answer: TidyAccess = .unlocked) {
        self.answer = answer
    }

    var used: [UUID] { lock.withLock { _used } }
    var returned: [UUID] { lock.withLock { _returned } }
    var countedWhileHeld: [Bool] { lock.withLock { _countedWhileHeld } }

    func access() async -> TidyAccess { answer }
    func useFreeTidy(_ recordID: UUID) async {
        let held = isHeld()
        lock.withLock {
            _used.append(recordID)
            _countedWhileHeld.append(held)
        }
    }
    func returnFreeTidy(_ recordID: UUID) async {
        let held = isHeld()
        lock.withLock {
            _returned.append(recordID)
            _countedWhileHeld.append(held)
        }
    }
}
