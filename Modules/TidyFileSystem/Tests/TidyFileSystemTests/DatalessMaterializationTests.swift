import Darwin
import Testing
@testable import TidyFileSystem

@Suite("DatalessMaterialization", .serialized)
struct DatalessMaterializationTests {
    private var policy: Int32 {
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
    }

    @Test("Overlapping operations keep implicit downloads off until the last one ends")
    func nestedRequests() {
        defer { DatalessMaterialization.enableImplicitMaterialization() }
        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_ON)

        #expect(DatalessMaterialization.disableImplicitMaterialization())
        #expect(DatalessMaterialization.disableImplicitMaterialization())
        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

        #expect(DatalessMaterialization.enableImplicitMaterialization())
        // The second operation is still running: turning downloads back on here
        // would let it pull the placeholders it exists to leave alone.
        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

        #expect(DatalessMaterialization.enableImplicitMaterialization())
        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_ON)
    }

    @Test("An unbalanced restore still leaves the process able to download")
    func unbalancedEnable() {
        #expect(DatalessMaterialization.enableImplicitMaterialization())

        #expect(policy == IOPOL_MATERIALIZE_DATALESS_FILES_ON)
    }
}
