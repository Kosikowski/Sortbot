internal import Foundation

/// Something worth knowing before tidying a folder, which is not a reason to
/// refuse it.
///
/// The counterpart to `ProtectedLocationPolicy`, and deliberately weaker: those
/// are folders macOS needs left alone, so the app says no. These are folders the
/// user may perfectly well want tidied — it is their project — where deciding
/// for them would be presumptuous and saying nothing would be negligent.
public enum TidyCaution: Hashable, Sendable, Codable {
    /// The folder is a working directory another application builds from, where
    /// a file's place in the folder is part of how the project works.
    case holdsAProject(name: String)
}

/// Notices a folder that is another application's working directory.
public enum ProjectFolderPolicy {
    /// What marks a folder as somewhere a tool builds from.
    ///
    /// Deliberately short. Every entry costs a warning on folders that did not
    /// need one, and a warning nobody needs is one everybody learns to click
    /// past — which would cost the warnings that matter.
    static let projectExtensions: Set<String> = ["xcodeproj", "xcworkspace"]

    /// The caution a folder's contents earn, if any.
    ///
    /// The root only. A project sitting somewhere inside a Downloads folder is
    /// not what the user is about to rearrange, and warning about it would be
    /// exactly the noise that stops a warning meaning anything.
    ///
    /// Given every candidate the scan produced, not the plan's: a project is a
    /// package, and whether a package is eligible to be *moved* has nothing to
    /// do with whether its presence is worth mentioning.
    public static func caution(for candidates: [FileCandidate]) -> TidyCaution? {
        for candidate in candidates
        where RelativePath.parent(of: candidate.relativePath).isEmpty {
            let extensionName = RelativePath.pathExtension(of: candidate.name).lowercased()
            guard projectExtensions.contains(extensionName) else { continue }
            return .holdsAProject(name: candidate.name)
        }
        return nil
    }
}
