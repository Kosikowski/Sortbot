public import Bookmarks
public import Foundation
import TidyApplication

/// Turns a URL the system just handed over into bookmark bytes that outlive
/// the launch.
///
/// Mint only from grants — URLs the user handed over through a panel, a drop or
/// the Finder: a constructed `URL(fileURLWithPath:)` carries no access to
/// preserve.
public struct FolderGrants: Sendable {
    /// The kind every stored folder bookmark is, and has always been:
    /// security-scoped, read-write, resolvable only by this app. Named rather
    /// than left to the service's default, which would change with the sandbox
    /// and leave `state.json` holding bytes the next launch reads as another kind.
    public static let kind = BookmarkKind.appScoped(.readWrite)

    private let service: BookmarkService

    public init(service: BookmarkService = BookmarkService()) {
        self.service = service
    }

    /// Mints a bookmark for the grant, then gives the grant back.
    ///
    /// The grant's origin decides the balancing: a URL the system started
    /// access for is stopped once, and one it did not is started only around
    /// the mint. Given back whether or not the mint worked, so a failed drop
    /// does not leak a scope toward the system's cap.
    ///
    /// Throws the system's own error when there is one, since that is what
    /// reads well to the person who handed the folder over, and a
    /// ``FolderGrantError`` when there is not.
    public func makeBookmark(for grant: Grant) async throws -> Data {
        defer { service.relinquish(grant) }
        do {
            return try await service.create(for: grant, kind: Self.kind).rawValue
        } catch {
            switch error.failure {
            case .cancelled:
                throw CancellationError()
            case .volumeUnavailable, .timedOut:
                throw FolderGrantError.unreachable
            default:
                throw error.underlying ?? FolderGrantError.notKept
            }
        }
    }

    /// Gives back a grant that will not be kept, such as the other folders of
    /// a multi-folder drop.
    public func relinquish(_ grant: Grant) {
        service.relinquish(grant)
    }
}
