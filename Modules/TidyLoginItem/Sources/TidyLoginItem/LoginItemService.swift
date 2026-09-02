public import Foundation
internal import Observation
internal import os
@preconcurrency public import ServiceManagement

/// The login item's real state.
///
/// A local enum rather than `SMAppService.Status` so the UI never speaks
/// ServiceManagement, and so a future OS case cannot trap us.
public enum LoginItemStatus: Hashable, Sendable {
    case notRegistered
    case enabled
    /// Registered, but macOS is waiting for the user to approve it in System
    /// Settings. Reporting this as simply "off" is what leaves people stuck.
    case requiresApproval
    case notFound
    case unknown(rawValue: Int)

    public var isOn: Bool { self == .enabled }

    /// What the user has to do, when anything is required of them.
    public var remediation: String? {
        switch self {
        case .requiresApproval:
            localised("Approve TidyFolder in System Settings › General › Login Items.")
        case .notFound:
            localised("Move TidyFolder to your Applications folder to open it at login.")
        case let .unknown(rawValue):
            localised("Login item status unavailable (code \(rawValue)).")
        case .notRegistered, .enabled:
            nil
        }
    }
}

/// The seam that makes the state machine testable without registering a real
/// daemon with launchd.
public protocol LoginItemBackend: Sendable {
    var currentStatus: LoginItemStatus { get }
    func register() throws
    func unregister() throws
}

/// Nothing the user typed or opened: a login item failure is a launchd fault,
/// and the domain and code are what identify it.
private let log = Logger(
    subsystem: "com.mateuszkosikowski.TidyFolder.TidyLoginItem",
    category: "LoginItemService"
)

@MainActor
@Observable
public final class LoginItemService {
    public private(set) var status: LoginItemStatus
    /// Set instead of throwing: a toggle has nowhere useful to throw to, and a
    /// switch that silently springs back teaches the user nothing.
    public private(set) var lastError: String?

    private let backend: any LoginItemBackend

    /// Starts from a provisional status rather than asking the backend:
    /// `SMAppService.status` is a synchronous call to launchd that can take
    /// 50–200 ms on first use, which is not something to spend during launch.
    /// Call `refresh()` once the app is up.
    public init(backend: any LoginItemBackend = SystemLoginItemBackend()) {
        self.backend = backend
        self.status = .notRegistered
    }

    /// Re-reads the backend. Worth calling whenever the app comes to the
    /// foreground: ServiceManagement posts no notification when the user
    /// approves or revokes the login item in System Settings.
    public func refresh() {
        status = backend.currentStatus
    }

    public func refreshOffMain() async {
        let backend = self.backend
        status = await Task.detached(priority: .userInitiated) { backend.currentStatus }.value
    }

    /// The write still in flight, if any. Kept so the next one can queue behind
    /// it; the toggle is a button a person can press twice.
    @ObservationIgnored private var pendingWrite: Task<Outcome, Never>?

    /// Applies the request and reports what was actually achieved — which is not
    /// always what was asked, since macOS may require approval.
    ///
    /// Asynchronous for the same reason `refreshOffMain()` exists: every call
    /// below is a synchronous round-trip to launchd, and a toggle that spends
    /// two or three of them on the main actor freezes the window it lives in.
    /// Only the state the UI observes is set back here.
    ///
    /// Writes queue behind one another rather than overlapping. Being off the
    /// main actor is what makes that worth saying: two quick flips of the toggle
    /// would otherwise have two launchd calls in the air at once, and the switch
    /// would settle on whichever answered last instead of what was asked last.
    @discardableResult
    public func setEnabled(_ isEnabled: Bool) async -> LoginItemStatus {
        let backend = self.backend
        let inFlight = pendingWrite
        let write = Task.detached(priority: .userInitiated) {
            _ = await inFlight?.value
            return Self.apply(isEnabled, using: backend)
        }
        pendingWrite = write

        let outcome = await write.value
        status = outcome.status
        lastError = outcome.failure
        return status
    }

    /// One write's result, gathered while off the main actor so setting the
    /// observable state afterwards costs nothing.
    private struct Outcome: Sendable {
        let status: LoginItemStatus
        /// Carried rather than thrown, for `lastError` to show.
        let failure: String?
    }

    /// Runs entirely off the main actor.
    ///
    /// The status is read once to decide and once to see what the write actually
    /// achieved — the second read is the only way to learn that registering
    /// produced `.requiresApproval` rather than `.enabled`. When the item is
    /// already as asked, neither the write nor the second read happens.
    private nonisolated static func apply(
        _ isEnabled: Bool,
        using backend: any LoginItemBackend
    ) -> Outcome {
        let current = backend.currentStatus
        // Registering an already-enabled service throws, and so does removing an
        // item that is not there; both are already what was asked for.
        guard isEnabled ? current != .enabled : current != .notRegistered else {
            return Outcome(status: current, failure: nil)
        }

        do {
            if isEnabled {
                try backend.register()
            } else {
                try backend.unregister()
            }
            return Outcome(status: backend.currentStatus, failure: nil)
        } catch {
            let failure = error as NSError
            let action = isEnabled ? "register" : "unregister"
            log.error(
                "Login item \(action, privacy: .public) failed: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return Outcome(status: backend.currentStatus, failure: error.localizedDescription)
        }
    }
}

/// `@unchecked Sendable` because `SMAppService` carries no Sendable annotation,
/// though it is only a handle to a record kept by launchd.
public struct SystemLoginItemBackend: LoginItemBackend, @unchecked Sendable {
    private let service: SMAppService

    public init(service: SMAppService = .mainApp) {
        self.service = service
    }

    public var currentStatus: LoginItemStatus {
        switch service.status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .unknown(rawValue: service.status.rawValue)
        }
    }

    public func register() throws {
        try service.register()
    }

    public func unregister() throws {
        try service.unregister()
    }
}
