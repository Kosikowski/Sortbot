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

    @Test("A similarly named folder is not mistaken for a protected one")
    func prefixMatchingIsComponentWise() {
        #expect(policy.allows(path: "/Users/tester/LibraryNotes"))
        #expect(policy.allows(path: "/Users/tester2"))
    }
}
