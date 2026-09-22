public import Foundation
public import TidyApplication

/// Pulls cloud placeholders down before they are moved.
///
/// Uses the explicit download request, which works regardless of the process's
/// materialisation policy — that policy only blocks *implicit* downloads caused
/// by reading a file (see `DatalessMaterialization`).
public struct CloudFileMaterializer: FileMaterializing {
    private let pollInterval: Duration

    public init(pollInterval: Duration = .milliseconds(250)) {
        self.pollInterval = pollInterval
    }

    public func materialize(
        _ relativePaths: [String],
        under root: URL,
        timeout: Duration
    ) async -> Set<String> {
        // The requests and the checks are blocking calls, one per file, so they
        // run off the cooperative pool as the scanner's and the mover's do. Only
        // the wait between checks stays here, where sleeping holds no thread.
        let requested = (try? await BlockingWork.run { Self.request(relativePaths, under: root) })
            ?? (downloaded: [], pending: [])
        var downloaded = requested.downloaded
        var pending = requested.pending

        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !pending.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: pollInterval)
            if Task.isCancelled { break }

            let waiting = pending
            let arrived = (try? await BlockingWork.run { Self.arrived(waiting, under: root) }) ?? []
            pending.subtract(arrived)
            downloaded.formUnion(arrived)
        }

        // Whatever is still pending never arrived: the caller must not move it
        // and claim it was downloaded.
        return downloaded
    }

    /// Asks for every file not already here, and says which ones that was.
    private static func request(
        _ relativePaths: [String],
        under root: URL
    ) -> (downloaded: Set<String>, pending: Set<String>) {
        let fileManager = FileManager()
        var pending: Set<String> = []
        var downloaded: Set<String> = []

        for relativePath in relativePaths {
            let url = root.appending(path: relativePath, directoryHint: .notDirectory)
            if isDownloaded(url) {
                downloaded.insert(relativePath)
                continue
            }
            // A file we cannot even ask for is not going to arrive; leave it out
            // rather than waiting the full timeout for it.
            if (try? fileManager.startDownloadingUbiquitousItem(at: url)) != nil {
                pending.insert(relativePath)
            }
        }
        return (downloaded, pending)
    }

    private static func arrived(_ pending: Set<String>, under root: URL) -> Set<String> {
        pending.filter {
            isDownloaded(root.appending(path: $0, directoryHint: .notDirectory))
        }
    }

    private static func isDownloaded(_ url: URL) -> Bool {
        // A file that is not there is not "downloaded" — without this check a
        // vanished file reports as ready, because it is also not a cloud item.
        guard FileManager().fileExists(atPath: url.path) else { return false }

        guard let values = try? url.resourceValues(
            forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        ) else {
            return false
        }
        // Not a cloud item at all: its contents are already local.
        guard values.isUbiquitousItem == true else { return true }

        switch values.ubiquitousItemDownloadingStatus {
        case .some(.current), .some(.downloaded):
            return true
        default:
            return false
        }
    }
}
