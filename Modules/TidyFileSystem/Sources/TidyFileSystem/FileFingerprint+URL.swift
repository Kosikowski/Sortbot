internal import Foundation
internal import TidyDomain

extension FileFingerprint {
    static let resourceKeys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]

    /// Read the same way when a destination is listed and when a replace is
    /// about to happen, so two readings of an untouched file always agree.
    init?(of url: URL) {
        guard let values = try? url.resourceValues(forKeys: Self.resourceKeys),
              let modifiedAt = values.contentModificationDate
        else { return nil }
        self.init(size: Int64(values.fileSize ?? -1), modifiedAt: modifiedAt)
    }
}
