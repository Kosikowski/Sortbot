import Foundation
import Testing
@testable import TidyLoginItem

@MainActor
@Suite("LoginItemService")
struct LoginItemServiceTests {
    @Test("The initial status is provisional, not a launchd round-trip")
    func startsProvisional() {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        // Deliberately not `.enabled`: init must not query the backend.
        #expect(service.status == .notRegistered)
        #expect(backend.statusReads == 0)
    }

    @Test("Refresh reads the backend")
    func refreshReadsBackend() {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        service.refresh()

        #expect(service.status == .enabled)
    }

    @Test("Enabling registers and reports the achieved status")
    func enableRegisters() async {
        let backend = RecordingBackend(initial: .notRegistered)
        let service = LoginItemService(backend: backend)

        let achieved = await service.setEnabled(true)

        #expect(backend.registerCount == 1)
        #expect(achieved == .enabled)
        #expect(service.status == .enabled)
        #expect(service.lastError == nil)
    }

    @Test("Disabling unregisters")
    func disableUnregisters() async {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        let achieved = await service.setEnabled(false)

        #expect(backend.unregisterCount == 1)
        #expect(achieved == .notRegistered)
        #expect(service.status == .notRegistered)
    }

    @Test("Enabling an already-enabled item does not register twice")
    func enableIsIdempotent() async {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        await service.setEnabled(true)

        #expect(backend.registerCount == 0)
        #expect(service.status == .enabled)
    }

    @Test("Disabling an unregistered item does nothing")
    func disableIsIdempotent() async {
        let backend = RecordingBackend(initial: .notRegistered)
        let service = LoginItemService(backend: backend)

        await service.setEnabled(false)

        #expect(backend.unregisterCount == 0)
    }

    @Test("An item awaiting approval is reported as such, never as plain 'off'")
    func requiresApprovalIsVisible() async {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.statusAfterRegister = .requiresApproval
        let service = LoginItemService(backend: backend)

        let achieved = await service.setEnabled(true)

        #expect(achieved == .requiresApproval)
        #expect(!achieved.isOn)
        #expect(achieved.remediation?.contains("System Settings") == true)
    }

    @Test("A registration failure is captured rather than thrown, and status stays truthful")
    func registerFailureIsCaptured() async {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.nextRegisterError = NSError(
            domain: "Test",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "registration refused"]
        )
        let service = LoginItemService(backend: backend)

        let achieved = await service.setEnabled(true)

