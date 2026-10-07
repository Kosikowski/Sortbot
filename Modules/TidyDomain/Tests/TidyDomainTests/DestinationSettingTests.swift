import Foundation
import Testing
@testable import TidyDomain

@Suite("DestinationSetting — where a tidy files what it moves")
struct DestinationSettingTests {
    private let granted = FolderID()
    private let midSeptember = Fixture.instant("2026-09-03T12:00:00Z")

    @Test("Filing in place needs no other folder and has no wrapper")
    func inPlaceHasNoFolderAndNoWrapper() {
        let setting = DestinationSetting.inPlace

        #expect(setting.folderID == nil)
        #expect(!setting.isDated)
        #expect(setting.wrapperDirectory(on: midSeptember, calendar: Fixture.utc) == "")
    }

    @Test("Filing into another folder names that folder")
    func folderCarriesItsGrant() {
        let undated = DestinationSetting.folder(id: granted, isDated: false)
        let dated = DestinationSetting.folder(id: granted, isDated: true)

        #expect(undated.folderID == granted)
        #expect(dated.folderID == granted)
        #expect(!undated.isDated)
        #expect(dated.isDated)
    }

    @Test("An undated folder files straight into its categories")
    func undatedFolderHasNoWrapper() {
        let setting = DestinationSetting.folder(id: granted, isDated: false)

        #expect(setting.wrapperDirectory(on: midSeptember, calendar: Fixture.utc) == "")
    }

    @Test("A dated folder wraps each tidy in a folder for its day")
    func datedFolderWrapsTheTidy() {
        let setting = DestinationSetting.folder(id: granted, isDated: true)

        #expect(setting.wrapperDirectory(on: midSeptember, calendar: Fixture.utc) == "Sorted 2026-09-03")
    }

    @Test("Month and day are written with two digits, so the wrappers sort by date")
    func wrapperIsZeroPadded() {
        let wrapper = DestinationSetting.datedWrapperDirectory(
            on: Fixture.instant("2026-01-05T12:00:00Z"),
            calendar: Fixture.utc
        )

        #expect(wrapper == "Sorted 2026-01-05")
    }

    /// Half an hour before midnight UTC is already the next day in Warsaw, and
    /// on New Year's Eve the next year too.
    @Test(
        "The day is the one the given calendar is on, not the machine's",
        arguments: [
            ("2026-08-31T23:30:00Z", "Sorted 2026-08-31", "Sorted 2026-09-01"),
            ("2026-12-31T23:30:00Z", "Sorted 2026-12-31", "Sorted 2027-01-01"),
            ("2028-02-28T23:30:00Z", "Sorted 2028-02-28", "Sorted 2028-02-29")
        ]
    )
    func wrapperFollowsTheCalendar(instant: String, inUTC: String, inWarsaw: String) {
        let date = Fixture.instant(instant)
        let setting = DestinationSetting.folder(id: granted, isDated: true)

        #expect(setting.wrapperDirectory(on: date, calendar: Fixture.utc) == inUTC)
        #expect(setting.wrapperDirectory(on: date, calendar: Fixture.warsaw) == inWarsaw)
    }

    @Test("A dated folder's wrapper is exactly the one worked out without a setting")
    func settingAndStaticAgree() {
        let setting = DestinationSetting.folder(id: granted, isDated: true)

        #expect(
            setting.wrapperDirectory(on: midSeptember, calendar: Fixture.warsaw)
                == DestinationSetting.datedWrapperDirectory(on: midSeptember, calendar: Fixture.warsaw)
        )
    }

    @Test("The wrapper can be switched on and off without losing the folder")
    func settingDatedKeepsTheFolder() {
        let undated = DestinationSetting.folder(id: granted, isDated: false)

        let dated = undated.settingDated(true)

        #expect(dated == .folder(id: granted, isDated: true))
        #expect(dated.settingDated(false) == undated)
    }

    @Test("Filing in place has no wrapper to switch on")
    func inPlaceCannotBeDated() {
        #expect(DestinationSetting.inPlace.settingDated(true) == .inPlace)
        #expect(DestinationSetting.inPlace.settingDated(false) == .inPlace)
    }

    @Test(
        "Both settings survive a round trip through storage",
        arguments: [
            DestinationSetting.inPlace,
            .folder(id: FolderID(), isDated: false),
            .folder(id: FolderID(), isDated: true)
        ]
    )
    func codableRoundTrip(setting: DestinationSetting) throws {
        let data = try JSONEncoder().encode(setting)

        #expect(try JSONDecoder().decode(DestinationSetting.self, from: data) == setting)
    }
}
