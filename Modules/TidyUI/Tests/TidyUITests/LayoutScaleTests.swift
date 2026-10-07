import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// What every layout works out for a group, at the size a real Downloads folder
/// reaches.
///
/// Each row of a group used to ask where the group was going, and the answer
/// walked the whole group: a group of 1,000 files took 0.42 s to fold, 4,000
/// took 6.5 s, and that ran inside the Ledger's `body` on every tick. These pin
/// the work at one step a file. The bounds are generous — a debug build, other
/// suites running beside it — and still far under what the old code took for
/// the same 5,000 files.
@Suite("A group of 5,000 files is read in time, in every layout")
struct LayoutScaleTests {
    private static let size = 5_000
    private static let bound: Duration = .seconds(1)

    /// One rule's files, every one of them ticked and ordinary: nothing to
    /// show, so a search for something to show walks the whole group.
    private static func group(dated: Bool = false, renamesLast: Bool = false) -> PlanGroup {
        let entries = (0 ..< size).map { index in
            let name = "IMG_\(index).HEIC"
            let isLast = index == size - 1
            return PlanEntry(
                candidate: FileCandidate(relativePath: name),
                ruleID: RuleID("builtin.images"),
                destinationDirectory: dated ? "Images/2026-\(index % 12 + 1)" : "Images",
                intendedName: renamesLast && isLast ? "2026-09-22 \(name)" : name
            )
        }
        return PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: entries)
    }

    private func time(_ work: () -> Void) -> Duration {
        ContinuousClock().measure(work)
    }

    @Test("The Ledger folds a large group with nothing to show")
    func ledgerFoldsAnOrdinaryGroup() {
        let group = Self.group()
        let digest = PlanDigest(plan: TidyPlan(groups: [group]))
        var fold: LedgerGroupFold?

        let elapsed = time {
            fold = LedgerGroupFold(group: group, digest: digest, isShowingAll: false)
        }

        #expect(fold?.shown.isEmpty == true)
        #expect(fold?.hidden.count == Self.size)
        #expect(elapsed < Self.bound, "took \(elapsed)")
    }

    /// The renamed file is the last, so the search has to reach the end of
    /// the group to find it.
    @Test("The Ledger finds the one renamed file to show, at the end of a large group")
    func ledgerFindsTheRenamedExample() {
        let group = Self.group(renamesLast: true)
        let digest = PlanDigest(plan: TidyPlan(groups: [group]))
        var fold: LedgerGroupFold?

        let elapsed = time {
            fold = LedgerGroupFold(group: group, digest: digest, isShowingAll: false)
        }

        #expect(fold?.shown.map(\.id) == ["IMG_\(Self.size - 1).HEIC"])
        #expect(elapsed < Self.bound, "took \(elapsed)")
    }

    @Test("The Ledger's rows for a large group are made at once, shown folded or in full")
    func ledgerRows() {
        let digest = PlanDigest(plan: TidyPlan(groups: [Self.group(dated: true)]))
        for showingAll in [false, true] {
            var rows: [LedgerPreviewView.Row] = []

            let elapsed = time {
                rows = LedgerPreviewView.rows(
                    digest,
                    isExpanded: { _ in true },
                    hasSuggestion: { _ in false },
                    showingAll: showingAll ? [RuleID("builtin.images")] : [],
                    touched: [],
                    showsAllUnsorted: false
                )
            }

            #expect(!rows.isEmpty)
            #expect(elapsed < Self.bound, "showing all: \(showingAll), took \(elapsed)")
        }
    }

    @Test("Every Ledger row of a large dated group says where it lands")
    func ledgerSecondLines() {
        let group = Self.group(dated: true)
        let heading = group.destinationDirectory
        var said = 0

        let elapsed = time {
            for entry in group.entries {
                said += LedgerFileRow.secondLines(for: entry, headingNames: heading).count
            }
        }

        #expect(said == Self.size)
        #expect(elapsed < Self.bound, "took \(elapsed)")
    }

    @Test("Every Workbench row of a large dated group says where it lands, from the shared folder")
    func workbenchLandings() {
        let group = Self.group(dated: true)
        var landings: [String] = []

        let elapsed = time {
            let heading = WorkbenchHeading(group)
            landings = group.entries.compactMap { WorkbenchNote.landing(for: $0, under: heading) }
        }

        #expect(landings.count == Self.size)
        #expect(landings.first == "2026-1/IMG_0.HEIC")
        #expect(elapsed < Self.bound, "took \(elapsed)")
    }

    /// A switched-off group is found once, when the digest is made, rather
    /// than by walking the group for each file asked about.
    @Test("Whether each file of a large switched-off group needs a look")
    func digestAttention() {
        let group = Self.group()
        var plan = TidyPlan(groups: [group])
        plan.setSelected(false, groupID: group.id)
        var count = -1

        let elapsed = time {
            count = PlanDigest(plan: plan).needsALookCount
        }

        #expect(count == 0)
        #expect(elapsed < Self.bound, "took \(elapsed)")
    }

    @Test("The classic preview's destination lines for a large group")
    func classicDestinations() {
        let group = Self.group()
        var shown = 0

        let elapsed = time {
            for entry in group.entries where PreviewView.destinationToShow(for: entry, in: group) != nil {
                shown += 1
            }
        }

        #expect(shown == 0)
        #expect(elapsed < Self.bound, "took \(elapsed)")
    }
}
