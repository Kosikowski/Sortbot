import Foundation
import Testing
import TidyDomain
@testable import TidyUI

/// How a folder's files are ordered in the Workbench, now that its headings
/// sort them rather than a table's.
@Suite("Workbench — a folder's files in the order its headings ask for")
struct WorkbenchSortTests {
    private func entry(_ name: String, size: Int64) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name, byteSize: size),
            ruleID: RuleID("builtin.images"),
            destinationDirectory: "Images",
            intendedName: name
        )
    }

    private var files: [PlanEntry] {
        [entry("file 10.png", size: 300), entry("File 2.png", size: 100), entry("b.png", size: 300), entry("a.png", size: 200)]
    }

    private func names(_ entries: [PlanEntry]) -> [String] {
        entries.map(\.candidate.name)
    }

    @Test("With no heading clicked, the files stay as the plan lists them")
    func unsorted() {
        #expect(names(WorkbenchSort.sorted(files, by: nil)) == names(files))
    }

    @Test("By name, as the Finder orders them: case aside, and numbers counted rather than spelt")
    func byName() {
        let ascending = WorkbenchSort.sorted(files, by: WorkbenchSort(column: .name, isAscending: true))
        #expect(names(ascending) == ["a.png", "b.png", "File 2.png", "file 10.png"])

        let descending = WorkbenchSort.sorted(files, by: WorkbenchSort(column: .name, isAscending: false))
        #expect(names(descending) == ["file 10.png", "File 2.png", "b.png", "a.png"])
    }

    @Test("By size, by bytes; files of one size keep the plan's order, either way round")
    func bySize() {
        let ascending = WorkbenchSort.sorted(files, by: WorkbenchSort(column: .size, isAscending: true))
        #expect(names(ascending) == ["File 2.png", "a.png", "file 10.png", "b.png"])

        let descending = WorkbenchSort.sorted(files, by: WorkbenchSort(column: .size, isAscending: false))
        #expect(names(descending) == ["file 10.png", "b.png", "a.png", "File 2.png"])
    }

    @Test("A heading clicked sorts by it upwards; clicked again, downwards; another heading starts upwards")
    func clicking() {
        let first = WorkbenchSort.clicking(.name, in: nil)
        #expect(first == WorkbenchSort(column: .name, isAscending: true))

        let again = WorkbenchSort.clicking(.name, in: first)
        #expect(again == WorkbenchSort(column: .name, isAscending: false))

        let other = WorkbenchSort.clicking(.size, in: again)
        #expect(other == WorkbenchSort(column: .size, isAscending: true))
    }

    @Test("Nothing to sort is nothing")
    func empty() {
        #expect(WorkbenchSort.sorted([], by: WorkbenchSort(column: .size, isAscending: false)).isEmpty)
    }
}

/// A folder's columns, worked out once for its headings and its rows alike.
@Suite("Workbench — a folder's columns")
struct WorkbenchColumnsTests {
    private let spacing = WorkbenchColumnsLayout.spacing

    @Test("A wide row is shared out exactly: tick and size fixed, the name taking the larger part of the rest")
    func wide() {
        let widths = WorkbenchColumnsLayout.widths(for: 800)

        #expect(widths[0] == WorkbenchColumnsLayout.tick)
        #expect(widths[3] == WorkbenchColumnsLayout.size)
        #expect(widths.reduce(0, +) + spacing * 3 == 800)
        #expect(widths[1] > widths[2])
    }

    @Test("A narrow row keeps each shared column at its floor, rather than squeezing it to nothing")
    func narrow() {
        let widths = WorkbenchColumnsLayout.widths(for: 200)

        #expect(widths[1] == WorkbenchColumnsLayout.nameFloor)
        #expect(widths[2] == WorkbenchColumnsLayout.landingFloor)
    }

    @Test("Whatever the width, the columns are the same for every row: they depend on nothing else")
    func sameForEveryRow() {
        for width in stride(from: CGFloat(300), through: 1_400, by: 37) {
            #expect(WorkbenchColumnsLayout.widths(for: width) == WorkbenchColumnsLayout.widths(for: width))
            #expect(WorkbenchColumnsLayout.widths(for: width).allSatisfy { $0 > 0 })
        }
    }
}
