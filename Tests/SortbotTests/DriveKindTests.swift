import Foundation
import Testing
@testable import Sortbot

@Suite("DriveKind")
struct DriveKindTests {
    @Test("A folder on this Mac's disk is not on a network drive")
    func localFolder() {
        #expect(!DriveKind.isNetwork(path: NSTemporaryDirectory()))
    }

    @Test("A drive that isn't there is not called a network drive")
    func absentDrive() {
        #expect(!DriveKind.isNetwork(path: "/Volumes/No Such Drive \(UUID().uuidString)/Scans"))
    }
}
