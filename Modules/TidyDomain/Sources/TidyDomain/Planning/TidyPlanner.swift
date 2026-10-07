public import Foundation

/// Turns a folder's contents into a reviewable plan.
///
/// Pure by construction: everything it needs — the candidates, the destination's
/// existing names, the clock, the calendar that turns an instant into a date —
/// arrives as a parameter, so a plan is fully reproducible in tests and
/// identical to what the executor will perform.
public struct TidyPlanner: Sendable {
    public init() {}

    public func makePlan(
        candidates: [FileCandidate],
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        inventory: DestinationInventory = .empty,
        acceptedSuggestions: [String: String] = [:],
        /// Whether the plan's destination root is the folder being tidied.
        ///
        /// Only then does a file's relative path name the same place a rule's
        /// destination names. Filing into another folder, "Images/a.png" in the
        /// source and "Images/" at the destination are two different folders,
        /// and treating the file as already where it belongs would leave it
        /// behind while the rest of its category moved.
        destinationIsSourceFolder: Bool = true,
        /// Where another folder being filed into sits inside the one being
        /// tidied, relative to it — nil when it is outside it, or is it. A
        /// folder holding it cannot move into it, any more than a folder can
        /// move into itself.
        destinationInsideSource: String? = nil,
        /// Anything the scan could not read, by name. Reported as a caution
        /// above the plan rather than silently left out of it.
        unreadableItems: [String] = [],
        /// The folder's watch, which leaves new files alone for its grace
        /// period and never moves a file the user put back. Asked only about a
        /// file a rule would actually move, so what it holds back is exactly
        /// what a watched folder counts as "still settling".
        watch: WatchPolicy = .disabled,
        now: Date,
        calendar: Calendar = .current
    ) -> TidyPlan {
        var inventory = inventory
        // Resolved once: rebuilding the ordered rule list for every candidate
        // would allocate it thousands of times on a large folder.
        let orderedRules = rules.resolutionOrder
        /// Names this plan has already claimed, so an in-plan clash is reported
        /// as one rather than as a pre-existing file.
        /// Each name this plan has reserved, and the file it is reserved for.
        var plannedNames: [String: PlanEntry.ID] = [:]
        var entriesByRule: [RuleID: [PlanEntry]] = [:]
        /// The stand-in rules for suggestions the user accepted, kept so the
        /// groups can be built and titled like any other.
        var acceptedRules: [RuleID: TidyRule] = [:]
        var unsorted: [FileCandidate] = []
        var skipped: [SkippedEntry] = []
        let folders = folderSubtrees(
            candidates: candidates,
            rules: orderedRules,
            exclusions: exclusions,
            options: options,
            acceptedSuggestions: acceptedSuggestions,
            destinationIsSourceFolder: destinationIsSourceFolder,
            destinationInsideSource: destinationInsideSource,
            now: now,
            calendar: calendar
        )

        for candidate in candidates {
            guard isEligible(candidate, options: options) else { continue }

            // Inside a folder that is itself moving: it goes with the folder.
            // Planned on its own as well, one of the two moves always failed —
            // the folder had gone, or the file had left it first.
            if folders.isInsideMoving(candidate.relativePath) { continue }

            // Inside a folder left alone — hidden, matched by a name pattern,
            // tagged, ignored — it is left alone with it.
            if exclusions.excludes(candidate) || folders.isInsideExcluded(candidate.relativePath) {
                skipped.append(SkippedEntry(candidate: candidate, reason: .excluded))
                continue
            }

            // Anything not fully local is "not there yet": moving a file that is
            // still downloading pulls it out from under its own transfer.
            if candidate.cloudStatus != .local, options.datalessPolicy == .skip {
                skipped.append(SkippedEntry(candidate: candidate, reason: .dataless))
                continue
            }

            // An accepted suggestion outranks every rule, including the user's
            // own: they were shown what the rule would do with this file and
            // chose otherwise for this file alone.
            let rule: TidyRule
            let isAccepted: Bool
            if let accepted = Self.acceptedRule(for: candidate, in: acceptedSuggestions) {
                rule = accepted
                isAccepted = true
                acceptedRules[accepted.id] = accepted
            } else if let matched = orderedRules.first(where: { $0.matches(candidate, now: now) }) {
                rule = matched
                isAccepted = false
            } else {
                unsorted.append(candidate)
                continue
            }

            let directory = Self.directory(
                for: candidate,
                rule: rule,
                options: options,
                destinationIsSourceFolder: destinationIsSourceFolder,
                calendar: calendar
            )

            // A folder whose rule would file it inside itself — the archive
            // sweep sweeping its own "Desktop Archive" into a dated folder within
            // it, or any folder holding the folder filed into — has nowhere to go
            // that is not where it already is.
            if Self.filesIntoItself(
                candidate,
                directory: directory,
                destinationIsSourceFolder: destinationIsSourceFolder,
                destinationInsideSource: destinationInsideSource
            ) {
                skipped.append(SkippedEntry(candidate: candidate, reason: .alreadyInPlace))
                continue
            }

            // Worked out before the skip below, not inside `makeEntry`: whether
            // there is anything to do depends on the name the file would end up
            // with as much as on the folder.
            let intendedName = rule.renameStyle.newName(for: candidate, calendar: calendar)

            // A file already sitting in its category folder under the name the
            // rule would give it is left alone rather than churned through a move
            // to its own location. A rule that renames it where it stands still
            // has work to do, and saying otherwise would make "rename in place"
            // quietly do nothing.
            //
            // The folder is compared the way the volume compares it: a user's
            // "images" is the rule's "Images", and reading it as another folder
            // numbered the file against itself on every tidy.
            if destinationIsSourceFolder,
               RelativePath.parent(of: candidate.relativePath).lowercased()
                   == directory.lowercased(),
               intendedName == candidate.name {
                skipped.append(SkippedEntry(candidate: candidate, reason: .alreadyInPlace))
                continue
            }

            // Held after the rule is known, never before: a file no rule would
            // move is unsorted whatever its age, and counting it as "settling"
            // would promise a move that is never coming. A suggestion the user
            // accepted for this one file is that person choosing to file it
            // now, which no grace period overrules.
            if !isAccepted, let hold = watch.hold(on: candidate, now: now) {
                skipped.append(SkippedEntry(candidate: candidate, hold: hold))
                continue
            }

            let entry = makeEntry(
                for: candidate,
                rule: rule,
                directory: directory,
                intendedName: intendedName,
                options: options,
                inventory: &inventory,
                plannedNames: &plannedNames
            )
            entriesByRule[rule.id, default: []].append(entry)
        }

        return TidyPlan(
            groups: orderedGroups(
                entriesByRule: entriesByRule,
                // Accepted suggestions lead, so what the user just asked for is
                // the first thing they see in the preview.
                orderedRules: Self.sortedByDestination(acceptedRules) + orderedRules
            ),
            unsorted: unsorted,
            skipped: skipped,
            // Worked out from every candidate the scan produced, not from the
            // plan's own entries: a project is a package, and whether a package
            // is eligible to be moved says nothing about whether its presence is
            // worth mentioning.
            cautions: [
                ProjectFolderPolicy.caution(for: candidates),
                unreadableItems.isEmpty ? nil : .couldNotReadEverything(names: unreadableItems)
            ].compactMap(\.self)
        )
    }

