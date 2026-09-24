import Testing
import TidyDomain
@testable import TidyUI

@MainActor
@Suite("SettingsNavigator — from the plan to where its rules are edited")
struct SettingsNavigatorTests {
    @Test("A rule opens the Rules tab, and is handed over once")
    func ruleIsHandedOverOnce() {
        let navigator = SettingsNavigator()
        let folder = FolderID()

        navigator.go(to: .rule(RuleID("builtin.pdfs"), folder: folder))

        #expect(navigator.tab == .rules)
        #expect(navigator.takePendingRule() == RuleID("builtin.pdfs"))
        #expect(navigator.takePendingRule() == nil)
    }

    @Test("A rule the main list lacks is the folder's, so Folders takes over")
    func folderRuleHandsOver() {
        let navigator = SettingsNavigator()
        let folder = FolderID()
        navigator.go(to: .rule(RuleID("custom.local"), folder: folder))
        _ = navigator.takePendingRule()

        navigator.handOverToFolder()

        #expect(navigator.tab == .folders)
        #expect(navigator.takePendingFolder() == folder)
    }

    @Test("A folder opens the Folders tab with that folder pending")
    func folderOpensFolders() {
        let navigator = SettingsNavigator()
        let folder = FolderID()

        navigator.go(to: .folder(folder))

        #expect(navigator.tab == .folders)
        #expect(navigator.pendingFolder == folder)
    }
}
