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
    /// Whether the folder could be read. Anything but `readable` means the
    /// counts beside it are the last ones that were true, not a claim about the
    /// folder now.
    public let condition: WatchStatus.Condition

    /// A folder nobody can currently read offers nothing, whatever it had
    /// waiting the last time anyone could look. Without this the menu bar would
    /// badge a count it can no longer stand behind and offer a preview that can
    /// only fail.
    public var isReady: Bool { condition == .readable && readyCount > 0 }

    /// Built from what the watch service reports, rather than restated field by
    /// field at the call site. Two hand-written copies of one mapping is how the
    /// menu bar came to drop whether a folder could be read, and badge one it
    /// could not.
    public init(watch status: WatchStatus) {
        self.init(
            id: status.folderID,
            displayName: status.displayName,
            readyCount: status.readyCount,
            waitingCount: status.waitingCount,
            condition: status.condition
        )
    }

    public init(
        id: FolderID,
        displayName: String,
        readyCount: Int,
        waitingCount: Int,
        condition: WatchStatus.Condition = .readable
    ) {
        self.id = id
        self.displayName = displayName
        self.readyCount = readyCount
        self.waitingCount = waitingCount
        self.condition = condition
    }

    /// What the row says. Deliberately states the waiting files too, so a folder
    /// with nothing ready does not look like a folder with nothing in it.
    public var summary: String {
        // Said plainly when the folder cannot be read: silence here reads as a
        // folder where nothing is happening, which is the one thing it is not.
        // And said apart, because each asks something different of the person
        // reading it — open the folder again, plug the disk back in, or take
        // the folder back out of the Trash.
        switch condition {
        case .readable:
            break
        case .accessLost:
            return localised("Sortbot can no longer open this folder")
        case .outOfReach:
            return localised("Waiting for its disk to be connected")
        case .refused(.inTrash):
            return localised("This folder is in the Trash")
        case .refused:
            return localised("Sortbot can't sort this folder where it is now")
        case .destinationUnavailable:
            return localised("Sortbot can't reach the folder it files into")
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

/// One folder the menu bar lists: a recent one, a watched one, or both.
public struct MenuBarFolder: Identifiable, Hashable, Sendable {
    public let id: FolderID
    public let displayName: String
    /// What watching reports about it; nil for a folder nobody is watching.
    public let status: WatchedFolderStatus?
    public let hasLostAccess: Bool

    /// The line under the name. A folder that is not watched has no count to
    /// give, so it says nothing unless it can no longer be opened.
    public var summary: String? {
        if let status { return status.summary }
        return hasLostAccess ? localised("Sortbot can no longer open this folder") : nil
    }

    /// Whether the row offers a preview. A watched folder does only when
    /// something is ready, as it always has; one that is not watched has
    /// never been counted, so a fresh look is always worth offering — unless
    /// it could only fail.
    public var offersPreview: Bool {
        if let status { return status.isReady }
        return !hasLostAccess
    }
}

@MainActor
@Observable
public final class MenuBarViewModel {
    public private(set) var statuses: [WatchedFolderStatus] = []
    /// Most recently used first, as the window's chips order them.
    public private(set) var recentFolders: [RecentFolder] = []

    /// How many recent folders the menu bar lists.
    public static let recentFolderLimit = 3

    public init(statuses: [WatchedFolderStatus] = [], recentFolders: [RecentFolder] = []) {
        self.statuses = statuses
        self.recentFolders = recentFolders
    }

    public func update(_ statuses: [WatchedFolderStatus]) {
        self.statuses = statuses
    }

    public func updateRecentFolders(_ folders: [RecentFolder]) {
        recentFolders = folders
    }

    /// The rows: the most recent folders, with what watching says about each,
    /// then any watched folder that is not among them — a folder with files
    /// ready must not drop off the menu for not having been opened lately,
    /// while the icon is badged for it.
    public var folders: [MenuBarFolder] {
        let statusByID = Dictionary(statuses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = recentFolders.prefix(Self.recentFolderLimit).map { folder in
            MenuBarFolder(
                id: folder.id,
                displayName: folder.displayName,
                status: statusByID[folder.id],
                hasLostAccess: folder.hasLostAccess
            )
        }
        let listed = Set(recent.map(\.id))
        let watched = statuses.filter { !listed.contains($0.id) }.map { status in
            MenuBarFolder(
                id: status.id,
                displayName: status.displayName,
                status: status,
                hasLostAccess: status.condition == .accessLost
            )
        }
        return recent + watched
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
        // One counted sentence each, never a counted noun put into another
        // sentence: Polish says "ready" in the count's own form — 1 plik
        // gotowy, 3 pliki gotowe, 5 plików gotowych — which a sentence holding
        // "%@" cannot know.
        return ready.count == 1
            ? localised("\(total) files ready in \(ready[0].displayName)")
            : localised("\(total) files ready across \(ready.count) folders")
    }
}
