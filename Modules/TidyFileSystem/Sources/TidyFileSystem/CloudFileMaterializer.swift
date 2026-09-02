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
        let fileManager = FileManager()
        var pending: Set<String> = []
        var downloaded: Set<String> = []

        for relativePath in relativePaths {
            let url = root.appending(path: relativePath, directoryHint: .notDirectory)
            if Self.isDownloaded(url) {
                downloaded.insert(relativePath)
                continue
            }
            // A file we cannot even ask for is not going to arrive; leave it out
            // rather than waiting the full timeout for it.
            if (try? fileManager.startDownloadingUbiquitousItem(at: url)) != nil {
                pending.insert(relativePath)
            }
        }

        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !pending.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: pollInterval)
            if Task.isCancelled { break }

            for relativePath in pending {
                let url = root.appending(path: relativePath, directoryHint: .notDirectory)
                if Self.isDownloaded(url) {
                    pending.remove(relativePath)
                    downloaded.insert(relativePath)
                }
            }
        }

        // Whatever is still pending never arrived: the caller must not move it
        // and claim it was downloaded.
        return downloaded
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