    /// Every directory this plan could write into, worked out before planning so
    /// the caller can inventory exactly those — a dated rule's folder depends on
    /// the files themselves, and a shallow listing would never find it.
    public func destinationDirectories(
        candidates: [FileCandidate],
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        acceptedSuggestions: [String: String] = [:],
        destinationIsSourceFolder: Bool = true,
        now: Date,
        calendar: Calendar = .current
    ) -> [String] {
        let orderedRules = rules.resolutionOrder
        var directories: Set<String> = []
        let folders = folderSubtrees(
            candidates: candidates,
            rules: orderedRules,
            exclusions: exclusions,
            options: options,
            acceptedSuggestions: acceptedSuggestions,
            destinationIsSourceFolder: destinationIsSourceFolder,
            now: now,
            calendar: calendar
        )

        for candidate in candidates where isEligible(candidate, options: options) {
            guard !exclusions.excludes(candidate),
                  !folders.isInsideExcluded(candidate.relativePath),
                  !folders.isInsideMoving(candidate.relativePath)
            else { continue }
            // Suggested destinations are inventoried like any other. Left out,
            // a name already taken in Finance/Receipts would go unnoticed until
            // the move itself failed.
            let rule: TidyRule
            if let accepted = Self.acceptedRule(for: candidate, in: acceptedSuggestions) {
                rule = accepted
            } else if let matched = orderedRules.first(where: { $0.matches(candidate, now: now) }) {
                rule = matched
            } else {
                continue
            }
            directories.insert(
                Self.directory(
                    for: candidate,
                    rule: rule,
                    options: options,
                    destinationIsSourceFolder: destinationIsSourceFolder,
                    calendar: calendar
                )
            )
        }
        return directories.sorted()
    }

