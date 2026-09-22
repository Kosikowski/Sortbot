internal import Foundation
public import Observation
public import TidyApplication
public import TidyDomain

/// One watched folder, as the menu bar shows it.
public struct WatchedFolderStatus: Identifiable, Hashable, Sendable {
    public let id: FolderID
    public let displayName: String
    public let readyCount: Int
    public let waitingCount: Int
    /// True when the folder could not be read at all. The counts beside it are
    /// then the last ones that were true, not a claim about the folder now.
    public let hasLostAccess: Bool

    /// A folder nobody can currently read offers nothing, whatever it had
    /// waiting the last time anyone could look. Without this the menu bar would
    /// badge a count it can no longer stand behind and offer a preview that can
    /// only fail.
    public var isReady: Bool { !hasLostAccess && readyCount > 0 }

    /// Built from what the watch service reports, rather than restated field by
    /// field at the call site. Two hand-written copies of one mapping is how the
    /// menu bar came to drop `hasLostAccess` and badge a folder it could no
    /// longer read.
    public init(watch status: WatchStatus) {
        self.init(
            id: status.folderID,
            displayName: status.displayName,
            readyCount: status.readyCount,
            waitingCount: status.waitingCount,
            hasLostAccess: status.hasLostAccess
        )
    }

    public init(
        id: FolderID,
        displayName: String,
        readyCount: Int,
        waitingCount: Int,
        hasLostAccess: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.readyCount = readyCount
        self.waitingCount = waitingCount
        self.hasLostAccess = hasLostAccess
    }

    /// What the row says. Deliberately states the waiting files too, so a folder
    /// with nothing ready does not look like a folder with nothing in it.
    public var summary: String {
        guard !hasLostAccess else {
            // Said plainly: silence here reads as a folder where nothing is
            // happening, which is the one thing it is not.
            return localised("Tidy Folders can no longer open this folder")
        }

        return switch (readyCount, waitingCount) {
        case (0, 0):
            localised("Nothing waiting")
        case (0, let waiting):
            localised("\(waiting) files still settling")
        case (let ready, 0):
            localised("\(ready) files ready")
        case (let ready, let waiting):
            localised("\(ready) ready, \(waiting) still settling")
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
        let files = localised("\(total) files")
        return ready.count == 1
            ? localised("\(files) ready in \(ready[0].displayName)")
            : localised("\(total) files ready across \(ready.count) folders")
    }
}
