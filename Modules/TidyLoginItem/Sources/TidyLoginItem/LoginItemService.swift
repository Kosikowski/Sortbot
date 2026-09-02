public import Foundation
internal import Observation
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

    /// Applies the request and reports what was actually achieved — which is not
    /// always what was asked, since macOS may require approval.
    @discardableResult
    public func setEnabled(_ isEnabled: Bool) -> LoginItemStatus {
        do {
            if isEnabled {
                // Registering an already-enabled service throws; that is success.
                if backend.currentStatus != .enabled {
                    try backend.register()
                }
            } else if backend.currentStatus != .notRegistered {
                try backend.unregister()
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }

        refresh()
        return status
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
