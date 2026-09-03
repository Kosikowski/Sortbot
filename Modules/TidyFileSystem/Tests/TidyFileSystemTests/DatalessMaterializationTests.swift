import Darwin
import Testing
@testable import TidyFileSystem

@Suite("DatalessMaterialization", .serialized)
struct DatalessMaterializationTests {
    private var policy: Int32 {
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
    }

    /// Reading a dataless file materialises it, so a preview of a cloud-synced
    /// Downloads folder could quietly pull gigabytes — the same breach of trust
    /// as an unwanted move.
    @Test("Preventing implicit materialisation turns the policy off for the process")
    func preventTurnsItOff() {
        defer { DatalessMaterialization.allowImplicitMaterialization() }

        #expect(DatalessMaterialization.preventImplicitMaterialization())

        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    /// Asking twice is asking for the same thing, and there is nothing to
    /// balance: the app sets this once at launch and leaves it.
    @Test("Asking twice is asking for the same thing")
    func repeatedRequestsAreIdempotent() {
        defer { DatalessMaterialization.allowImplicitMaterialization() }

        #expect(DatalessMaterialization.preventImplicitMaterialization())
        #expect(DatalessMaterialization.preventImplicitMaterialization())

        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    @Test("Putting the policy back leaves the process able to download again")
    func allowTurnsItOn() {
        DatalessMaterialization.preventImplicitMaterialization()

        #expect(DatalessMaterialization.allowImplicitMaterialization())

        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_ON)
    }
}
