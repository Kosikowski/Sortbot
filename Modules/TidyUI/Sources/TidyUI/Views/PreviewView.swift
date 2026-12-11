internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// The differentiator: the plan, in full, before anything moves.
struct PreviewView: View {
    @Bindable var viewModel: MainViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            planList
        }
        // A safe-area bar (not an overlay) so the list is inset *and* the
        // scroll edge effect extends under the bar, keeping content legible
        // beneath it — and drawn offscreen as the other layouts' bars are,
        // where the real one covered the whole plan.
        .tidyBar(edge: .bottom) { actionBar }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let summary = viewModel.summary {
                Text(summary)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
            if let elsewhere = viewModel.destinationFolderName {
                // Named, and named differently: filing into another folder is
                // not what "tidy this folder" leads anyone to expect, so the
                // sentence has to say so rather than quietly change one word.
                Text(module: "These files will be moved out to “\(elsewhere)”")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if case let .preview(folder, _, _, _) = viewModel.state {
                Text(module: "Destination: inside “\(folder.displayName)”")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let notice = viewModel.notice {
                NoticeLine(text: notice) { viewModel.dismissNotice() }
            }
            ForEach(viewModel.plan?.cautions ?? [], id: \.self) { caution in
                // A caution, not a refusal: this folder is the user's to tidy,
                // and the app's job is to make sure they know what it is before
                // they approve the plan — not to decide for them.
                Label {
                    Text(Self.describe(caution))
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.callout)
                .foregroundStyle(.orange)
            }

            if let sources = viewModel.ruleSourceSummary {
                RuleSourcesButton(viewModel: viewModel) {
                    Text(sources)
                }
                .font(.callout)
            }
            if viewModel.isReadingFiles {
                // Said quietly and only while it runs. The plan above is already
                // complete and correct; this is the app looking for something to
                // add, and it must not read as the preview being unfinished.
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(module: "Looking for anything worth suggesting…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    /// The plan, as one lazy stack: a group's header stays in view while its
    /// files scroll beneath it. Not a `List`, which a folder of a few hundred
    /// files made AppKit warn about — see `lazyListRow()`.
    private var planList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                if let plan = viewModel.plan {
                    // Disclosure rows, as spec 04 §4.2 draws them: a folder of
                    // several hundred files is otherwise several hundred rows
                    // with no way to put a category away once it has been read.
                    //
                    // The chevron is drawn and owned here, a real button, so the
                    // fold is a control people find and can reach by keyboard.
                    ForEach(plan.groups) { group in
                        Section {
                            if viewModel.isExpanded(groupID: group.id) {
                                let heading = group.destinationDirectory
                                ForEach(group.entries) { entry in
                                    entryRow(entry, in: group, headingNames: heading)
                                        .lazyListRow()
                                }
                            }
                        } header: {
                            groupHeader(group)
                                .lazyListSectionHeader()
                        }
                    }

                    if !plan.unsorted.isEmpty {
                        Section {
                            ForEach(plan.unsorted) { candidate in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(candidate.name)
                                        .foregroundStyle(.secondary)
                                    if let suggestion = viewModel.suggestion(forCandidate: candidate) {
                                        suggestionRow(suggestion)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .pickableForRule(candidate.relativePath, viewModel: viewModel)
                                .contextMenu {
                                    CreateRuleMenuItem(viewModel: viewModel, path: candidate.relativePath)
                                }
                                .lazyListRow()
                            }
                        } header: {
                            Label {
                                Text(module: "Unsorted — \(plan.unsorted.count) files won't move")
                            } icon: {
                                Image(systemName: "questionmark.folder")
                            }
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                            .lazyListSectionHeader()
                        }
                    }

                    if !plan.skipped.isEmpty {
                        Section {
                            ForEach(plan.skipped) { skipped in
                                HStack {
                                    Text(skipped.candidate.name)
                                    Spacer()
                                    // The other half of the cloud badge above. A
                                    // file left behind because it is not on disk
                                    // wears the same symbol as one about to be
                                    // fetched, so the two states read as one
                                    // choice — which is what the setting is.
                                    if skipped.reason == .dataless {
                                        Label(module: "In the cloud", systemImage: "icloud")
                                            .labelStyle(.iconOnly)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(SkipWording.phrase(skipped.reason))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .help(SkipWording.explanation(for: skipped))
                                .lazyListRow()
                            }
                        } header: {
                            Text(module: "Skipped")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                                .lazyListSectionHeader()
                        }
                    }
                }
            }
            .padding(.bottom, 8)
        }
        .lazyListScroller()
        .environment(
            \.pickableFiles,
            viewModel.plan.map { Self.pickableFiles(in: $0, isExpanded: viewModel.isExpanded(groupID:)) } ?? []
        )
    }

    /// The files this list shows that can be picked, in its order: those of
    /// the open groups, then the unsorted.
    static func pickableFiles(in plan: TidyPlan, isExpanded: (PlanGroup.ID) -> Bool) -> [String] {
        plan.groups.filter { isExpanded($0.id) }.flatMap { $0.entries.map(\.id) }
            + plan.unsorted.map(\.relativePath)
    }

    private func groupHeader(_ group: PlanGroup) -> some View {
        HStack {
            disclosureChevron(group)

            Toggle(
                isOn: Binding(
                    get: { group.entries.allSatisfy(\.isSelected) },
                    set: { viewModel.setSelected($0, groupID: group.ruleID) }
                )
            ) {
                Text(group.title)
                    .font(.body.weight(.medium))
            }
            .toggleStyle(.checkbox)

            Spacer()

            // A group is not promised one destination: a dated rule files by
            // period, so the heading says how many folders instead of naming
            // the first and being wrong about the rest. Each row then carries
            // its own.
            // The count follows the checkbox beside it. It used to be every
            // entry in the group, so unticking three files changed the header's
            // tick and the sentence at the top of the screen and left the
            // number in the middle saying twelve.
            let moving = group.movingEntries.count
            if let directory = group.destinationDirectory {
                Text(module: "\(moving) files → \(directory)/")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                let folders = group.destinationDirectories.count
                Text(module: "\(moving) files → \(folders) folders")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        // A section heading to VoiceOver, as the list's own headers were.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
        .contextMenu {
            RuleEditMenuItems(group: group, viewModel: viewModel)
        }
    }

    /// The fold control. A real `Button` rather than a tap gesture on the
    /// chevron, so it is reachable by keyboard and announces itself — the same
    /// rule the message bars in this app already follow.
    private func disclosureChevron(_ group: PlanGroup) -> some View {
        let isExpanded = viewModel.isExpanded(groupID: group.id)
        return Button {
            withAnimation(.fold(reduceMotion: reduceMotion)) {
                viewModel.setExpanded(!isExpanded, groupID: group.id)
            }
        } label: {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12)
        }
        .buttonStyle(.plain)
        .contentShape(.rect)
        .accessibilityLabel(
            isExpanded
                ? Text(module: "Hide the files in \(group.title)")
                : Text(module: "Show the files in \(group.title)")
        )
        .accessibilityValue(isExpanded ? Text(module: "Expanded") : Text(module: "Collapsed"))
    }

    private func entryRow(
        _ entry: PlanEntry,
        in group: PlanGroup,
        headingNames directory: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PreviewFileLine(entry: entry, viewModel: viewModel)
            if let destination = Self.destinationToShow(for: entry, headingNames: directory) {
                destinationLine(destination)
            }
            if let suggestion = viewModel.suggestion(forEntry: entry) {
                suggestionRow(suggestion)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pickableForRule(entry.id, viewModel: viewModel)
        .help(ruleHelp(entry, in: group))
    }

    /// Where this file is actually going, when the heading above does not
    /// already say it.
    ///
    /// Spec 03 §4.2 asks a file row for its destination, and the heading
    /// answers for most of them: an ordinary rule sends every file to one
    /// folder under the name it already has. It stops answering in two cases,
    /// and both were silent before — a rule that renames (the resolved name is
    /// what lands on disk and what undo restores from), and a dated rule, whose
    /// files are spread across a folder per period.
    ///
    /// A file resolved as *skip* is going nowhere, so it is given no
    /// destination to read.
    ///
    /// `nonisolated` because what a row has to say is a fact about the plan,
    /// not about the main actor — which is what lets it be tested without one.
    nonisolated static func destinationToShow(
        for entry: PlanEntry,
        in group: PlanGroup
    ) -> String? {
        destinationToShow(for: entry, headingNames: group.destinationDirectory)
    }

    /// The same answer, given the folder the group's heading names — or nil
    /// when it names none — so a caller drawing many rows of one group reads
    /// the heading once rather than once a row.
    nonisolated static func destinationToShow(
        for entry: PlanEntry,
        headingNames directory: String?
    ) -> String? {
        guard entry.resolution != .skip else { return nil }

        // Its own folder as well as its own name: the full path is the only
        // thing that is unambiguous once the heading has stopped naming one.
        guard directory != nil else { return entry.destinationRelativePath }
        return entry.wasRenamed ? entry.resolvedName : nil
    }

    private func destinationLine(_ destination: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.turn.down.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(destination)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(module: "Will be filed as \(destination)"))
    }

    /// What the app thinks the file might be, offered rather than applied. The
    /// wording hedges and the destination is spelled out, so accepting is a
    /// decision made with the answer in view rather than a leap of faith.
    private func suggestionRow(_ suggestion: CategorySuggestion) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .foregroundStyle(.secondary)

            Text(module: "\(suggestion.reading) — move to \(suggestion.destination)/ instead?")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Button(module: "Move There") {
                Task { await viewModel.accept(suggestion) }
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Button(module: "No Thanks") { viewModel.dismiss(suggestion) }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(.leading, 20)
    }

    /// How many unreadable things are named before the rest become a count.
    private static let namedUnreadableLimit = 3

    static func describe(_ caution: TidyCaution) -> String {
        switch caution {
        case let .holdsAProject(name):
            localised("This folder holds “\(name)”. Moving its files may stop it working.")
        case let .couldNotReadEverything(names):
            // Named, so the user can go and look. The plan below is an account
            // of the rest of the folder, and saying so is what keeps it from
            // passing as an account of all of it. Worded to cover a destination
            // folder too: a name already in one the app could not read goes
            // unspotted here, and surfaces as a skipped file on the receipt.
            localised("Sortbot couldn’t read \(listing(names)). Anything inside is left out of this plan.")
        }
    }

    private static func listing(_ names: [String]) -> String {
        guard names.count > namedUnreadableLimit else {
            return names.joined(separator: ", ")
        }
        let named = names.prefix(namedUnreadableLimit).joined(separator: ", ")
        let rest = localised("\(names.count - namedUnreadableLimit) more")
        return localised("\(named) and \(rest)")
    }

    private var actionBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                // Esc too, which asks first when the plan holds the person's
                // choices: see `MainViewModel.cancelPlan()`.
                Button(module: "Cancel") { viewModel.cancelPlan() }
                    .buttonStyle(.glass)
                    .tidyShortcut(.cancelAction)

                Button {
                    Task { await viewModel.tidy() }
                } label: {
                    Label(viewModel.primaryActionTitle, systemImage: "wand.and.sparkles")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(!viewModel.canTidy)
                .tidyShortcut(KeyboardShortcut(.return, modifiers: .command))
            }
            .padding(8)
        }
    }

}

/// The classic window's notice: something worth saying that is not worth
/// leaving the screen for, cleared by pressing it.
struct NoticeLine: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        // A real button, like the other message bars: the one thing a person
        // reading this with VoiceOver needs is to be able to reach it and
        // clear it.
        Button(action: dismiss) {
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(module: "Dismisses this message"))
    }
}

/// One file in the classic preview: its checkbox, its name, and what the tidy
/// will do about a name already taken where it lands.
struct PreviewFileLine: View {
    let entry: PlanEntry
    @Bindable var viewModel: MainViewModel

    var body: some View {
        HStack(spacing: 8) {
            // The box alone. As the toggle's label, the name took every click
            // on it, so a ⌘-click meant to pick the file for a rule unticked it
            // from the tidy instead.
            Toggle(
                isOn: Binding(
                    get: { entry.isSelected },
                    set: { viewModel.setSelected($0, entryID: entry.id) }
                )
            ) {
                Text(entry.candidate.name)
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            Text(entry.candidate.name)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            if entry.conflict != nil {
                conflictMenu
            }

            // Any file whose contents are not on disk, not only a fully
            // dataless one: a download still in flight is equally not there
            // yet, and the tidy will wait for it just the same.
            //
            // Reaching a group at all means the policy is "download, then
            // move" — the planner skips these outright under the other one —
            // so the badge can say what will happen rather than only that the
            // file is in the cloud.
            if entry.candidate.cloudStatus != .local {
                Label(module: "Will be downloaded", systemImage: "icloud.and.arrow.down")
                    .labelStyle(.iconOnly)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(Text(module: "Will be downloaded before it moves"))
            }

            Text(FileSizeText.string(entry.candidate.byteSize))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .contextMenu {
            // Deselecting a file keeps it out of this tidy; this keeps it out of
            // every tidy. Offered here because the preview is where a person
            // actually notices the file they never want moved.
            Button(module: "Never Move This") {
                Task { await viewModel.neverMove(entry.candidate) }
            }
            CreateRuleMenuItem(viewModel: viewModel, path: entry.id)
        }
    }

    private var conflictMenu: some View {
        Menu {
            Button(module: "Keep Both") { viewModel.setResolution(.keepBoth, entryID: entry.id) }
            Button(module: "Skip") { viewModel.setResolution(.skip, entryID: entry.id) }
            if entry.offersReplace {
                Button(module: "Replace", role: .destructive) {
                    viewModel.setResolution(.replace, entryID: entry.id)
                }
            }
        } label: {
            Text(Self.describe(entry.resolution))
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        // "keep both" alone said nothing of why there was a choice to make.
        .accessibilityLabel(Text(module: "Name taken: \(name)"))
    }

    /// The resolution's name as the other layouts' menus give it.
    private var name: String {
        switch entry.resolution {
        case .keepBoth: localised("Keep Both")
        case .skip: localised("Skip")
        case .replace: localised("Replace")
        }
    }

    private static func describe(_ resolution: ConflictResolution) -> String {
        switch resolution {
        case .keepBoth: localised("keep both")
        case .skip: localised("skip")
        case .replace: localised("replace")
        }
    }
}

#if DEBUG
#Preview("Preview", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.preview)
}

#Preview("Preview — dark", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.preview).preferredColorScheme(.dark)
}
#endif
