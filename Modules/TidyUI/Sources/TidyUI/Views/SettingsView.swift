public import SwiftUI
internal import AppKit
internal import TidyDomain

public struct SettingsView<TestingTab: View>: View {
    @State private var viewModel: SettingsViewModel
    private let testingTab: TestingTab?
    /// Shared with the main window, which sends Settings to a rule or a folder.
    /// Absent in previews, where the tabs simply switch by themselves.
    @Environment(SettingsNavigator.self) private var navigator: SettingsNavigator?
    @State private var localTab: SettingsNavigator.Tab = .general

    /// Settings with a StoreKit tab for trying out purchases, which only a debug
    /// build is given. Its name is not translated: nobody outside development
    /// ever sees it.
    public init(viewModel: SettingsViewModel, @ViewBuilder testingTab: () -> TestingTab) {
        self._viewModel = State(initialValue: viewModel)
        self.testingTab = testingTab()
    }

    public var body: some View {
        TabView(selection: selectedTab) {
            Tab(value: SettingsNavigator.Tab.general) {
                GeneralSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "General", systemImage: "gearshape")
            }
            Tab(value: SettingsNavigator.Tab.rules) {
                RulesSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "Rules", systemImage: "list.bullet")
            }
            Tab(value: SettingsNavigator.Tab.folders) {
                FoldersSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "Folders", systemImage: "folder")
            }
            Tab(value: SettingsNavigator.Tab.exclusions) {
                ExclusionsSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "Exclusions", systemImage: "nosign")
            }
            // Last, after the tabs that set the app up: buying is not part of
            // setting it up, and the screenshot run finds the others by place.
            Tab(value: SettingsNavigator.Tab.pro) {
                ProSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "Pro", systemImage: "checkmark.seal")
            }
            if let testingTab {
                Tab(value: SettingsNavigator.Tab.testing) {
                    testingTab
                } label: {
                    Label {
                        Text(verbatim: "StoreKit")
                    } icon: {
                        Image(systemName: "hammer")
                    }
                }
            }
        }
        .frame(width: 640, height: 540)
        .task { await viewModel.reload() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            Task { await viewModel.reload() }
        }
        .safeAreaInset(edge: .bottom) {
            if let warning = viewModel.warning {
                // A bar rather than a bordered control, but a real button: a
                // tap gesture on a Label is invisible to VoiceOver and to the
                // keyboard, which leaves the only way to dismiss this to people
                // who can see it and use a mouse.
                Button { viewModel.dismissWarning() } label: {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.thinMaterial)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(module: "Dismisses this message"))
            }
        }
    }
}

extension SettingsView {
    /// The navigator's tab when there is one, so the main window can switch it.
    var selectedTab: Binding<SettingsNavigator.Tab> {
        Binding(
            get: { navigator?.tab ?? localTab },
            set: { tab in
                if let navigator { navigator.tab = tab } else { localTab = tab }
            }
        )
    }
}