        #expect(service.lastError == "registration refused")
        #expect(achieved == .notRegistered)
        #expect(service.status == .notRegistered)
    }

    @Test("A later success clears the previous error")
    func successClearsError() async {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.nextRegisterError = NSError(domain: "Test", code: 1)
        let service = LoginItemService(backend: backend)
        await service.setEnabled(true)
        #expect(service.lastError != nil)

        await service.setEnabled(true)

        #expect(service.lastError == nil)
        #expect(service.status == .enabled)
    }

    @Test("Revoking the item outside the app is picked up on refresh")
    func externalRevocationIsPickedUp() {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)
        service.refresh()
        #expect(service.status == .enabled)

        // The user switches it off in System Settings, which posts no notification.
        backend.simulatedStatus = .notRegistered
        service.refresh()

        #expect(service.status == .notRegistered)
    }

    @Test("The off-main refresh reports the same status")
    func refreshOffMain() async {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        await service.refreshOffMain()

        #expect(service.status == .enabled)
    }

    @Test("Writing the setting never blocks the main thread")
    func setEnabledStaysOffTheMainThread() async {
        let backend = RecordingBackend(initial: .notRegistered)
        let service = LoginItemService(backend: backend)

        await service.setEnabled(true)

        // The launchd round-trips are the 50–200 ms the Settings window cannot
        // afford to spend on its own thread.
        #expect(!backend.sawMainThread)
        #expect(service.status == .enabled)
    }

    @Test("A write costs one status read, the write, and one read back")
    func writeCostsOneRoundTripEach() async {
        let backend = RecordingBackend(initial: .notRegistered)
        let service = LoginItemService(backend: backend)

        await service.setEnabled(true)

        #expect(backend.registerCount == 1)
        #expect(backend.statusReads == 2)
    }

    @Test("Asking for what is already so costs a single read and no write")
    func idempotentWriteCostsOneRoundTrip() async {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        await service.setEnabled(true)

        #expect(backend.registerCount == 0)
        #expect(backend.statusReads == 1)
    }

    @Test("Two quick flips of the toggle queue up rather than racing launchd")
    func writesDoNotOverlap() async {
        let backend = SlowBackend()
        let service = LoginItemService(backend: backend)

        // Both issued before either can finish, which is what a person pressing
        // the switch twice does.
        async let first = service.setEnabled(true)
        async let second = service.setEnabled(false)
        _ = await (first, second)

        #expect(backend.maximumInFlight == 1)
        // The switch shows what the system actually ended up doing, rather than
        // whichever of the two calls happened to answer last.
        #expect(service.status == backend.settledStatus)
    }

    @Test("A refresh started during a write waits for it rather than reading half of it")
    func refreshQueuesBehindAWrite() async {
        let backend = SlowBackend()
        let service = LoginItemService(backend: backend)

        async let write = service.setEnabled(true)
        async let read: Void = service.refreshOffMain()
        _ = await (write, read)

        // Whichever of the two took its turn first, they never overlapped, and
        // what the switch shows is what the backend actually settled on rather
        // than something read from the middle of the write.
        #expect(backend.maximumInFlight == 1)
        #expect(service.status == .enabled)
        #expect(service.status == backend.settledStatus)
    }

    @Test("The synchronous refresh stands aside while queued work is in flight")
    func refreshStandsAsideDuringAWrite() async {
        let backend = GatedBackend()
        let service = LoginItemService(backend: backend)

        async let write = service.setEnabled(true)
        // Returns once the write is inside the backend, so the refresh below
        // genuinely lands in the middle of one.
        for await _ in backend.registerStarted { break }

        let readsBefore = backend.statusReads
        service.refresh()

        // It does not even ask: the answer would come from halfway through the
        // write, and the write is about to report a truthful one.
        #expect(backend.statusReads == readsBefore)
        #expect(service.status == .notRegistered)

        backend.release()
        let achieved = await write

        #expect(achieved == .enabled)
        #expect(service.status == .enabled)
    }

    @Test(
        "Every status maps to remediation copy only when the user must act",
        arguments: [
            (LoginItemStatus.enabled, false),
            (.notRegistered, false),
            (.requiresApproval, true),
            (.notFound, true),
            (.unknown(rawValue: 99), true)
        ]
    )
    func remediationCoverage(status: LoginItemStatus, expectsRemediation: Bool) {
        #expect((status.remediation != nil) == expectsRemediation)
    }

    @Test("Only the enabled status counts as on")
    func isOn() {
        #expect(LoginItemStatus.enabled.isOn)
        #expect(!LoginItemStatus.notRegistered.isOn)
        #expect(!LoginItemStatus.requiresApproval.isOn)
        #expect(!LoginItemStatus.notFound.isOn)
        #expect(!LoginItemStatus.unknown(rawValue: 0).isOn)
    }

    /// Only the one status that already is what was asked skips the write.
    /// Anything else — awaiting approval, missing, a code this build does not
    /// know — is not what was asked, so the system is asked.
    @Test(
        "Every status meets every request with a write, unless it already is what was asked",
        arguments: [
            (LoginItemStatus.notRegistered, true, 1, LoginItemStatus.enabled),
            (.enabled, true, 0, .enabled),
            (.requiresApproval, true, 1, .enabled),
            (.notFound, true, 1, .enabled),
            (.unknown(rawValue: 7), true, 1, .enabled),
            (.notRegistered, false, 0, .notRegistered),
            (.enabled, false, 1, .notRegistered),
            (.requiresApproval, false, 1, .notRegistered),
            (.notFound, false, 1, .notRegistered),
            (.unknown(rawValue: 7), false, 1, .notRegistered)
        ]
    )
    func everyStatusMeetsEveryRequest(
        initial: LoginItemStatus,
        enable: Bool,
        writes: Int,
        achieved: LoginItemStatus
    ) async {
        let backend = RecordingBackend(initial: initial)
        let service = LoginItemService(backend: backend)

        let result = await service.setEnabled(enable)

        #expect(backend.registerCount == (enable ? writes : 0))
        #expect(backend.unregisterCount == (enable ? 0 : writes))
        #expect(result == achieved)
        #expect(service.status == achieved)
        #expect(service.lastError == nil)
    }

    @Test("An unregistration failure is captured rather than thrown, and the switch stays on")
    func unregisterFailureIsCaptured() async {
        let backend = RecordingBackend(initial: .enabled)
        backend.nextUnregisterError = NSError(
            domain: "Test",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "removal refused"]
        )
        let service = LoginItemService(backend: backend)

        let achieved = await service.setEnabled(false)

        #expect(backend.unregisterCount == 1)
        #expect(service.lastError == "removal refused")
        #expect(achieved == .enabled)
        #expect(service.status == .enabled)
    }

    @Test("A write that fails still reports whatever the system was left in")
    func failedWriteReportsTheRealStatus() async {
        // The item was switched on in System Settings between the app reading
        // it and asking, so the request is refused as already done.
        let backend = RecordingBackend(initial: .notRegistered)
        backend.nextRegisterError = NSError(domain: "Test", code: 3)
        backend.statusAfterFailedRegister = .enabled
        let service = LoginItemService(backend: backend)

        let achieved = await service.setEnabled(true)

        #expect(achieved == .enabled)
        #expect(service.status == .enabled)
        #expect(service.lastError != nil)
    }

    @Test("A refresh leaves the last error standing, since a read says nothing about it")
    func readsKeepTheError() async {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.nextRegisterError = NSError(
            domain: "Test",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "registration refused"]
        )
        let service = LoginItemService(backend: backend)
        await service.setEnabled(true)

        service.refresh()
        await service.refreshOffMain()

        #expect(service.lastError == "registration refused")
    }

    @Test("Asking for what is already so clears an earlier error")
    func noOpWriteClearsTheError() async {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.nextRegisterError = NSError(domain: "Test", code: 1)
        let service = LoginItemService(backend: backend)
        await service.setEnabled(true)
        #expect(service.lastError != nil)

        // Off is what the item already is, and what was just asked for.
        await service.setEnabled(false)

        #expect(backend.unregisterCount == 0)
        #expect(service.lastError == nil)
        #expect(service.status == .notRegistered)
    }

    @Test("Once queued work has settled, the synchronous refresh reads again", arguments: [false, true])
    func refreshResumesAfterAWrite(writeFails: Bool) async {
        let backend = RecordingBackend(initial: .notRegistered)
        if writeFails { backend.nextRegisterError = NSError(domain: "Test", code: 1) }
        let service = LoginItemService(backend: backend)
        await service.setEnabled(true)

        // A write that had not counted itself settled — failed or not — would
        // leave the refresh standing aside for the rest of the app's life.
        backend.simulatedStatus = .requiresApproval
        service.refresh()

        #expect(service.status == .requiresApproval)
    }

    @Test("Reading the status off the main actor really is off the main thread")
    func refreshOffMainStaysOffTheMainThread() async {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        await service.refreshOffMain()

        #expect(!backend.sawMainThread)
        #expect(backend.statusReads == 1)
    }

    @Test("Approval given in System Settings is picked up on the next refresh")
    func approvalIsPickedUp() async {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.statusAfterRegister = .requiresApproval
        let service = LoginItemService(backend: backend)
        #expect(await service.setEnabled(true) == .requiresApproval)
        // Awaiting approval is not a failure; it is a step the person takes.
        #expect(service.lastError == nil)

        backend.simulatedStatus = .enabled
        await service.refreshOffMain()

        #expect(service.status == .enabled)
        #expect(service.status.remediation == nil)
    }

    @Test("Turning off an item still awaiting approval withdraws it")
    func withdrawingWhileAwaitingApproval() async {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.statusAfterRegister = .requiresApproval
        let service = LoginItemService(backend: backend)
        await service.setEnabled(true)

        let achieved = await service.setEnabled(false)

        #expect(backend.unregisterCount == 1)
        #expect(achieved == .notRegistered)
        #expect(achieved.remediation == nil)
    }

    @Test("An unknown status names its code, so a report can say which", arguments: [7, -1])
    func unknownStatusNamesItsCode(code: Int) {
        #expect(
            LoginItemStatus.unknown(rawValue: code).remediation
                == "Login item status unavailable (code \(code))."
        )
    }
}