    /// Where a rule files one candidate, relative to the destination root.
    ///
    /// A rule with no folder of its own renames files where they stand — its
    /// documented meaning — so in place that is the file's own folder, not the
    /// top of the one being tidied: with subfolders included, `Sub/a.pdf` was
    /// renamed *and* lifted out of `Sub`. Filing into another folder there is
    /// no "where it stands" to keep, and the file goes to the top of it, as
    /// before.
    static func directory(
        for candidate: FileCandidate,
        rule: TidyRule,
        options: TidyOptions,
        destinationIsSourceFolder: Bool,
        calendar: Calendar
    ) -> String {
        let directory = rule.destinationDirectory(
            for: candidate,
            prefix: options.destinationPrefix,
            calendar: calendar
        )
        guard directory.isEmpty, destinationIsSourceFolder else { return directory }
        return RelativePath.parent(of: candidate.relativePath)
    }

    /// The folders in a scan whose contents are not planned one by one: those
    /// left alone, and those moving whole.
    struct FolderSubtrees {
        var excluded: Set<String> = []
        var moving: Set<String> = []

        func isInsideExcluded(_ path: String) -> Bool { Self.hasAncestor(path, in: excluded) }
        func isInsideMoving(_ path: String) -> Bool { Self.hasAncestor(path, in: moving) }

        /// Strictly inside: the folder itself is planned, or skipped, as itself.
        private static func hasAncestor(_ path: String, in folders: Set<String>) -> Bool {
            guard !folders.isEmpty else { return false }
            var ancestor = RelativePath.parent(of: path)
            while !ancestor.isEmpty {
                if folders.contains(ancestor) { return true }
                ancestor = RelativePath.parent(of: ancestor)
            }
            return false
        }
    }

