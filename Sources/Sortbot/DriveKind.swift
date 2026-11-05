import Foundation

/// What kind of drive a remembered folder is on.
enum DriveKind {
    /// Only paths under `/Volumes` are asked about, so reading settings never
    /// waits on the file system for an ordinary folder. A drive that cannot be
    /// asked, unplugged for instance, is not said to be a network drive.
    static func isNetwork(path: String) -> Bool {
        guard path.lowercased().hasPrefix("/volumes/") else { return false }
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsLocalKey])
        return values?.volumeIsLocal == false
    }
}
