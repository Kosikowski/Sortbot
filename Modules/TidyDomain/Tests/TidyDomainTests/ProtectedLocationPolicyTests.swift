import Testing
@testable import TidyDomain

@Suite("ProtectedLocationPolicy")
struct ProtectedLocationPolicyTests {
    private let policy = ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester")

    @Test("The folders people actually tidy are allowed")
    func allowsOrdinaryFolders() {
        #expect(policy.allows(path: "/Users/tester/Downloads"))
        #expect(policy.allows(path: "/Users/tester/Desktop"))
        #expect(policy.allows(path: "/Users/tester/Documents/Inbox"))
        #expect(policy.allows(path: "/Volumes/Backup/Scans"))
    }

    @Test("Volume and home roots are refused")
    func refusesRoots() {
        #expect(policy.rejectionReason(forPath: "/") == .volumeRoot)
        #expect(policy.rejectionReason(forPath: "/Volumes/Backup") == .volumeRoot)
        #expect(policy.rejectionReason(forPath: "/Users/tester") == .homeRoot)
    }

    @Test("A trailing separator does not defeat the check")
    func normalisesTrailingSeparator() {
        #expect(policy.rejectionReason(forPath: "/Users/tester/") == .homeRoot)
    }

    @Test(
        "System trees are refused",
        arguments: ["/System/Library", "/usr/local", "/bin", "/private/var", "/Applications"]
    )
    func refusesSystemLocations(path: String) {
        #expect(!policy.allows(path: path))
    }

    @Test("Library folders are refused, at the root and in the home directory")
    func refusesLibrary() {
        #expect(policy.rejectionReason(forPath: "/Library/Fonts") == .libraryFolder)
        #expect(policy.rejectionReason(forPath: "/Users/tester/Library/Caches") == .libraryFolder)
    }

