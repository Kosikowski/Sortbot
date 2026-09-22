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
            localised("Approve Tidy Folders in System Settings › General › Login Items.")
        case .notFound:
            localised("Move Tidy Folders to your Applications folder to open it at login.")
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

    /// Re-reads the backend on the calling actor, blocking it for as long as
    /// launchd takes. Worth calling whenever the app comes to the foreground:
    /// ServiceManagement posts no notification when the user approves or revokes
    /// the login item in System Settings.
    ///
    /// Stands aside while queued work is in flight. Being synchronous it cannot
    /// take its turn in the queue, and reading over the top of a write in
    /// progress would report the state from the middle of it — a state the
    /// operation itself is about to replace with a truthful one anyway.
    public func refresh() {
        guard unsettledOperations == 0 else { return }
        status = backend.currentStatus
    }

    /// Re-reads the backend without blocking the main actor, taking its turn
    /// behind whatever is already queued.
    public func refreshOffMain() async {
        await enqueue { .read($0.currentStatus) }
    }

    /// Applies the request and reports what that particular request achieved —
    /// which is not always what was asked, since macOS may require approval.
    ///
    /// Asynchronous for the same reason `refreshOffMain()` is: every call it
    /// makes is a synchronous round-trip to launchd, and a toggle that spends
    /// two or three of them on the main actor freezes the window it lives in.
    @discardableResult
    public func setEnabled(_ isEnabled: Bool) async -> LoginItemStatus {
        await enqueue { Self.write(isEnabled, using: $0) }.status
    }

    /// The last operation queued, so the next one can wait for it.
    @ObservationIgnored private var lastOperation: Task<Outcome, Never>?
    /// Queued operations that have yet to settle, which is what tells the
    /// synchronous `refresh()` to stand aside.
    @ObservationIgnored private var unsettledOperations = 0

    /// Runs `work` against the backend off the main actor, behind everything
    /// already queued, and settles the observable state with what it found.
    ///
    /// Reads and writes share one queue. Two launchd calls in the air at once is
    /// the thing to avoid — a person can press the switch twice, and the app can
    /// come to the foreground mid-flip — and whichever answered last would win
    /// rather than whichever was asked last.
    ///
    /// The state is settled *inside* the operation rather than after awaiting
    /// it. That is what makes the order a fact rather than a hope: an operation
    /// is not finished, and so the next one cannot start, until its answer is
    /// already on screen. Settling in the caller instead would leave the order
    /// to whenever each caller's continuation happened to be run.
    @discardableResult
    private func enqueue(
        _ work: @escaping @Sendable (any LoginItemBackend) -> Outcome
    ) async -> Outcome {
        let backend = self.backend
        let previous = lastOperation
        unsettledOperations += 1

        let operation = Task.detached(priority: .userInitiated) { [weak self] in
            _ = await previous?.value
            let outcome = work(backend)
            await self?.settle(outcome)
            return outcome
        }
        lastOperation = operation

        return await operation.value
    }

    private func settle(_ outcome: Outcome) {
        unsettledOperations -= 1
        status = outcome.status
        // A read has nothing to say about the last write's error, so it leaves
        // it standing.
        if case let .write(_, failure) = outcome {
            lastError = failure
        }
    }

    /// What one queued operation found: the status it left behind and, for a
    /// write, whatever the write had to say for itself.
    private enum Outcome: Sendable {
        case read(LoginItemStatus)
        /// `failure` is `nil` when the write went through; it is carried rather
        /// than thrown, for `lastError` to show.
        case write(status: LoginItemStatus, failure: String?)

        var status: LoginItemStatus {
            switch self {
            case let .read(status): status
            case let .write(status, _): status
            }
        }
    }

    /// Runs entirely off the main actor.
    ///
    /// The status is read once to decide and once to see what the write actually
    /// achieved — the second read is the only way to learn that registering
    /// produced `.requiresApproval` rather than `.enabled`. When the item is
    /// already as asked, neither the write nor the second read happens.
    private nonisolated static func write(
        _ isEnabled: Bool,
        using backend: any LoginItemBackend
    ) -> Outcome {
        let current = backend.currentStatus
        // Registering an already-enabled service throws, and so does removing an
        // item that is not there; both are already what was asked for.
        guard isEnabled ? current != .enabled : current != .notRegistered else {
            return .write(status: current, failure: nil)
        }

        do {
            if isEnabled {
                try backend.register()
            } else {
                try backend.unregister()
            }
            return .write(status: backend.currentStatus, failure: nil)
        } catch {
            let failure = error as NSError
            let action = isEnabled ? "register" : "unregister"
            log.error(
                "Login item \(action, privacy: .public) failed: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return .write(status: backend.currentStatus, failure: error.localizedDescription)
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
