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
    /// Stops this process downloading a cloud placeholder just because
    /// something read it.
    ///
    /// Set once, at launch, and never unset — which is why there is no count
    /// here any more. It used to be a bracketed pair with a request count, so
    /// two overlapping operations could each ask for it and the second would
    /// not turn downloading back on under the first. Nothing ever bracketed it:
    /// the app wants this off for the life of the process, and the one thing
    /// that downloads on purpose — `CloudFileMaterializer` — asks explicitly
    /// through `startDownloadingUbiquitousItem`, which the policy does not
    /// touch. A count nothing counts is a correctness argument for a use that
    /// does not exist.
    @discardableResult
    public static func preventImplicitMaterialization() -> Bool {
        setPolicy(IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    /// Puts the policy back.
    ///
    /// Internal: no part of the app wants implicit downloads on, and offering
    /// that publicly would invite exactly the bracketing this no longer
    /// supports. It exists so a test can leave the process as it found it.
    @discardableResult
    static func allowImplicitMaterialization() -> Bool {
        setPolicy(IOPOL_MATERIALIZE_DATALESS_FILES_ON)
    }

    private static func setPolicy(_ policy: Int32) -> Bool {
        setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
            IOPOL_SCOPE_PROCESS,
            policy
        ) == 0
    }
}
