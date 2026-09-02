import Darwin
import Synchronization

/// Stops the process from silently downloading cloud placeholders.
///
/// Reading a dataless file materialises it — so a *preview* of a cloud-synced
/// Downloads folder could quietly pull gigabytes, which is the same breach of
/// trust as an unwanted move. With the policy off, touching a dataless file
/// fails with `EDEADLK` instead, which the scanner turns into a "skipped" badge.
/// Explicit downloads (`startDownloadingUbiquitousItem`) are unaffected.
///
/// Process-scoped on purpose: Swift concurrency hops threads freely, so a
/// thread-scoped policy would not reliably cover the work it is meant to guard.
public enum DatalessMaterialization {
    /// How many operations currently want implicit downloads off.
    ///
    /// Counted because the policy is process-wide and the operations that need
    /// it are not: without the count, the first preview to finish would turn
    /// downloading back on underneath every scan still running, and those scans
    /// would start pulling the placeholders they exist to leave alone.
    private static let requests = Mutex(0)

    @discardableResult
    public static func disableImplicitMaterialization() -> Bool {
        requests.withLock { count in
            guard count == 0 else {
                count += 1
                return true
            }
            guard setPolicy(IOPOL_MATERIALIZE_DATALESS_FILES_OFF) else { return false }
            count = 1
            return true
        }
    }

    @discardableResult
    public static func enableImplicitMaterialization() -> Bool {
        requests.withLock { count in
            guard count > 1 else {
                // Also the path for a call with no matching disable: the policy
                // is the process's, and leaving it off because the books do not
                // balance would strand every later read of a cloud file.
                guard setPolicy(IOPOL_MATERIALIZE_DATALESS_FILES_ON) else { return false }
                count = 0
                return true
            }
            count -= 1
            return true
        }
    }

    private static func setPolicy(_ policy: Int32) -> Bool {
        setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
            IOPOL_SCOPE_PROCESS,
            policy
        ) == 0
    }
}
