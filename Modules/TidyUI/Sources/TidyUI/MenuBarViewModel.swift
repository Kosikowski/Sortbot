internal import Foundation
public import Observation
public import TidyDomain

/// One watched folder, as the menu bar shows it.
public struct WatchedFolderStatus: Identifiable, Hashable, Sendable {
    public let id: FolderID
    public let displayName: String
    public let readyCount: Int
    public let waitingCount: Int

    public var isReady: Bool { readyCount > 0 }

    public init(id: FolderID, displayName: String, readyCount: Int, waitingCount: Int) {
        self.id = id
        self.displayName = displayName
        self.readyCount = readyCount
        self.waitingCount = waitingCount
    }

    /// What the row says. Deliberately states the waiting files too, so a folder
    /// with nothing ready does not look like a folder with nothing in it.
    public var summary: String {
        switch (readyCount, waitingCount) {
        case (0, 0):
            "Nothing waiting"
        case (0, let waiting):
            waiting == 1 ? "1 file still settling" : "\(waiting) files still settling"
        case (let ready, 0):
            ready == 1 ? "1 file ready" : "\(ready) files ready"
        case (let ready, let waiting):
            "\(ready) ready, \(waiting) still settling"
        }
    }
}

@MainActor
@Observable
public final class MenuBarViewModel {
    public private(set) var statuses: [WatchedFolderStatus] = []

    public init(statuses: [WatchedFolderStatus] = []) {
        self.statuses = statuses
    }

    public func update(_ statuses: [WatchedFolderStatus]) {
        self.statuses = statuses
    }

    public var isWatching: Bool {
        !statuses.isEmpty
    }

    /// True when at least one folder has files past their grace period — the
    /// only thing worth badging the menu bar icon for.
    public var hasWorkReady: Bool {
        statuses.contains { $0.isReady }
    }

    public var badgeSummary: String? {
        let ready = statuses.filter(\.isReady)
        guard !ready.isEmpty else { return nil }

        let total = ready.reduce(0) { $0 + $1.readyCount }
        let files = total == 1 ? "1 file" : "\(total) files"
        return ready.count == 1
            ? "\(files) ready in \(ready[0].displayName)"
            : "\(files) ready across \(ready.count) folders"
    }
}