/// Records calls and lets a test script what the system does back — including
/// the approval path, which cannot be reproduced against real launchd.
///
/// Everything goes through the lock, the scripted knobs included: writes really
/// can overlap now, so a test that changed one mid-flight would be racing this
/// type rather than merely racing the service.
private final class RecordingBackend: LoginItemBackend, @unchecked Sendable {
    private struct State {
        var status: LoginItemStatus
        var registerCount = 0
        var unregisterCount = 0
        var statusReads = 0
        var sawMainThread = false
        var simulatedStatus: LoginItemStatus?
        var statusAfterRegister: LoginItemStatus = .enabled
        var nextRegisterError: (any Error)?
        var statusAfterFailedRegister: LoginItemStatus?
        var nextUnregisterError: (any Error)?
    }

    private let lock = NSLock()
    private var state: State

    init(initial: LoginItemStatus) {
        self.state = State(status: initial)
    }

    var registerCount: Int { lock.withLock { state.registerCount } }
    var unregisterCount: Int { lock.withLock { state.unregisterCount } }
    var statusReads: Int { lock.withLock { state.statusReads } }
    /// Whether any call so far arrived on the main thread — where a real one
    /// would stall the window for as long as launchd takes to answer.
    var sawMainThread: Bool { lock.withLock { state.sawMainThread } }