    /// Worked out before planning, so a file never has to be planned and then
    /// taken back once its folder turns out to be moving.
    func folderSubtrees(
        candidates: [FileCandidate],
        rules orderedRules: [TidyRule],
        exclusions: ExclusionPolicy,
        options: TidyOptions,
        acceptedSuggestions: [String: String],
        destinationIsSourceFolder: Bool,
        destinationInsideSource: String? = nil,
        now: Date,
        calendar: Calendar
    ) -> FolderSubtrees {
        var folders = FolderSubtrees()
        // Outermost first, so a folder inside one already decided on is
        // recognised as such whatever order the scan listed them in.
        let directories = candidates
            .filter { $0.isDirectory && !$0.isPackage }
            .sorted { RelativePath.components(of: $0.relativePath).count < RelativePath.components(of: $1.relativePath).count }
        for candidate in directories {
            if exclusions.excludes(candidate) || folders.isInsideExcluded(candidate.relativePath) {
                folders.excluded.insert(candidate.relativePath)
                continue
            }
            guard options.movesFolders, isEligible(candidate, options: options),
                  !folders.isInsideMoving(candidate.relativePath)
            else { continue }
            let rule = Self.acceptedRule(for: candidate, in: acceptedSuggestions)
                ?? orderedRules.first { $0.matches(candidate, now: now) }
            guard let rule else { continue }
            let directory = Self.directory(
                for: candidate,
                rule: rule,
                options: options,
                destinationIsSourceFolder: destinationIsSourceFolder,
                calendar: calendar
            )
            // One that would file into itself goes nowhere, so neither do the
            // files inside it on its account.
            if Self.filesIntoItself(
                candidate,
                directory: directory,
                destinationIsSourceFolder: destinationIsSourceFolder,
                destinationInsideSource: destinationInsideSource
            ) {
                continue
            }
            folders.moving.insert(candidate.relativePath)
        }
        return folders
    }

    /// Whether filing a folder into `directory` of the destination would put
    /// it inside itself: the destination is this folder, or sits inside it,
    /// and `directory` there is the folder or somewhere within it.
    ///
    /// With the destination nested in the source, the place a folder lands is
    /// read in the source's terms — "Sorted/Folders" under a destination at
    /// "Projects/Sorted" is "Projects/Sorted/Folders" — so "Projects", which
    /// holds the destination, is a folder that would land inside itself.
    static func filesIntoItself(
        _ candidate: FileCandidate,
        directory: String,
        destinationIsSourceFolder: Bool,
        destinationInsideSource: String?
    ) -> Bool {
        guard candidate.isDirectory else { return false }
        let landing: String
        if destinationIsSourceFolder {
            landing = directory
        } else if let inside = destinationInsideSource, !inside.isEmpty {
            landing = directory.isEmpty ? inside : "\(inside)/\(directory)"
        } else {
            return false
        }
        return RelativePath.isDescendant(landing, of: candidate.relativePath)
    }

    private func isEligible(_ candidate: FileCandidate, options: TidyOptions) -> Bool {
        // Depth first: a nested item is out of scope whatever kind it is.
        if !options.includesSubfolders, !RelativePath.parent(of: candidate.relativePath).isEmpty {
            return false
        }
        if candidate.isDirectory, !candidate.isPackage {
            return options.movesFolders
        }
        return true
    }

    private static func key(_ name: String, _ directory: String) -> String {
        "\(directory.lowercased())/\(name.lowercased())"
    }

    /// The entry for a file this rule has claimed, numbered when the destination
    /// already holds the name.
    ///
    /// - Parameter intendedName: the name the rule gives the file, worked out by
    ///   the caller because the "already in place" check needs it too. Numbering
    ///   applies to the name the file will actually carry, not the one it
    ///   arrived with.
    private func makeEntry(
        for candidate: FileCandidate,
        rule: TidyRule,
        directory: String,
        intendedName: String,
        options: TidyOptions,
        inventory: inout DestinationInventory,
        plannedNames: inout [String: PlanEntry.ID]
    ) -> PlanEntry {
        let taken = inventory.contains(intendedName, in: directory)
        // Distinguish the two reasons a name is unavailable: telling the user a
        // file "already exists at the destination" when in fact two files in
        // this very plan want the name is simply wrong.
        let holder = taken ? plannedNames[Self.key(intendedName, directory)] : nil
        let conflict: ConflictKind? = taken ? (holder != nil ? .planCollision : .existingFile) : nil
        let numberedName = taken
            ? NameResolver.availableName(for: intendedName, in: directory, inventory: inventory)
            : intendedName

        // Both names are held, whichever one the resolution picks, so a later
        // file in this plan can claim neither and the preview can switch
        // between them without landing on a name someone else now has.
        inventory.reserve(intendedName, in: directory)
        inventory.reserve(numberedName, in: directory)
        // Kept for the file that reserved it first: that is the one a later
        // file wanting the name clashes with.
        for name in [intendedName, numberedName] where plannedNames[Self.key(name, directory)] == nil {
            plannedNames[Self.key(name, directory)] = candidate.relativePath
        }

        return PlanEntry(
            candidate: candidate,
            ruleID: rule.id,
            destinationDirectory: directory,
            intendedName: intendedName,
            numberedName: numberedName,
            conflict: conflict,
            clashesWith: holder,
            // A plan collision under a Replace default falls back to Keep Both
            // inside `PlanEntry`: replacing the file this tidy has just moved
            // here would destroy one of the user's own files.
            resolution: taken ? options.defaultConflictResolution : .keepBoth,
            replacing: conflict == .existingFile
                ? inventory.fingerprint(of: intendedName, in: directory)
                : nil
        )
    }

