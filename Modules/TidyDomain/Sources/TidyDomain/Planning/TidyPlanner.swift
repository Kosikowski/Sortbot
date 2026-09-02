public import Foundation

/// Turns a folder's contents into a reviewable plan.
///
/// Pure by construction: everything it needs — the candidates, the destination's
/// existing names, the clock — arrives as a parameter, so a plan is fully
/// reproducible in tests and identical to what the executor will perform.
public struct TidyPlanner: Sendable {
    public init() {}

    public func makePlan(
        candidates: [FileCandidate],
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        inventory: DestinationInventory = .empty,
        now: Date
    ) -> TidyPlan {
        var inventory = inventory
        var entriesByRule: [RuleID: [PlanEntry]] = [:]
        var unsorted: [FileCandidate] = []
        var skipped: [SkippedEntry] = []

        for candidate in candidates {
            guard isEligible(candidate, options: options) else { continue }

            if exclusions.excludes(candidate) {
                skipped.append(SkippedEntry(candidate: candidate, reason: .excluded))
                continue
            }

            if candidate.cloudStatus == .dataless, options.datalessPolicy == .skip {
                skipped.append(SkippedEntry(candidate: candidate, reason: .dataless))
                continue
            }

            guard let rule = rules.firstMatch(for: candidate, now: now) else {
                unsorted.append(candidate)
                continue
            }

            let directory = RelativePath.joining(
                options.destinationPrefix,
                rule.destinationSubpath
            )

            // A file already sitting in its category folder is left alone rather
            // than churned through a move to its own location.
            if RelativePath.parent(of: candidate.relativePath) == directory {
                skipped.append(SkippedEntry(candidate: candidate, reason: .alreadyInPlace))
                continue
            }

            let entry = makeEntry(
                for: candidate,
                rule: rule,
                directory: directory,
                options: options,
                inventory: &inventory
            )
            entriesByRule[rule.id, default: []].append(entry)
        }

        return TidyPlan(
            groups: orderedGroups(entriesByRule: entriesByRule, rules: rules),
            unsorted: unsorted,
            skipped: skipped
        )
    }

    private func isEligible(_ candidate: FileCandidate, options: TidyOptions) -> Bool {
        if candidate.isDirectory, !candidate.isPackage {
            return options.movesFolders
        }
        if !options.includesSubfolders, !RelativePath.parent(of: candidate.relativePath).isEmpty {
            return false
        }
        return true
    }

    private func makeEntry(
        for candidate: FileCandidate,
        rule: TidyRule,
        directory: String,
        options: TidyOptions,
        inventory: inout DestinationInventory
    ) -> PlanEntry {
        let taken = inventory.contains(candidate.name, in: directory)
        let resolution = taken ? options.defaultConflictResolution : .keepBoth

        let resolvedName: String
        switch (taken, resolution) {
        case (true, .keepBoth):
            resolvedName = NameResolver.availableName(
                for: candidate.name,
                in: directory,
                inventory: inventory
            )
        case (true, .replace), (true, .skip), (false, _):
            resolvedName = candidate.name
        }

        // Reserved even for skip/replace so a later file in this same plan
        // cannot silently claim the same name.
        inventory.reserve(resolvedName, in: directory)

        return PlanEntry(
            candidate: candidate,
            ruleID: rule.id,
            destinationDirectory: directory,
            resolvedName: resolvedName,
            conflict: taken ? .existingFile : nil,
            resolution: resolution
        )
    }

    private func orderedGroups(
        entriesByRule: [RuleID: [PlanEntry]],
        rules: RuleSet
    ) -> [PlanGroup] {
        rules.resolutionOrder.compactMap { rule in
            guard let entries = entriesByRule[rule.id], !entries.isEmpty else { return nil }
            return PlanGroup(
                ruleID: rule.id,
                title: rule.name,
                destinationDirectory: entries[0].destinationDirectory,
                entries: entries
            )
        }
    }
}