    /// Overrides the status entirely — stands in for the user changing it in
    /// System Settings while the app was in the background.
    var simulatedStatus: LoginItemStatus? {
        get { lock.withLock { state.simulatedStatus } }
        set { lock.withLock { state.simulatedStatus = newValue } }
    }

    /// What registering actually achieves; defaults to `.enabled`.
    var statusAfterRegister: LoginItemStatus {
        get { lock.withLock { state.statusAfterRegister } }
        set { lock.withLock { state.statusAfterRegister = newValue } }
    }

    /// If set, the next `register()` throws it and leaves the status alone.
    var nextRegisterError: (any Error)? {
        get { lock.withLock { state.nextRegisterError } }
        set { lock.withLock { state.nextRegisterError = newValue } }
    }

    /// If set, a failing `register()` still leaves the status as this — the
    /// system can refuse a request and change its mind about the item anyway.
    var statusAfterFailedRegister: LoginItemStatus? {
        get { lock.withLock { state.statusAfterFailedRegister } }
        set { lock.withLock { state.statusAfterFailedRegister = newValue } }
    }

    /// If set, the next `unregister()` throws it and leaves the status alone.
    var nextUnregisterError: (any Error)? {
        get { lock.withLock { state.nextUnregisterError } }
        set { lock.withLock { state.nextUnregisterError = newValue } }
    }

    var currentStatus: LoginItemStatus {
        lock.withLock {
            state.statusReads += 1
            noteThread()
            return state.simulatedStatus ?? state.status
        }
    }

    func register() throws {
        try lock.withLock {
            state.registerCount += 1
            noteThread()
            if let error = state.nextRegisterError {
                state.nextRegisterError = nil
                if let after = state.statusAfterFailedRegister { state.status = after }
                throw error
            }
            state.status = state.statusAfterRegister
        }
    }

    func unregister() throws {
        try lock.withLock {
            state.unregisterCount += 1
            noteThread()
            if let error = state.nextUnregisterError {
                state.nextUnregisterError = nil
                throw error
            }
            state.status = .notRegistered
        }
    }

    /// Called only from inside the lock.
    private func noteThread() {
        if Thread.isMainThread { state.sawMainThread = true }
    }
}

/// Takes long enough over each call for two overlapping writes to be visible,
/// which is how a real ServiceManagement call behaves and why they are not run
/// on the main actor.
private final class SlowBackend: LoginItemBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var status: LoginItemStatus = .notRegistered
    private var inFlight = 0
    private(set) var maximumInFlight = 0

    /// The status the backend was left in, whichever write got there last.
    var settledStatus: LoginItemStatus { lock.withLock { status } }

    var currentStatus: LoginItemStatus {
        work { $0 }
    }

    func register() throws {
        work { $0 = .enabled }
    }

    func unregister() throws {
        work { $0 = .notRegistered }
    }

    private func work<T>(_ body: (inout LoginItemStatus) -> T) -> T {
        lock.withLock {
            inFlight += 1
            maximumInFlight = max(maximumInFlight, inFlight)
        }
        Thread.sleep(forTimeInterval: 0.02)
        defer { lock.withLock { inFlight -= 1 } }
        return lock.withLock { body(&status) }
    }
}

/// Holds a write inside the backend until the test lets go, so a read can be
/// made to land in the middle of one.
private final class GatedBackend: LoginItemBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var state: LoginItemStatus = .notRegistered
    private var reads = 0
    private let entered: AsyncStream<Void>.Continuation
    private let held = DispatchSemaphore(value: 0)

    /// Yields once `register()` has begun and is waiting to be released.
    let registerStarted: AsyncStream<Void>

    init() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        self.registerStarted = stream
        self.entered = continuation
    }

    var statusReads: Int { lock.withLock { reads } }

    var currentStatus: LoginItemStatus {
        lock.withLock {
            reads += 1
            return state
        }
    }

    func register() throws {
        // Announced before blocking, so the test waits on the write being in
        // flight rather than on a length of time.
        entered.yield()
        held.wait()
        lock.withLock { state = .enabled }
    }

    func unregister() throws {
        lock.withLock { state = .notRegistered }
    }

    /// Lets the held write finish.
    func release() { held.signal() }
}
