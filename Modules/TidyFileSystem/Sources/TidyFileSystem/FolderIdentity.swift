public import Foundation

/// A directory's identity on its volume: the volume's UUID and the directory's
/// file number on it.
///
/// A path names where a folder is; this names the folder. It stays the same
/// when the folder is renamed or moved within its volume, which is what lets a
/// folder handed over again at a new path be recognised as the one already
/// remembered — rules, watch and all. `nil` where the volume offers no UUID or
/// no file number, as some network volumes do; those are matched by path.
public enum FolderIdentity {
    public static func of(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .fileIdentifierKey]),
              let volume = values.volumeUUIDString,
              let file = values.fileIdentifier
        else { return nil }
        return "\(volume):\(file)"
    }
}