extension SettingsView where TestingTab == EmptyView {
    public init(viewModel: SettingsViewModel) {
        self._viewModel = State(initialValue: viewModel)
        self.testingTab = nil
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var isChoosingDestination = false

    var body: some View {
        Form {
            Section(module: "Tidying") {
                Toggle(
                    module: "Include files inside subfolders",
                    isOn: binding(\.snapshot.options.includesSubfolders, viewModel.setIncludesSubfolders)
                )
                Toggle(
                    module: "Remove folders left empty",
                    isOn: binding(\.snapshot.options.removesEmptiedFolders, viewModel.setRemovesEmptiedFolders)
                )
                Toggle(
                    module: "Sort loose folders too, not only files",
                    isOn: binding(\.snapshot.options.movesFolders, viewModel.setMovesFolders)
                )
                Text(module: "Apps and other bundles are always treated as single items, never opened up.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(module: "Where tidied files go") {
                Picker(
                    module: "Put them",
                    selection: Binding(
                        get: { viewModel.snapshot.destination.folderID != nil },
                        set: { intoAnotherFolder in
                            // Choosing "another folder" cannot act on its own —
                            // there is no folder yet, and the panel below is the
                            // grant. Going back to in place is immediate.
                            guard !intoAnotherFolder else {
                                isChoosingDestination = true
                                return
                            }
                            Task { await viewModel.setDestinationInPlace() }
                        }
                    )
                ) {
                    Text(module: "In the folder being tidied").tag(false)
                    Text(module: "In another folder").tag(true)
                }
                .pickerStyle(.inline)

                if viewModel.snapshot.destination.folderID != nil {
                    HStack {
                        Text(viewModel.snapshot.destinationFolder?.path
                            ?? localised("This folder can no longer be opened"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Spacer()
                        Button(module: "Choose…") { isChoosingDestination = true }
                            .buttonStyle(.borderless)
                    }

                    Toggle(
                        module: "Give each tidy its own dated folder",
                        isOn: Binding(
                            get: { viewModel.snapshot.destination.isDated },
                            set: { value in
                                Task { await viewModel.setDestinationIsDated(value) }
                            }
                        )
                    )
                    Text(module: "Files go into “\(SettingsViewModel.datedFolderExample())”, then their rules' folders.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(module: "When a file of the same name exists") {
                Picker(
                    module: "Then",
                    selection: binding(\.snapshot.options.defaultConflictResolution, viewModel.setConflictResolution)
                ) {
                    Text(module: "Keep both").tag(ConflictResolution.keepBoth)
                    Text(module: "Skip the file").tag(ConflictResolution.skip)
                    Text(module: "Replace it").tag(ConflictResolution.replace)
                }
                .pickerStyle(.inline)
            }

            Section(module: "Files not downloaded from iCloud") {
                Picker(
                    module: "Then",
                    selection: binding(\.snapshot.options.datalessPolicy, viewModel.setDatalessPolicy)
                ) {
                    Text(module: "Leave them where they are").tag(DatalessPolicy.skip)
                    Text(module: "Download, then move").tag(DatalessPolicy.download)
                }
                .pickerStyle(.inline)
            }

            Section(module: "Starting up") {
                Toggle(
                    module: "Keep Tidy Folders in the menu bar after logging in",
                    isOn: binding(\.snapshot.loginItem.isOn, viewModel.setLaunchAtLogin)
                )
                Text(
                    viewModel.snapshot.loginItem.remediation
                        ?? localised(
                            "You can also turn this off in System Settings › General › Login Items."
                        )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $isChoosingDestination,
            allowedContentTypes: [.folder]
        ) { result in
            // The open panel is the grant: picking the folder here is what gives
            // the app access to write into it.
            guard case let .success(url) = result else { return }
            Task { await viewModel.setDestinationFolder(at: url) }
        }
    }

    private func binding<Value: Sendable>(
        _ keyPath: KeyPath<SettingsViewModel, Value>,
        _ setter: @escaping @Sendable (Value) async -> Void
    ) -> Binding<Value> {
        Binding(
            get: { viewModel[keyPath: keyPath] },
            set: { newValue in Task { await setter(newValue) } }
        )
    }
}

/// The unlock on a tab of its own: the one place it can be bought or restored
/// without first running out of free tidies.
private struct ProSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        Form {
            UnlockSettingsSection(viewModel: viewModel)
        }
        .formStyle(.grouped)
    }
}

private struct RulesSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var editor: RuleEditorViewModel?
    @State private var isConfirmingReset = false
    @Environment(SettingsNavigator.self) private var navigator: SettingsNavigator?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // One list, one order, said once: there is nothing else deciding
            // where a file goes.
            Text(module: "Files are checked against these rules from the top. The first rule that fits decides which folder a file goes into, and a file no rule fits stays where it is. A folder's own rules, set in Folders, are checked ahead of these.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

            if let notice = viewModel.ruleNotice {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(notice)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        viewModel.dismissRuleNotice()
                    } label: {
                        Label(module: "Dismiss", systemImage: "xmark")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help(Text(module: "Dismiss"))
                    .accessibilityHint(Text(module: "Dismisses this message"))
                }
                .font(.callout)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            // A List rather than a Form: on macOS only a List turns `onMove`
            // into drag-to-reorder.
            List {
                Section {
                    ForEach(viewModel.snapshot.customRules) { rule in
                        CustomRuleRow(rule: rule, viewModel: viewModel)
                    }
                    .onMove { source, destination in
                        Task { await viewModel.moveCustomRules(fromOffsets: source, toOffset: destination) }
                    }
                } header: {
                    HStack {
                        Text(module: "Rules")
                        Spacer()
                        Button {
                            editor = viewModel.makeRuleEditor()
                        } label: {
                            Label(module: "Add Rule…", systemImage: "plus")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("rules.add")
                    }
                } footer: {
                    Text(module: "Drag a rule to change its place. Put a narrow rule above a broad one that also fits its files — a .psd is an image too, so Design sits above Images.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        // A List footer is one line unless told otherwise.
                        .lineLimit(nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .listStyle(.inset)

            Divider()

            HStack {
                Spacer()
                Button(module: "Restore Default Rules…") { isConfirmingReset = true }
                    .accessibilityIdentifier("rules.reset")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .sheet(item: $editor) { editor in
            RuleEditorView(viewModel: editor) { self.editor = nil }
        }
        // A rule asked for from the main window's plan, opened where a change
        // to it reaches that plan. Taken only once that is known: taking it
        // restarts this task.
        .task(id: navigator?.pendingRule) {
            guard let pending = navigator?.pendingRule else { return }
            let opening = await viewModel.opening(rule: pending.id, from: pending.folder)
            guard navigator?.takePendingRule() == pending else { return }
            switch opening {
            case let .editor(rule):
                editor = viewModel.makeRuleEditor(editing: rule)
            case let .inFolder(folder):
                navigator?.handOver(pending.id, to: folder)
            case .unavailable:
                break
            }
        }
        // Says what goes and what stays before anything does: this deletes the
        // user's own rules, and there is no undo for it.
        .confirmationDialog(
            Text(module: "Restore the rules Tidy Folders came with?"),
            isPresented: $isConfirmingReset
        ) {
            Button(module: "Restore Default Rules", role: .destructive) {
                Task { await viewModel.resetRulesToShipped() }
            }
            Button(module: "Cancel", role: .cancel) {}
        } message: {
            Text(module: "The list goes back to the rules Tidy Folders came with, in their original order and folders: the kinds switched on, the examples switched off. Rules you wrote are deleted. Rules you gave a single folder are kept, and no files are moved.")
        }
    }
}

/// One rule in the list: switched on or off by its checkbox, and read back as
/// the sentence that built it, since its name is often just its folder.
private struct CustomRuleRow: View {
    let rule: TidyRule
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            // The example rules ship off, so a rule needs a way to be switched
            // on that is not "delete and rewrite".
            Toggle(
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { value in
                        Task { await viewModel.setCustomRuleEnabled(value, id: rule.id) }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.name)
                    // Worked out once for the text and its tooltip, which both
                    // want it: it decomposes and recompiles the rule.
                    let summary = self.summary
                    // Two lines at most: a list of name patterns can run to
                    // twenty, and the whole sentence is a hover away.
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(summary)
                }
            }
            .toggleStyle(.checkbox)

            Spacer()

            EditRuleButton(rule: rule) { viewModel.makeRuleEditor(editing: rule) }
            Button(role: .destructive) {
                Task { await viewModel.deleteCustomRule(id: rule.id) }
            } label: {
                Label(module: "Delete", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }

    private var summary: String {
        RuleEditorViewModel.sentence(for: rule)
            ?? localised("Moves the files it matches to \(rule.destinationSubpath)")
    }
}

/// A rule's folder, marked as a folder so it does not read as a second copy of
/// the rule's name beside it.
private struct RuleFolderField: View {
    /// The folder glyph and the gap after it, so a column header can sit over
    /// the text rather than the glyph.
    static let iconWidth: CGFloat = 24

    @Binding var destination: String
    var isEditing: FocusState<Bool>.Binding
    let ruleName: String
    let commit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
                .frame(width: Self.iconWidth - 6)
                .accessibilityHidden(true)
            TextField(module: "Folder", text: $destination)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .focused(isEditing)
                .onSubmit(commit)
                .onChange(of: isEditing.wrappedValue) { _, focused in
                    if !focused { commit() }
                }
                .accessibilityLabel(Text(module: "Folder for \(ruleName)"))
                .help(Text(module: "The folder these files go into, inside the folder you tidy"))
        }
    }
}

private struct FoldersSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var editingProfile: FolderProfileViewModel?
    @Environment(SettingsNavigator.self) private var navigator: SettingsNavigator?

    var body: some View {
        Form {
            Section(module: "Remembered folders") {
                if viewModel.snapshot.folders.isEmpty {
                    Text(module: "Folders you tidy appear here, so you can open them again in one click.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.snapshot.folders) { folder in
                        FolderRow(
                            folder: folder,
                            edit: { editingProfile = viewModel.makeProfileEditor(for: folder) },
                            forget: { Task { await viewModel.forgetFolder(id: folder.id) } }
                        )
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editingProfile) { profile in
            FolderProfileView(viewModel: profile) { editingProfile = nil }
        }
        // A folder asked for from the main window — the one whose plan it is.
        .task(id: navigator?.pendingFolder) {
            guard navigator?.pendingFolder != nil, navigator?.tab == .folders else { return }
            await viewModel.reload()
            let rule = navigator?.takePendingFolderRule()
            guard let id = navigator?.takePendingFolder(),
                  let folder = viewModel.snapshot.folders.first(where: { $0.id == id })
            else { return }
            editingProfile = viewModel.makeProfileEditor(for: folder, opening: rule)
        }
    }
}

private struct FolderRow: View {
    let folder: FolderSummary
    let edit: () -> Void
    let forget: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.displayName)
                Text(folder.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(scope)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if folder.hasLostAccess {
                Label(module: "Access lost", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(Text(module: "Open this folder again to restore access"))
            }

            Button(module: "Rules…", action: edit)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("folders.rules.\(folder.displayName)")

            Button(module: "Forget", role: .destructive, action: forget)
                .buttonStyle(.borderless)
        }
    }

    private var scope: String {
        var parts: [String] = []
        if folder.watchPolicy.isEnabled {
            parts.append(localised("Watched"))
        }
        guard !folder.usesGlobalRulesOnly else {
            parts.append(localised("uses the global rules"))
            return parts.joined(separator: " · ")
        }
        if folder.ownRuleCount > 0 {
            parts.append(localised("\(folder.ownRuleCount) own rules"))
        }
        if folder.ownRuleOverrideCount > 0 {
            parts.append(localised("Main list changes: \(folder.ownRuleOverrideCount)"))
        }
        return parts.joined(separator: ", ")
    }
}

private func gracePeriodLabel(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    switch hours {
    case ..<24: return localised("\(hours) hours")
    default: return localised("\(hours / 24) days")
    }
}

/// The three answers to "where does this folder file", as one pickable value.
///
/// Following the global setting is a real third choice, not the absence of one:
/// it is what keeps a profile additive, since a folder that has never been told
/// otherwise picks up later changes to the global setting.
private enum FolderFilingChoice: Hashable {
    case followsGlobal
    case inPlace
    case anotherFolder

    init(_ destination: FolderDestination) {
        switch destination.setting {
        case .none: self = .followsGlobal
        case .inPlace: self = .inPlace
        case .folder: self = .anotherFolder
        }
    }
}

private struct FolderProfileView: View {
    /// An hour as the reader's Mac writes it — "17:00" or "5 PM" — rather than
    /// as a 24-hour clock everyone is assumed to use.
    static func hourLabel(_ hour: Int, calendar: Calendar = .current) -> String {
        let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(
            Date.FormatStyle(
                date: .omitted,
                time: .shortened,
                locale: calendar.locale ?? .current,
                calendar: calendar,
                timeZone: calendar.timeZone
            )
        )
    }

    @Bindable var viewModel: FolderProfileViewModel
    let dismiss: () -> Void

    @State private var editor: RuleEditorViewModel?
    @State private var isChoosingDestination = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(viewModel.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(16)

            Divider()

            Form {
                // Above the switches that raise it, because it is about both of
                // them and about nothing else on this sheet.
                if let offer = viewModel.launchAtLoginOffer {
                    Section {
                        Label {
                            Text(offer)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "power")
                        }

                        HStack {
                            Spacer()
                            Button(module: "Not Now") {
                                viewModel.declineLaunchAtLoginOffer()
                            }
                            .buttonStyle(.glass)

                            Button(module: "Open at Login") {
                                Task { await viewModel.acceptLaunchAtLoginOffer() }
                            }
                            .buttonStyle(.glassProminent)
                        }
                    }
                }

                Section(module: "Where this folder's files go") {
                    Picker(
                        module: "Put them",
                        selection: Binding(
                            get: { FolderFilingChoice(viewModel.destination) },
                            set: { choice in
                                Task {
                                    switch choice {
                                    case .followsGlobal:
                                        await viewModel.setDestinationFollowsGlobal()
                                    case .inPlace:
                                        await viewModel.setDestinationInPlace()
                                    // No folder is chosen yet, and the panel
                                    // below is the grant — so this one cannot
                                    // act on its own.
                                    case .anotherFolder: isChoosingDestination = true
                                    }
                                }
                            }
                        )
                    ) {
                        Text(module: "The same as every other folder")
                            .tag(FolderFilingChoice.followsGlobal)
                        Text(module: "In this folder")
                            .tag(FolderFilingChoice.inPlace)
                        Text(module: "In another folder")
                            .tag(FolderFilingChoice.anotherFolder)
                    }
                    .pickerStyle(.inline)

                    if viewModel.destination.setting?.folderID != nil {
                        HStack {
                            Text(viewModel.destination.folderPath
                                ?? localised("This folder can no longer be opened"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                            Spacer()
                            Button(module: "Choose…") { isChoosingDestination = true }
                                .buttonStyle(.borderless)
                        }

                        Toggle(
                            module: "Give each tidy its own dated folder",
                            isOn: Binding(
                                get: { viewModel.destination.setting?.isDated ?? false },
                                set: { value in
                                    Task { await viewModel.setDestinationIsDated(value) }
                                }
                            )
                        )
                    }

                    if viewModel.destination.followsGlobal {
                        Text(module: "Changing it in Settings › General changes it here too.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section(module: "Watching") {
                    Toggle(
                        module: "Keep an eye on this folder",
                        isOn: Binding(
                            get: { viewModel.watchPolicy.isEnabled },
                            set: { value in Task { await viewModel.setWatching(value) } }
                        )
                    )
                    Text(module: "Tidy Folders will tell you when files are ready, and never move anything on its own.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if viewModel.watchPolicy.isEnabled {
                        Picker(
                            module: "Leave new files alone for",
                            selection: Binding(
                                get: { viewModel.watchPolicy.gracePeriodSeconds },
                                set: { value in Task { await viewModel.setGracePeriod(seconds: value) } }
                            )
                        ) {
                            ForEach(WatchPolicy.offeredGracePeriods, id: \.self) { seconds in
                                Text(gracePeriodLabel(seconds)).tag(seconds)
                            }
                        }

                        if !viewModel.watchPolicy.learnedExceptions.isEmpty {
                            DisclosureGroup(module: "Files you moved back (\(viewModel.watchPolicy.learnedExceptions.count))") {
                                ForEach(Array(viewModel.watchPolicy.learnedExceptions).sorted(), id: \.self) { path in
                                    HStack {
                                        Text(path)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Button(module: "Forget", role: .destructive) {
                                            Task { await viewModel.forgetException(path) }
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                    }
                }

                Section(module: "Remind me") {
                    Toggle(
                        module: "Remind me to tidy this folder",
                        isOn: Binding(
                            get: { viewModel.schedule.isEnabled },
                            set: { value in Task { await viewModel.setScheduleEnabled(value) } }
                        )
                    )

                    if viewModel.schedule.isEnabled {
                        Picker(
                            module: "How often",
                            selection: Binding(
                                get: { viewModel.schedule.cadence },
                                set: { value in Task { await viewModel.setScheduleCadence(value) } }
                            )
                        ) {
                            Text(module: "Every day").tag(TidySchedule.Cadence.daily)
                            ForEach(1 ... 7, id: \.self) { weekday in
                                Text(FolderProfileViewModel.weekdayName(weekday))
                                    .tag(TidySchedule.Cadence.weekly(weekday: weekday))
                            }
                        }

                        Picker(
                            module: "At",
                            selection: Binding(
                                get: { viewModel.schedule.hour },
                                set: { value in
                                    Task { await viewModel.setScheduleTime(hour: value, minute: 0) }
                                }
                            )
                        ) {
                            ForEach(0 ... 23, id: \.self) { hour in
                                Text(verbatim: Self.hourLabel(hour)).tag(hour)
                            }
                        }
                    }

                    // The schedule read back as a sentence, so the two pickers
                    // above are confirmed rather than left to be assembled in
                    // the reader's head.
                    Text(viewModel.scheduleDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(
                        viewModel.reminderHint
                            ?? localised(
                                "A reminder only offers — nothing is moved until you approve the plan."
                            )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(module: "Archive instead of sorting") {
                    Toggle(
                        module: "Sweep everything into dated folders",
                        isOn: Binding(
                            get: { viewModel.hasArchiveSweep },
                            set: { value in Task { await viewModel.setArchiveSweep(value) } }
                        )
                    )
                    // Read at render time: a month written into the catalog is
                    // right for one month and stale for every one after it.
                    Text(FolderProfileViewModel.archiveSweepDescription())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    ForEach(viewModel.ruleSettings) { rule in
                        FolderRuleRow(rule: rule, viewModel: viewModel)
                    }
                    Text(module: "Switch a rule off here, or send its files somewhere else, without changing it for other folders. Untouched rules follow the main list, including changes made to it later.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    HStack {
                        Text(module: "The main list, in this folder")
                        Spacer()
                        Text(module: "Folder they go into")
                    }
                }

                Section(module: "Rules for this folder only") {
                    if viewModel.hasNoOwnRules {
                        Text(module: "Add a rule here to change what happens in this folder without affecting the others. It is checked ahead of the global rules.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        // A List of its own, sized to its rows: in a Form
                        // `onMove` is no drag at all, and order is priority.
                        List {
                            ForEach(viewModel.rules) { rule in
                                FolderOwnRuleRow(rule: rule, viewModel: viewModel)
                            }
                            .onMove { source, destination in
                                Task { await viewModel.moveOwnRules(fromOffsets: source, toOffset: destination) }
                            }
                        }
                        .listStyle(.plain)
                        .scrollDisabled(true)
                        .scrollContentBackground(.hidden)
                        .frame(height: CGFloat(viewModel.rules.count) * FolderOwnRuleRow.height)

                        if viewModel.rules.count > 1 {
                            Text(module: "Checked from the top, ahead of the main list. Drag a rule to change its place.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        editor = viewModel.makeRuleEditor()
                    } label: {
                        Label(module: "Add Rule…", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if let message = viewModel.message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(module: "Done", action: dismiss)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 600, height: 480)
        .task {
            await viewModel.load()
            editor = viewModel.takeRuleToOpen()
        }
        .fileImporter(
            isPresented: $isChoosingDestination,
            allowedContentTypes: [.folder]
        ) { result in
            // The open panel is the grant: picking the folder here is what
            // gives the app access to write into it.
            guard case let .success(url) = result else { return }
            Task { await viewModel.setDestinationFolder(at: url) }
        }
        .sheet(item: $editor) { editor in
            RuleEditorView(viewModel: editor) { self.editor = nil }
        }
    }
}

/// One of a folder's own rules: on or off, read back as its sentence, with
/// Edit and Delete — the same row the main list has.
private struct FolderOwnRuleRow: View {
    /// A row's height in the list sized to hold them all.
    static let height: CGFloat = 50

    let rule: TidyRule
    @Bindable var viewModel: FolderProfileViewModel

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle(
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { value in Task { await viewModel.setOwnRuleEnabled(value, id: rule.id) } }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.name)
                    let summary = RuleEditorViewModel.sentence(for: rule)
                        ?? localised("Moves the files it matches to \(rule.destinationSubpath)")
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(summary)
                }
            }
            .toggleStyle(.checkbox)

            Spacer()

            EditRuleButton(rule: rule) { viewModel.makeRuleEditor(editing: rule) }
            Button(role: .destructive) {
                Task { await viewModel.deleteRule(rule.id) }
            } label: {
                Label(module: "Delete", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .frame(height: Self.height - 8)
    }
}

/// One rule of the main list as a single folder sees it: the effective setting,
/// plus a way back to the global one when this folder has taken it over.
private struct FolderRuleRow: View {
    let rule: FolderRuleSetting
    @Bindable var viewModel: FolderProfileViewModel

    @State private var destination: String = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack {
            Toggle(
                rule.setting.name,
                isOn: Binding(
                    get: { rule.setting.isEnabled },
                    set: { value in
                        Task { await viewModel.setRuleEnabled(value, id: rule.id) }
                    }
                )
            )
            .toggleStyle(.checkbox)
            // The rule as it now reads, not as the kind shipped: an edited
            // Images may no longer take every image.
            .help(rule.rule.flatMap(RuleEditorViewModel.sentence(for:)) ?? "")

            Spacer()

            RuleFolderField(
                destination: $destination,
                isEditing: $isEditing,
                ruleName: rule.setting.name,
                commit: commit
            )
            .frame(width: 180)

            // Shown only where there is something to undo: a rule this
            // folder has taken over has stopped following the global setting,
            // and nothing else on screen would say so.
            if rule.isOverridden {
                Button {
                    Task { await viewModel.resetRule(id: rule.id) }
                } label: {
                    Label(module: "Use the global setting", systemImage: "arrow.uturn.backward")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(Text(module: "Use the global setting"))
            }
        }
        .background {
            // Asked for from the plan, which it is changing for this folder.
            if viewModel.highlightedRule == rule.id {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.16))
                    .padding(-4)
            }
        }
        .onAppear { destination = rule.setting.destinationSubpath }
        // The stored value is the truth, and a refused edit leaves it untouched.
        // Skipped while the field has focus, so a resync never overwrites live
        // typing.
        .onChange(of: rule.setting.destinationSubpath) { _, stored in
            guard !isEditing else { return }
            destination = stored
        }
    }

    @MainActor
    private func commit() {
        let edited = destination
        guard edited != rule.setting.destinationSubpath else { return }
        Task {
            await viewModel.setRuleDestination(edited, id: rule.id)
            destination = viewModel.destination(forRule: rule.id) ?? edited
        }
    }
}

/// Opens a rule in the sentence builder — where the sentence builder can hold
/// it exactly.
///
/// Where it cannot, there is no button and a note says why rather than a
/// disabled control with no explanation. A rule using a glob, a nested
/// condition, a dated destination or a size that is not a whole number of
/// megabytes is beyond the ten clauses this editor draws, and an editor that
/// cannot represent a rule cannot write it back unchanged.
private struct EditRuleButton: View {
    let rule: TidyRule
    let makeEditor: () -> RuleEditorViewModel?

    @State private var editor: RuleEditorViewModel?

    var body: some View {
        Group {
            if RuleRoundTrip.editableDrafts(for: rule) != nil {
                Button {
                    editor = makeEditor()
                } label: {
                    Label(module: "Edit", systemImage: "pencil")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("rules.edit.\(rule.id.rawValue)")
                .help(Text(module: "Edit this rule"))
            } else {
                Image(systemName: "pencil.slash")
                    .foregroundStyle(.tertiary)
                    .help(Text(module: "This rule does more than the sentence builder can show, so it can't be edited here. Delete it and write a new one to change it."))
                    .accessibilityLabel(Text(module: "This rule can't be edited here"))
            }
        }
        .sheet(item: $editor) { editor in
            RuleEditorView(viewModel: editor) { self.editor = nil }
        }
    }
}

private struct ExclusionsSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var newPattern = ""
    @State private var pinnedTag = ""
    @State private var isChoosingIgnoredFile = false
    @FocusState private var isEditingTag: Bool

    var body: some View {
        Form {
            Section(module: "Always leave alone") {
                Toggle(
                    module: "Hidden files",
                    isOn: Binding(
                        get: { viewModel.snapshot.exclusions.skipsHiddenFiles },
                        set: { value in Task { await viewModel.setSkipsHiddenFiles(value) } }
                    )
                )
                Toggle(
                    module: "Aliases and symbolic links",
                    isOn: Binding(
                        get: { viewModel.snapshot.exclusions.skipsSymbolicLinks },
                        set: { value in Task { await viewModel.setSkipsSymbolicLinks(value) } }
                    )
                )
            }

            Section(module: "Pinned tag") {
                TextField(module: "Finder tag, e.g. Pinned", text: $pinnedTag)
                    .labelsHidden()
                    .focused($isEditingTag)
                    .onSubmit { commitPinnedTag() }
                    // Clicking away is how most people leave a text field.
                    // Without this the tag they typed was simply discarded, and
                    // the category field two tabs over already knew better.
                    .onChange(of: isEditingTag) { _, focused in
                        if !focused { commitPinnedTag() }
                    }
                Text(module: "Files with this Finder tag are never moved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if viewModel.ignoredPaths.isEmpty {
                    Text(module: "Nothing yet. Right-click a file in the preview and choose “Never Move This”, or drop one here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.ignoredPaths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(role: .destructive) {
                                Task { await viewModel.removeIgnoredPath(path) }
                            } label: {
                                Label(module: "Remove", systemImage: "minus.circle")
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help(Text(module: "Let Tidy Folders move this again"))
                        }
                    }
                }

                HStack {
                    Text(module: "Files here are never moved, in any folder you tidy.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(module: "Add…") { isChoosingIgnoredFile = true }
                        .buttonStyle(.borderless)
                }
            } header: {
                Text(module: "Never move these")
            }
            // The whole section takes a drop, which is how the spec asks for
            // things to get on this list. Without it the only way on was the
            // preview's context menu — and there was no way back off at all.
            .dropDestination(for: URL.self) { urls, _ in
                Task {
                    for url in urls { await viewModel.addIgnoredFile(at: url) }
                }
                return !urls.isEmpty
            }

            Section(module: "Name patterns") {
                ForEach(viewModel.snapshot.exclusions.ignoredNameGlobs, id: \.self) { pattern in
                    HStack {
                        Text(pattern)
                        Spacer()
                        Button(role: .destructive) {
                            Task { await viewModel.removeIgnoredPattern(pattern) }
                        } label: {
                            Label(module: "Remove", systemImage: "minus.circle")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }

                HStack {
                    TextField(module: "Pattern, e.g. *.tmp", text: $newPattern)
                        .labelsHidden()
                        .onSubmit(addPattern)
                    Button(module: "Add", action: addPattern)
                        .disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $isChoosingIgnoredFile,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            guard case let .success(urls) = result else { return }
            Task {
                for url in urls { await viewModel.addIgnoredFile(at: url) }
            }
        }
        .onAppear { pinnedTag = storedTag }
        // The stored tag is the truth: it is trimmed on the way in, and dropped
        // altogether when it is blank. Following it back is what stops the
        // field claiming a tag that was never kept.
        .onChange(of: storedTag) { _, stored in
            guard !isEditingTag else { return }
            pinnedTag = stored
        }
    }

    private var storedTag: String {
        viewModel.snapshot.exclusions.pinnedTag ?? ""
    }

    @MainActor
    private func commitPinnedTag() {
        let edited = pinnedTag
        guard edited != storedTag else { return }
        Task {
            await viewModel.setPinnedTag(edited)
            pinnedTag = storedTag
        }
    }

    private func addPattern() {
        let pattern = newPattern
        newPattern = ""
        Task { await viewModel.addIgnoredPattern(pattern) }
    }
}
