import Foundation
import Testing
@testable import TidyDomain

@Suite("RuleScope — which folders a rule applies to")
struct RuleScopeTests {
    private let downloads = FolderID()
    private let desktop = FolderID()
    private let documents = FolderID()

    @Test("A rule for every folder applies to each of them, and to one never seen")
    func allFoldersIncludesEverything() {
        #expect(RuleScope.allFolders.includes(downloads))
        #expect(RuleScope.allFolders.includes(FolderID()))
        #expect(RuleScope.allFolders.includes(nil))
    }

    @Test("A rule for chosen folders applies to those and no others")
    func chosenFoldersOnly() {
        let scope = RuleScope.folders([downloads, desktop])

        #expect(scope.includes(downloads))
        #expect(scope.includes(desktop))
        #expect(!scope.includes(documents))
    }

    @Test("A folder the app does not remember is reached only by a rule for every folder")
    func unrememberedFolderIsNotChosen() {
        #expect(!RuleScope.folders([downloads]).includes(nil))
        #expect(!RuleScope.folders([]).includes(nil))
    }

    @Test("An empty set is no folders, not every folder")
    func emptySetAppliesNowhere() {
        let scope = RuleScope.folders([])

        #expect(scope.appliesNowhere)
        #expect(!scope.includes(downloads))
        #expect(!RuleScope.allFolders.appliesNowhere)
        #expect(!RuleScope.folders([downloads]).appliesNowhere)
    }

    @Test("Adding a folder widens a chosen set and leaves every folder as it is")
    func adding() {
        #expect(RuleScope.folders([]).adding(downloads) == .folders([downloads]))
        #expect(RuleScope.folders([downloads]).adding(desktop) == .folders([downloads, desktop]))
        #expect(RuleScope.folders([downloads]).adding(downloads) == .folders([downloads]))
        #expect(RuleScope.allFolders.adding(downloads) == .allFolders)
    }

    @Test("Taking one folder out of every folder leaves every other folder the app knows")
    func removingFromAllFolders() {
        let scope = RuleScope.allFolders.removing(downloads, known: [downloads, desktop, documents])

        #expect(scope == .folders([desktop, documents]))
        // A folder remembered later was never chosen.
        #expect(!scope.includes(FolderID()))
    }

    @Test("Taking out the only folder the app knows leaves the rule on no folder")
    func removingTheOnlyKnownFolder() {
        let scope = RuleScope.allFolders.removing(downloads, known: [downloads])

        #expect(scope.appliesNowhere)
    }

    @Test("Taking a folder out of a chosen set narrows it, down to nothing")
    func removingFromChosen() {
        let both = RuleScope.folders([downloads, desktop])

        #expect(both.removing(downloads, known: []) == .folders([desktop]))
        #expect(both.removing(downloads, known: []).removing(desktop, known: []).appliesNowhere)
        #expect(both.removing(documents, known: []) == both)
    }

    @Test("Forgetting a folder takes it out of a chosen set, and leaves every folder alone")
    func forgetting() {
        #expect(RuleScope.folders([downloads, desktop]).forgetting(downloads) == .folders([desktop]))
        #expect(RuleScope.folders([downloads]).forgetting(downloads).appliesNowhere)
        #expect(RuleScope.folders([desktop]).forgetting(downloads) == .folders([desktop]))
        #expect(RuleScope.allFolders.forgetting(downloads) == .allFolders)
    }
}
