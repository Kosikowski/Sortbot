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

    @Test("An ordinary external volume is still the user's to tidy below its root")
    func ordinaryVolumesAreAllowed() {
        #expect(policy.allows(path: "/Volumes/Backup Disk/Downloads"))
        // The root itself stays refused: a bulk move there is the thing this
        // policy exists to stop.
        #expect(!policy.allows(path: "/Volumes/Backup Disk"))
    }
}
