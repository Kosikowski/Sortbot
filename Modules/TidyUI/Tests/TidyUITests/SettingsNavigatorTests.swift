import Testing
import TidyDomain
@testable import TidyUI

@MainActor
@Suite("SettingsNavigator — from the plan to where its rules are edited")
struct SettingsNavigatorTests {
    @Test("A rule opens the Rules tab, and is handed over once, with its folder")
    func ruleIsHandedOverOnce() {
        let navigator = SettingsNavigator()
        let folder = FolderID()

        navigator.go(to: .rule(RuleID("builtin.pdfs"), folder: folder))

        #expect(navigator.tab == .rules)
        #expect(navigator.takePendingRule() == .init(id: RuleID("builtin.pdfs"), folder: folder))
        #expect(navigator.takePendingRule() == nil)
        // Not a folder to open by itself the next time Folders is shown.
        #expect(navigator.pendingFolder == nil)
    }

    @Test("A rule changed in a folder's settings hands over to Folders, with the rule to open")
    func folderRuleHandsOver() {
        let navigator = SettingsNavigator()
        let folder = FolderID()

        navigator.handOver(RuleID("custom.local"), to: folder)

        #expect(navigator.tab == .folders)
        #expect(navigator.takePendingFolderRule() == RuleID("custom.local"))
        #expect(navigator.takePendingFolder() == folder)
    }

    @Test("A folder opens the Folders tab with that folder pending")
    func folderOpensFolders() {
        let navigator = SettingsNavigator()
        let folder = FolderID()

        navigator.go(to: .folder(folder))

        #expect(navigator.tab == .folders)
        #expect(navigator.pendingFolder == folder)
        #expect(navigator.pendingFolderRule == nil)
    }
}