    @Test("Packages are refused, whether targeted directly or from within")
    func refusesPackages() {
        #expect(policy.rejectionReason(forPath: "/Users/tester/Tool.app") == .insideAPackage)
        #expect(
            policy.rejectionReason(forPath: "/Users/tester/Pictures/My.photoslibrary/originals")
                == .insideAPackage
        )
    }

    @Test("The user's own Applications folder is a system location, not a library")
    func homeApplicationsIsASystemLocation() {
        // It holds applications, exactly as "/Applications" does. Telling the
        // user it is their Library would simply be untrue.
        #expect(policy.rejectionReason(forPath: "/Users/tester/Applications") == .systemLocation)
        #expect(
            policy.rejectionReason(forPath: "/Users/tester/Applications/Utilities")
                == .systemLocation
        )
    }

    @Test(
        "Case does not defeat the guard, because the volume ignores it too",
        arguments: [
            ("/system/library", ProtectedLocationReason.systemLocation),
            ("/LIBRARY/Fonts", .libraryFolder),
            ("/USERS/TESTER", .homeRoot),
            ("/Users/Tester/library/Caches", .libraryFolder),
            ("/users/tester/applications", .systemLocation),
            ("/Users/tester/TOOL.APP", .insideAPackage),
            ("/VOLUMES/Backup", .volumeRoot)
        ]
    )
    func comparisonIgnoresCase(path: String, reason: ProtectedLocationReason) {
        #expect(policy.rejectionReason(forPath: path) == reason)
    }

    @Test("Case-folding does not turn an ordinary folder into a protected one")
    func caseFoldingDoesNotOvermatch() {
        #expect(policy.allows(path: "/Users/tester/librarynotes"))
        #expect(policy.allows(path: "/Users/tester/APPLICATIONS NOTES"))
    }

    @Test("A similarly named folder is not mistaken for a protected one")
    func prefixMatchingIsComponentWise() {
        #expect(policy.allows(path: "/Users/tester/LibraryNotes"))
        #expect(policy.allows(path: "/Users/tester2"))
    }

    /// The entry was "/Volumes/com.apple", matched as a path ancestor — which
    /// wants "/Volumes/com.apple/" and so matched none of the volumes it names.
    /// They are called `com.apple.TimeMachine.localsnapshots` and friends.
    @Test(
        "A volume macOS keeps for itself is refused at any depth",
        arguments: [
            "/Volumes/com.apple.TimeMachine.localsnapshots",
            "/Volumes/com.apple.TimeMachine.localsnapshots/Backups.backupdb",
            "/Volumes/com.apple.TimeMachine.localsnapshots/Data/Users/tester/Downloads"
        ]
    )
    func appleVolumesAreRefused(path: String) {
        #expect(policy.rejectionReason(forPath: path) != nil)
    }

    @Test("A volume macOS keeps for itself is known in any case")
    func appleVolumesIgnoreCase() {
        #expect(
            policy.rejectionReason(forPath: "/VOLUMES/COM.APPLE.TimeMachine.localsnapshots/Data")
                == .systemLocation
        )
    }

    @Test(
        "Every system tree is refused from its root down, and says which kind it is",
        arguments: [
            ("/System", ProtectedLocationReason.systemLocation),
            ("/Library", .libraryFolder),
            ("/private", .systemLocation),
            ("/usr", .systemLocation),
            ("/bin", .systemLocation),
            ("/sbin", .systemLocation),
            ("/opt/homebrew", .systemLocation),
            ("/cores", .systemLocation),
            ("/Network/Servers", .systemLocation),
            ("/Applications/Utilities", .systemLocation),
            ("/Users/tester/Library", .libraryFolder)
        ]
    )
    func systemTreesAndTheirReasons(path: String, reason: ProtectedLocationReason) {
        #expect(policy.rejectionReason(forPath: path) == reason)
    }

    @Test(
        "A root folder merely starting like a system one is not protected",
        arguments: ["/Systems", "/usrlocal", "/Library Books", "/Applications Old"]
    )
    func rootPrefixesAreComponentWise(path: String) {
        #expect(policy.allows(path: path))
    }

    /// Judged as spelt, by design: an open panel, a drop and a bookmark all
    /// hand over the resolved "/private/…" path, and the test suite's own
    /// temporary folders live under the short "/var/folders" spelling.
    @Test("The short spellings of the private folders are judged as spelt")
    func privateAliasesAreJudgedAsSpelt() {
        #expect(policy.allows(path: "/var/folders/xy/T/Downloads"))
        #expect(policy.rejectionReason(forPath: "/private/var/folders/xy/T/Downloads") == .systemLocation)
        #expect(policy.allows(path: "/tmp/Inbox"))
        #expect(policy.rejectionReason(forPath: "/private/tmp/Inbox") == .systemLocation)
    }

    @Test("A trailing separator does not turn a volume root into an ordinary folder")
    func volumeRootWithTrailingSeparator() {
        #expect(policy.rejectionReason(forPath: "/Volumes/Backup/") == .volumeRoot)
        #expect(policy.rejectionReason(forPath: "/Users/tester/Library/") == .libraryFolder)
    }

    @Test(
        "A package is refused itself and anywhere inside it",
        arguments: [
            "/Users/tester/Tool.app/Contents/Resources",
            "/Users/tester/Backup.sparsebundle",
            "/Users/tester/Music/Music Library.musiclibrary/Previous Libraries",
            "/Volumes/Backup/Notes.rtfd"
        ]
    )
    func packagesAtAnyDepth(path: String) {
        #expect(policy.rejectionReason(forPath: path) == .insideAPackage)
    }

    @Test("A home directory on an external volume is still recognised as home")
    func homeOnAnExternalVolume() {
        let external = ProtectedLocationPolicy(homeDirectoryPath: "/Volumes/Home/tester")

        #expect(external.rejectionReason(forPath: "/Volumes/Home/tester") == .homeRoot)
        #expect(external.rejectionReason(forPath: "/Volumes/Home/tester/Library/Caches") == .libraryFolder)
        #expect(external.rejectionReason(forPath: "/Volumes/Home") == .volumeRoot)
        #expect(external.allows(path: "/Volumes/Home/tester/Downloads"))
    }

    @Test("An ordinary external volume is still the user's to tidy below its root")
    func ordinaryVolumesAreAllowed() {
        #expect(policy.allows(path: "/Volumes/Backup Disk/Downloads"))
        // The root itself stays refused: a bulk move there is the thing this
        // policy exists to stop.
        #expect(!policy.allows(path: "/Volumes/Backup Disk"))
    }

    // MARK: The Trash

    /// A remembered folder's bookmark follows it into the Trash, so a folder
    /// the user threw away arrives here still resolving.
    @Test(
        "Anything in a Trash is refused, whichever Trash it is",
        arguments: [
            "/Users/tester/.Trash",
            "/Users/tester/.Trash/Old Downloads",
            "/Users/tester/.Trash/Old Downloads/Nested",
            "/Volumes/Backup/.Trashes/501/Scans",
            "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs/.Trash/Notes"
        ]
    )
    func trashIsRefused(path: String) {
        #expect(policy.rejectionReason(forPath: path) == .inTrash)
    }

    @Test("The Trash is recognised in any case, like the volume")
    func trashIgnoresCase() {
        #expect(policy.rejectionReason(forPath: "/Users/tester/.TRASH/Old") == .inTrash)
    }

    @Test("A folder merely named like the Trash is not in it")
    func trashMatchesWholeComponents() {
        #expect(policy.allows(path: "/Users/tester/Trash"))
        #expect(policy.allows(path: "/Users/tester/.Trash-notes"))
        #expect(policy.allows(path: "/Users/tester/Documents/Trash talk"))
    }

    @Test("A volume's root is a root before it is anything else")
    func volumeRootOutranksTrash() {
        #expect(policy.rejectionReason(forPath: "/Volumes/.Trashes") == .volumeRoot)
    }
    // MARK: The home a sandboxed app is told about

    /// A sandboxed app asking `homeDirectoryForCurrentUser` is given its
    /// container. A policy built from that refused nothing a person could pick:
    /// the real home and its Library were never inside the container.
    @Test("A policy built on the sandbox container misses the real home — which is why it is built on the real one")
    func containerHomeMissesEverything() {
        let fooled = ProtectedLocationPolicy(
            homeDirectoryPath: "/Users/tester/Library/Containers/com.example.app/Data"
        )
        #expect(fooled.rejectionReason(forPath: "/Users/tester") == nil)
        #expect(fooled.rejectionReason(forPath: "/Users/tester/Library/Preferences") == nil)

        #expect(policy.rejectionReason(forPath: "/Users/tester") == .homeRoot)
        #expect(policy.rejectionReason(forPath: "/Users/tester/Library/Preferences") == .libraryFolder)
        #expect(policy.rejectionReason(forPath: "/Users/tester/Applications/Tool") == .systemLocation)
    }

    // MARK: The user's own folders that live inside Library

    @Test(
        "iCloud Drive, an app's iCloud documents and cloud providers' folders are the user's to tidy",
        arguments: [
            "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs",
            "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs/Receipts",
            "/Users/tester/Library/Mobile Documents/com~apple~Pages/Documents",
            "/Users/tester/Library/Mobile Documents/iCloud~com~example~notes/Documents/Drafts",
            "/Users/tester/Library/CloudStorage/Dropbox",
            "/Users/tester/Library/CloudStorage/GoogleDrive-me@example.com/My Drive",
            "/users/TESTER/library/cloudstorage/OneDrive-Personal/"
        ]
    )
    func cloudFoldersAllowed(path: String) {
        #expect(policy.rejectionReason(forPath: path) == nil, "\(path)")
    }

    @Test(
        "The folders that hold them, and an app's container outside its Documents, stay Library's",
        arguments: [
            "/Users/tester/Library/Mobile Documents",
            "/Users/tester/Library/CloudStorage",
            "/Users/tester/Library/Mobile Documents/com~apple~Pages",
            "/Users/tester/Library/Mobile Documents/com~apple~Pages/Data",
            "/Users/tester/Library/Application Support/CloudStorage/Dropbox"
        ]
    )
    func cloudContainersRefused(path: String) {
        #expect(policy.rejectionReason(forPath: path) == .libraryFolder, "\(path)")
    }

    @Test("A Trash inside iCloud Drive is still a Trash")
    func iCloudTrashRefused() {
        #expect(
            policy.rejectionReason(forPath: "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs/.Trash/Old")
                == .inTrash
        )
    }
}
