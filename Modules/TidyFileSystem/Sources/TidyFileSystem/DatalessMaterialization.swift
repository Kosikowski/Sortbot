import Darwin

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
    @discardableResult
    public static func disableImplicitMaterialization() -> Bool {
        setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
            IOPOL_SCOPE_PROCESS,
            IOPOL_MATERIALIZE_DATALESS_FILES_OFF
        ) == 0
    }

    @discardableResult
    public static func enableImplicitMaterialization() -> Bool {
        setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
            IOPOL_SCOPE_PROCESS,
            IOPOL_MATERIALIZE_DATALESS_FILES_ON
        ) == 0
    }
}