    /// What every accepted suggestion's stand-in rule id starts with.
    public static let suggestionIDPrefix = "suggestion."

    /// The stand-in rule for a file the user accepted a suggestion for, or `nil`
    /// when there is none — or when the destination it names would climb out of
    /// the folder being tidied, which is refused here as anywhere else.
    static func acceptedRule(
        for candidate: FileCandidate,
        in acceptedSuggestions: [String: String]
    ) -> TidyRule? {
        guard let suggested = acceptedSuggestions[candidate.relativePath],
              let destination = RelativePath.sanitisedDirectory(suggested)
        else { return nil }

        return TidyRule(
            id: RuleID("\(Self.suggestionIDPrefix)\(destination)"),
            name: destination,
            destinationSubpath: destination,
            // Never evaluated: a stand-in rule is chosen by name, not matched.
            // An empty `all` would claim every file if it ever were.
            condition: .any([]),
            isBuiltIn: true
        )
    }

    private static func sortedByDestination(_ rules: [RuleID: TidyRule]) -> [TidyRule] {
        rules.values.sorted { $0.destinationSubpath < $1.destinationSubpath }
    }

    private func orderedGroups(
        entriesByRule: [RuleID: [PlanEntry]],
        orderedRules: [TidyRule]
    ) -> [PlanGroup] {
        // The entries are keyed by rule id, so a second rule answering to an id
        // already grouped would republish that group's entries — and every
        // operation in them — under a second heading.
        var grouped: Set<RuleID> = []
        var groups: [PlanGroup] = []
        var groupIndexByFolder: [String: Int] = [:]
        for rule in orderedRules {
            guard let entries = entriesByRule[rule.id], !entries.isEmpty,
                  grouped.insert(rule.id).inserted else { continue }
            let folder = Self.groupingFolder(of: rule)
            if let folder, let index = groupIndexByFolder[folder] {
                groups[index].absorb(ruleID: rule.id, name: rule.name, entries: entries)
            } else {
                if let folder { groupIndexByFolder[folder] = groups.count }
                groups.append(PlanGroup(ruleID: rule.id, title: rule.name, entries: entries))
            }
        }
        return groups
    }

    /// The folder a rule's group is known by, or `nil` for a rule that keeps a
    /// group of its own.
    ///
    /// Compared without regard to case, like the volume: "pdfs" and "PDFs" are
    /// one folder there. A dated rule is grouped by the folder its periods sit
    /// in. Two kinds of rule are never merged — an accepted suggestion, which
    /// leads the preview as the thing the user just asked for, and a rule that
    /// renames files where they are, which has no folder to share.
    static func groupingFolder(of rule: TidyRule) -> String? {
        guard !rule.id.rawValue.hasPrefix(suggestionIDPrefix) else { return nil }
        let folder = RelativePath.sanitisedComponents(rule.destinationSubpath)
            .joined(separator: "/")
            .lowercased()
        return folder.isEmpty ? nil : folder
    }
}
