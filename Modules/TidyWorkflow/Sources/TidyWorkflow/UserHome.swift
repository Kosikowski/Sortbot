import Darwin
import Foundation

/// The user's home folder — the real one.
///
/// In a sandboxed process `homeDirectoryForCurrentUser` and `NSHomeDirectory()`
/// both answer with the app's container (`~/Library/Containers/<id>/Data`).
/// The folder guardrails were built from that, so dropping the real home or
/// `~/Library` was never refused: no folder a person can pick is inside the
/// container. The password database is not rewritten by the sandbox, so it is
/// asked first.
public enum UserHome {
    public static var path: String {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            let path = String(cString: directory)
            if !path.isEmpty { return path }
        }
        return outsideContainer(FileManager.default.homeDirectoryForCurrentUser.path)
    }

    /// The home a container path sits in, or the path as it is when it is not
    /// a container's. Only reached when the password database had no answer.
    public static func outsideContainer(_ path: String) -> String {
        guard let range = path.range(of: "/Library/Containers/") else { return path }
        return String(path[..<range.lowerBound])
    }
}
