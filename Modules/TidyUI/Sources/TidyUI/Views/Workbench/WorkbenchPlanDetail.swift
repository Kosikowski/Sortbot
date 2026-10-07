internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// The detail beside the plan sidebar: whatever is selected there, under the
/// facts about the folder that must be read before anything is approved.
struct WorkbenchPlanDetail: View {
    @Bindable var viewModel: MainViewModel
    let digest: PlanDigest
    let selection: WorkbenchSelection

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch selection {
            case .needsALook:
                WorkbenchReviewList(viewModel: viewModel, digest: digest) { facts }
            case let .group(id):
                if let group = digest.plan.groups.first(where: { $0.id == id }) {
                    WorkbenchGroupList(viewModel: viewModel, group: group) { facts }
                        // A fresh list per folder, so a sort made in one is
                        // not carried into the next. Picks are the window's,
                        // and it lets them go as the part shown changes.
                        .id(id)
                }
            case .unsorted:
                WorkbenchUnsortedList(viewModel: viewModel, files: digest.plan.unsorted) { facts }
            case .skipped:
                WorkbenchSkippedList(files: digest.plan.skipped) { facts }
            }
        }
    }

    /// Cautions and the notice, above every selection rather than only the
    /// queue: a caution is what the user must know before approving the plan,
    /// and they may never open the queue at all.
    @ViewBuilder
    private var facts: some View {
        let cautions = digest.plan.cautions
        if !cautions.isEmpty || viewModel.notice != nil {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(cautions, id: \.self) { caution in
                    WorkbenchCautionBanner(text: PreviewView.describe(caution))
                }
                if let notice = viewModel.notice {
                    WorkbenchNoticeBar(text: notice) { viewModel.dismissNotice() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}

// MARK: - Needs a look

/// The review queue: the files where the app chose something on the user's
/// behalf, grouped by the kind of choice, each with the control that changes
/// it right there.
struct WorkbenchReviewList<Facts: View>: View {
    @Bindable var viewModel: MainViewModel
    let digest: PlanDigest
    @ViewBuilder var facts: Facts
    /// Files ticked or unticked from the queue, by the reason they were
    /// listed under, so a row stays where it was clicked. View state: it is
    /// how the queue is being read, not a decision about the plan.
    @State private var touched: [PlanEntry.ID: PlanDigest.Attention] = [:]

    var body: some View {
        // Read once: the plan's every file is walked to make them.
        let sections = WorkbenchQueueSection.sections(of: digest, keeping: touched)
        VStack(alignment: .leading, spacing: 0) {
            WorkbenchDetailHeader(
                title: localised("Needs a look"),
                subtitle: localised("Where Sortbot made a choice for you")
            )
            facts
            if sections.isEmpty {
                empty
            } else {
                list(sections)
            }
        }
    }

    private func list(_ sections: [WorkbenchQueueSection]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.entries) { entry in
                            row(entry, attention: section.attention)
                                .workbenchFileMenu(entry.candidate, viewModel: viewModel)
                                .lazyListRow(inset: 16)
                        }
                    } header: {
                        header(section.attention, count: section.entries.count)
                            .lazyListSectionHeader(inset: 16)
                    }
                }
                if viewModel.isReadingFiles {
                    lookingForSuggestions
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }
            .padding(.bottom, 8)
        }
        .lazyListScroller()
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(module: "Nothing needs a look")
                .font(.title3.weight(.semibold))
            Text(module: "Every file is going where its rule sends it.")
                .foregroundStyle(.secondary)
            if viewModel.isReadingFiles {
                lookingForSuggestions
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Said quietly and only while it runs. The plan is already complete and
    /// correct; this is the app looking for something to add.
    private var lookingForSuggestions: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(module: "Looking for anything worth suggesting…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func header(_ attention: PlanDigest.Attention, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: Self.symbol(for: attention))
                .accessibilityHidden(true)
            Text(Self.title(for: attention))
            Text(count.formatted())
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer()
            if attention == .suggestion {
                Text(module: "Suggested on this Mac. Nothing leaves it.")
                    .font(.caption)
                    .fontWeight(.regular)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    static func title(for attention: PlanDigest.Attention) -> String {
        switch attention {
        case .nameClash: localised("Name clashes")
        case .download: localised("In the cloud")
        case .suggestion: localised("Suggestions")
        case .unticked: localised("Unticked")
        }
    }

    static func symbol(for attention: PlanDigest.Attention) -> String {
        switch attention {
        case .nameClash: "doc.on.doc"
        case .download: "icloud.and.arrow.down"
        case .suggestion: "sparkles"
        case .unticked: "square"
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ entry: PlanEntry, attention: PlanDigest.Attention) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if attention == .unticked {
                Toggle(isOn: selectedBinding(entry, listedUnder: attention)) {
                    Text(entry.candidate.name)
                }
                .labelsHidden()
                .tidyCheckbox()
            }
            WorkbenchFileIcon(candidate: entry.candidate)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.candidate.name)
                    .foregroundStyle(entry.isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                note(entry, attention: attention)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            trailing(entry, attention: attention)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func note(_ entry: PlanEntry, attention: PlanDigest.Attention) -> some View {
        let destination = viewModel.destinationFolderName
        switch attention {
        case .nameClash:
            WorkbenchClashNote(entry: entry, destination: destination)
        case .download:
            let landing = WorkbenchNote.directory(
                entry.destinationDirectory,
                destination: destination
            )
            let reason = localised("Will be downloaded before it moves")
            Text(localised("\(reason) · \(landing)"))
                .lineLimit(1)
                .truncationMode(.middle)
        case .suggestion:
            if let suggestion = digest.suggestion(for: entry) {
                Text(
                    module: "\(suggestion.reading) — move to \(suggestion.destination)/ instead?"
                )
            }
        case .unticked:
            // Kept in the queue once ticked, so it says what ticking did.
            if entry.isSelected {
                Text(module: "Ticked, so it will move")
            } else {
                Text(module: "Stays where it is unless you tick it")
            }
        }
    }

    @ViewBuilder
    private func trailing(_ entry: PlanEntry, attention: PlanDigest.Attention) -> some View {
        switch attention {
        case .nameClash:
            WorkbenchConflictMenu(viewModel: viewModel, entry: entry)
        case .download, .unticked:
            WorkbenchFileSize(bytes: entry.candidate.byteSize)
                .font(.callout)
        case .suggestion:
            if let suggestion = digest.suggestion(for: entry) {
                WorkbenchSuggestionButtons(viewModel: viewModel, suggestion: suggestion)
                    .font(.callout)
            }
        }
    }

    private func selectedBinding(
        _ entry: PlanEntry,
        listedUnder attention: PlanDigest.Attention
    ) -> Binding<Bool> {
        Binding(
            get: { entry.isSelected },
            set: {
                touched[entry.id] = attention
                viewModel.setSelected($0, entryID: entry.id)
            }
        )
    }
}

/// What a name clash comes to, as the one line under the file's name: where it
/// lands under the resolution chosen, and why the choice was needed.
struct WorkbenchClashNote: View {
    let entry: PlanEntry
    let destination: String?

    var body: some View {
        Group {
            if let landing = WorkbenchNote.clashLanding(for: entry, destination: destination) {
                Text(localised("\(landing) · \(reason)"))
            } else {
                Text(reason)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private var reason: String {
        switch entry.resolution {
        case .replace:
            return localised("Replaces the file already there")
        case .skip:
            return localised("Stays where it is")
        case .keepBoth:
            return entry.conflict == .planCollision
                ? localised("Another file in this sort has the same name")
                : localised("A file with this name is already there")
        }
    }
}

// MARK: - One folder

/// One destination folder's files, a row each under column headings: tick,
/// name, where it lands when that is not simply the folder, and size. Sorted
/// by name or size from the headings, and readable at 48 files or 1,400.
///
/// Picked the Finder's way — click, ⌘-click, ⇧-click — for a rule to be made
/// from them, as the other layouts' rows are.
struct WorkbenchGroupList<Facts: View>: View {
    @Bindable var viewModel: MainViewModel
    let group: PlanGroup
    @ViewBuilder var facts: Facts
    @State private var sort: WorkbenchSort?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkbenchDetailHeader(title: group.title) {
                groupToggle
            }
            facts
            list
        }
    }

    /// Ticks or unticks the whole folder, and shows mixed when only some of it
    /// will move.
    private var groupToggle: some View {
        // Two sources make the mixed state: "any ticked" and "all ticked" agree
        // unless the folder is part-ticked. Both write through `setGroup`, and
        // the second write finds nothing left to change.
        let sources = [
            Binding(get: { group.entries.contains(where: \.isSelected) }, set: { setGroup($0) }),
            Binding(get: { group.entries.allSatisfy(\.isSelected) }, set: { setGroup($0) })
        ]
        return Toggle(sources: sources, isOn: \.self) {
            Text(moveSentence)
                .monospacedDigit()
        }
        .tidyCheckbox()
        .font(.callout)
    }

    private func setGroup(_ isOn: Bool) {
        let current = viewModel.plan?.groups.first { $0.id == group.id }
        if current?.entries.allSatisfy({ $0.isSelected == isOn }) != true {
            viewModel.setSelected(isOn, groupID: group.id)
        }
    }

    private var moveSentence: String {
        let moving = group.movingEntries.count
        let total = group.entries.count
        let heading = WorkbenchHeading(group)
        if let directory = heading.directory {
            let landing = WorkbenchNote.directory(
                directory,
                destination: viewModel.destinationFolderName
            )
            return localised("Move \(moving) of \(total) to \(landing)")
        }
        // A dated rule files across a folder per period, and each row says
        // which; the heading says how many, and where they sit.
        let folders = group.destinationDirectories.count
        if let parent = heading.sharedParent {
            let landing = WorkbenchNote.directory(
                parent,
                destination: viewModel.destinationFolderName
            )
            return localised("Move \(moving) of \(total) into \(folders) folders in \(landing)")
        }
        return localised("Move \(moving) of \(total) into \(folders) folders")
    }

    private var list: some View {
        // Read once for every row's "Lands as" cell, and the order once for
        // the rows and for a ⇧-click's run over them.
        let heading = WorkbenchHeading(group)
        let rows = WorkbenchSort.sorted(group.entries, by: sort)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(rows) { entry in
                        row(entry, heading: heading)
                            .pickableForRule(entry.id, viewModel: viewModel)
                            .workbenchFileMenu(entry.candidate, viewModel: viewModel)
                            .lazyListRow(inset: 16)
                    }
                } header: {
                    columnHeadings
                        .lazyListSectionHeader(inset: 16)
                }
            }
            .padding(.bottom, 8)
        }
        .lazyListScroller()
        .environment(\.pickableFiles, rows.map(\.id))
    }

    private var columnHeadings: some View {
        WorkbenchColumnsLayout {
            Color.clear
                .frame(height: 1)
                .accessibilityHidden(true)
            WorkbenchSortHeading(title: localised("Name"), column: .name, sort: $sort)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(module: "Lands as")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            WorkbenchSortHeading(title: localised("Size"), column: .size, sort: $sort)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ entry: PlanEntry, heading: WorkbenchHeading) -> some View {
        WorkbenchColumnsLayout {
            Toggle(isOn: Binding(
                get: { entry.isSelected },
                set: { viewModel.setSelected($0, entryID: entry.id) }
            )) {
                Text(entry.candidate.name)
            }
            .labelsHidden()
            .tidyCheckbox()

            HStack(spacing: 6) {
                WorkbenchFileIcon(candidate: entry.candidate)
                Text(entry.candidate.name)
                    .foregroundStyle(entry.isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            WorkbenchLandsAs(viewModel: viewModel, entry: entry, heading: heading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()

            WorkbenchFileSize(bytes: entry.candidate.byteSize)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// Where a file lands, when that is not simply its folder under its own name:
/// the name a rule or a clash gives it, the clash menu, the download, the
/// suggestion. A dash when there is nothing to add, so the column still scans.
struct WorkbenchLandsAs: View {
    @Bindable var viewModel: MainViewModel
    let entry: PlanEntry
    /// The folder's heading, read once by the list rather than by each row.
    let heading: WorkbenchHeading

    var body: some View {
        let landing = entry.isSelected ? WorkbenchNote.landing(for: entry, under: heading) : nil
        let suggestion = viewModel.suggestion(forEntry: entry)
        let isInCloud = entry.candidate.cloudStatus != .local
        // Words go to whichever piece has the cell to itself; the rest shrink
        // to their symbols, which keep their words for VoiceOver and on hover.
        let hasRoomForWords = landing == nil && entry.conflict == nil
        HStack(spacing: 6) {
            if !entry.isSelected {
                Text(module: "Stays put")
                    .foregroundStyle(.tertiary)
            } else if let landing {
                Text(landing)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(filedAs)
            }
            if entry.conflict != nil {
                WorkbenchConflictMenu(viewModel: viewModel, entry: entry)
            }
            if isInCloud {
                WorkbenchCloudBadge(
                    showsText: hasRoomForWords && entry.isSelected && suggestion == nil
                )
            }
            if let suggestion {
                Label {
                    Text(suggestion.reading)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.mint)
                }
                .labelStyle(WorkbenchLabelStyle(
                    showsTitle: hasRoomForWords && entry.isSelected && !isInCloud
                ))
                .help(Text(
                    module: "\(suggestion.reading) — move to \(suggestion.destination)/ instead?"
                ))
            }
            if entry.isSelected, landing == nil, entry.conflict == nil, !isInCloud,
               suggestion == nil {
                Text(verbatim: "—")
                    .foregroundStyle(.quaternary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
    }

    private var filedAs: Text {
        let destination = PreviewView.destinationToShow(for: entry, headingNames: heading.directory) ?? ""
        return Text(module: "Will be filed as \(destination)")
    }
}

// MARK: - What stays

/// Files no rule matched. They stay, but a suggestion can still send one
/// somewhere.
struct WorkbenchUnsortedList<Facts: View>: View {
    @Bindable var viewModel: MainViewModel
    let files: [FileCandidate]
    @ViewBuilder var facts: Facts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkbenchDetailHeader(
                title: localised("Unsorted"),
                subtitle: localised("No rule matched these, so they stay where they are.")
            )
            facts
            // Picked the Finder's way, for a rule to be made from them —
            // which is what a list of files no rule took is for.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(files) { candidate in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                WorkbenchFileIcon(candidate: candidate)
                                Text(candidate.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                WorkbenchFileSize(bytes: candidate.byteSize)
                                    .font(.callout)
                            }
                            if let suggestion = viewModel.suggestion(forCandidate: candidate) {
                                WorkbenchSuggestionLine(viewModel: viewModel, suggestion: suggestion)
                                    .padding(.leading, 26)
                            }
                        }
                        .pickableForRule(candidate.relativePath, viewModel: viewModel)
                        .contextMenu {
                            CreateRuleMenuItem(viewModel: viewModel, path: candidate.relativePath)
                        }
                        .lazyListRow(inset: 16)
                    }
                }
                .padding(.bottom, 8)
            }
            .lazyListScroller()
            .environment(\.pickableFiles, files.map(\.relativePath))
        }
    }
}

/// Files left alone on purpose, each with its reason and, on hover, what the
/// user could do about it.
struct WorkbenchSkippedList<Facts: View>: View {
    let files: [SkippedEntry]
    @ViewBuilder var facts: Facts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkbenchDetailHeader(
                title: localised("Skipped"),
                subtitle: localised("Left where they are on purpose.")
            )
            facts
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(files) { skipped in
                        HStack(spacing: 8) {
                            WorkbenchFileIcon(candidate: skipped.candidate)
                            Text(skipped.candidate.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            // The other half of the cloud badge: a file left
                            // behind because it is not on disk wears the same
                            // symbol as one about to be fetched, so the two
                            // read as one setting.
                            if skipped.reason == .dataless {
                                Label(module: "In the cloud", systemImage: "icloud")
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(.secondary)
                            }
                            Text(SkipWording.phrase(skipped.reason))
                                .foregroundStyle(.secondary)
                        }
                        .font(.body)
                        .help(SkipWording.explanation(for: skipped))
                        .lazyListRow(inset: 16)
                    }
                }
                .padding(.bottom, 8)
            }
            .lazyListScroller()
        }
    }
}
