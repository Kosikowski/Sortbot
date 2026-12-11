import Foundation
import PurchaseLaunch
import TidyApplication
import TidyFileSystem
import TidyIntelligence
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
import TidyWatch
import TidyWorkflow

/// Every system boundary the composition root plugs in, in one place.
///
/// Which set a launch gets is decided by the build, never by an argument: only
/// the Debug-Screenshots configuration compiles `screenshots()`, so no other
/// build can be talked into describing an invented Mac. A port added here fails
/// that configuration's build until it has a demo adapter too.
struct AppAdapters {
    /// Where the state file and the journal live.
    let stateDirectory: URL
    let homeDirectoryPath: String
    let scanner: any FolderScanning
    let mover: any FileMoving
    let materializer: any FileMaterializing
    let journal: any JournalStoring
    /// Built over the state store, which is where the grants are kept.
    let folderAccess: @Sendable (any BookmarkStoring) -> any FolderAccessing
    let bookmarks: any BookmarkMaking
    let finder: any FinderRevealing
    let folderChanges: any FolderChangeObserving
    let loginItems: any LoginItemBackend
    let reminders: any ReminderBackend
    let textExtractor: any DocumentTextExtracting
    /// Reads the two files of a name clash for the comparison.
    let inspector: any FileInspecting
    let categoriser: any FileCategorising
    let ruleSuggester: any RuleSuggesting
    let store: StoreLaunch

    @MainActor
    static func forThisLaunch() throws -> AppAdapters {
        #if SCREENSHOTS
        try screenshots()
        #else
        live()
        #endif
    }

    @MainActor
    static func live(directory: URL = ApplicationSupportLocation.directory()) -> AppAdapters {
        var purchaseEnvironment = ProcessInfo.processInfo.environment
        #if DEBUG
        purchaseEnvironment = StoreKitTestStore.launchEnvironment(purchaseEnvironment)
        #endif

        return AppAdapters(
            stateDirectory: directory,
            // The real home, not the sandbox container's: see `UserHome`.
            homeDirectoryPath: UserHome.path,
            scanner: FileSystemScanner(),
            mover: FileSystemMover(),
            materializer: CloudFileMaterializer(),
            journal: JournalStore(directory: directory),
            folderAccess: { SecurityScopedFolderAccess(store: $0) },
            bookmarks: SecurityScopedBookmarks(),
            finder: WorkspaceFinder(),
            folderChanges: FSEventsFolderObserver(),
            loginItems: SystemLoginItemBackend(),
            reminders: UserNotificationBackend(),
            textExtractor: VisionTextExtractor(),
            inspector: FileSystemInspector(),
            categoriser: FoundationModelsFileCategoriser(),
            ruleSuggester: FoundationModelsRuleSuggester(),
            store: StoreLaunch.make(
                catalogue: TidyProducts.catalogue,
                logger: OSPurchaseLogger(),
                environment: purchaseEnvironment
            )
        )
    }
}
