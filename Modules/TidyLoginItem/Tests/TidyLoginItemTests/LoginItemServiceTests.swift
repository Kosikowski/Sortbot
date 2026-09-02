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
    func enableRegisters() {
        let backend = RecordingBackend(initial: .notRegistered)
        let service = LoginItemService(backend: backend)

        let achieved = service.setEnabled(true)

        #expect(backend.registerCount == 1)
        #expect(achieved == .enabled)
        #expect(service.status == .enabled)
        #expect(service.lastError == nil)
    }

    @Test("Disabling unregisters")
    func disableUnregisters() {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        let achieved = service.setEnabled(false)

        #expect(backend.unregisterCount == 1)
        #expect(achieved == .notRegistered)
    }

    @Test("Enabling an already-enabled item does not register twice")
    func enableIsIdempotent() {
        let backend = RecordingBackend(initial: .enabled)
        let service = LoginItemService(backend: backend)

        service.setEnabled(true)

        #expect(backend.registerCount == 0)
        #expect(service.status == .enabled)
    }

    @Test("Disabling an unregistered item does nothing")
    func disableIsIdempotent() {
        let backend = RecordingBackend(initial: .notRegistered)
        let service = LoginItemService(backend: backend)

        service.setEnabled(false)

        #expect(backend.unregisterCount == 0)
    }

    @Test("An item awaiting approval is reported as such, never as plain 'off'")
    func requiresApprovalIsVisible() {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.statusAfterRegister = .requiresApproval
        let service = LoginItemService(backend: backend)

        let achieved = service.setEnabled(true)

        #expect(achieved == .requiresApproval)
        #expect(!achieved.isOn)
        #expect(achieved.remediation?.contains("System Settings") == true)
    }

    @Test("A registration failure is captured rather than thrown, and status stays truthful")
    func registerFailureIsCaptured() {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.nextRegisterError = NSError(
            domain: "Test",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "registration refused"]
        )
        let service = LoginItemService(backend: backend)

        let achieved = service.setEnabled(true)

        #expect(service.lastError == "registration refused")
        #expect(achieved == .notRegistered)
        #expect(service.status == .notRegistered)
    }

    @Test("A later success clears the previous error")
    func successClearsError() {
        let backend = RecordingBackend(initial: .notRegistered)
        backend.nextRegisterError = NSError(domain: "Test", code: 1)
        let service = LoginItemService(backend: backend)
        service.setEnabled(true)
        #expect(service.lastError != nil)

        service.setEnabled(true)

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
    }
}

/// Records calls and lets a test script what the system does back — including
/// the approval path, which cannot be reproduced against real launchd.
private final class RecordingBackend: LoginItemBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var status: LoginItemStatus

    private(set) var registerCount = 0
    private(set) var unregisterCount = 0
    private(set) var statusReads = 0

    /// Overrides the status entirely — stands in for the user changing it in
    /// System Settings while the app was in the background.
    var simulatedStatus: LoginItemStatus?
    /// What registering actually achieves; defaults to `.enabled`.
    var statusAfterRegister: LoginItemStatus = .enabled
    /// If set, the next `register()` throws it and leaves the status alone.
    var nextRegisterError: (any Error)?

    init(initial: LoginItemStatus) {
        self.status = initial
    }

    var currentStatus: LoginItemStatus {
        lock.withLock {
            statusReads += 1
            return simulatedStatus ?? status
        }
    }

    func register() throws {
        try lock.withLock {
            registerCount += 1
            if let error = nextRegisterError {
                nextRegisterError = nil
                throw error
            }
            status = statusAfterRegister
        }
    }

    func unregister() throws {
        lock.withLock {
            unregisterCount += 1
            status = .notRegistered
        }
    }
}
