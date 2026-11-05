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
            Section(module: "Sorting") {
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

            Section(module: "Where sorted files go") {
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
                    Text(module: "In the folder being sorted").tag(false)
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
                        module: "Give each sort its own dated folder",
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

            // Each "Then" is told apart for VoiceOver by the question it
            // answers, its section's heading: two choices both read "Then"
            // said nothing about which was which.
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
                .accessibilityLabel(Text(module: "When a file of the same name exists"))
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
                .accessibilityLabel(Text(module: "Files not downloaded from iCloud"))
            }

            Section(module: "Starting up") {
                Toggle(
                    module: "Keep Sortbot in the menu bar after logging in",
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
            Text(module: "Files are checked against these rules from the top. The first rule that fits decides which folder a file goes into, and a file no rule fits stays where it is. A rule applies to every folder unless you give it to particular ones.")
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
            Text(module: "Restore the rules Sortbot came with?"),
            isPresented: $isConfirmingReset
        ) {
            Button(module: "Restore Default Rules", role: .destructive) {
                Task { await viewModel.resetRulesToShipped() }
            }
            Button(module: "Cancel", role: .cancel) {}
        } message: {
            Text(module: "The list goes back to the rules Sortbot came with, in their original order and folders, every one for every folder: the kinds switched on, the examples switched off. Rules you wrote are deleted, including ones you gave particular folders, and no files are moved.")
        }
    }
}

/// One rule in the list: switched on or off by its checkbox, read back as the
/// sentence that built it, since its name is often just its folder, and with
/// the folders it applies to beside it.
private struct CustomRuleRow: View {
    let rule: TidyRule
    @Bindable var viewModel: SettingsViewModel
    @State private var isConfirmingDelete = false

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
                    // Said on every row, "every folder" included: a rule that
                    // reaches only some folders must never look like one that
                    // reaches them all.
                    Label(viewModel.scopeSummary(for: rule), systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(rule.scope.appliesNowhere ? .orange : .secondary)
                        .lineLimit(1)
                }
            }
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("rules.rule.\(rule.id.rawValue)")

            Spacer()

            EditRuleButton(rule: rule) { viewModel.makeRuleEditor(editing: rule) }
            // Named for its rule, since VoiceOver reads the title of an icon:
            // a list of rules read "Delete, Delete, Delete".
            Button(role: .destructive) {
                isConfirmingDelete = true
            } label: {
                Label(module: "Delete the rule “\(rule.name)”", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .accessibilityIdentifier("rules.delete.\(rule.id.rawValue)")
        }
        // Asked first: one rule, so every folder it applies to loses it.
        .confirmationDialog(
            Text(module: "Delete “\(rule.name)”?"),
            isPresented: $isConfirmingDelete
        ) {
            Button(module: "Delete Rule", role: .destructive) {
                Task { await viewModel.deleteCustomRule(id: rule.id) }
            }
            Button(module: "Cancel", role: .cancel) {}
        } message: {
            Text(viewModel.deletionMessage(for: rule))
        }
    }

    private var summary: String {
        RuleEditorViewModel.sentence(for: rule)
            ?? localised("Moves the files it matches to \(rule.destinationSubpath)")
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
                    Text(module: "Folders you sort appear here, so you can open them again in one click.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.snapshot.folders) { folder in
                        FolderRow(
                            folder: folder,
                            ruleSummary: viewModel.ruleSummary(for: folder),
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
    let ruleSummary: String
    let edit: () -> Void
    let forget: () -> Void
    @State private var isConfirmingForget = false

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

            // Each row's two buttons say whose they are to VoiceOver, which
            // otherwise read a list of folders as "Rules…, Forget, Rules…,
            // Forget".
            Button(module: "Rules…", action: edit)
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(module: "Rules for “\(folder.displayName)”…"))
                .accessibilityIdentifier("folders.rules.\(folder.displayName)")

            Button(module: "Forget", role: .destructive) { isConfirmingForget = true }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(module: "Forget “\(folder.displayName)”"))
                .accessibilityIdentifier("folders.forget.\(folder.displayName)")
        }
        // Asked first, as deleting a rule and clearing History are: one click
        // let go of everything the app keeps for the folder, and opening it
        // again brings none of it back.
        .confirmationDialog(
            Text(module: "Forget “\(folder.displayName)”?"),
            isPresented: $isConfirmingForget
        ) {
            Button(module: "Forget Folder", role: .destructive, action: forget)
            Button(module: "Cancel", role: .cancel) {}
        } message: {
            Text(module: "Sortbot stops watching it, reminding you about it and filing into it, and forgets everything set for it, including which rules it uses, where its files go and the files you moved back. Rules given only to it stay in the list, for no folder. Nothing in it is moved, and its past sorts can still be undone. To sort it again, open it again.")
        }
    }

    private var scope: String {
        var parts: [String] = []
        if folder.watchPolicy.isEnabled {
            parts.append(localised("Watched"))
        }
        parts.append(ruleSummary)
        return parts.joined(separator: " · ")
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
                            module: "Give each sort its own dated folder",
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
                    .accessibilityIdentifier("folder.watching")
                    Text(module: "Sortbot will tell you when files are ready, and never move anything on its own.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if viewModel.watchPolicy.isEnabled, viewModel.isOnNetworkDrive {
                        Text(module: "Changes on a network drive may not be noticed until Sortbot next checks.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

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
                        .accessibilityIdentifier("folder.gracePeriod")

                        if !viewModel.watchPolicy.learnedExceptions.isEmpty {
                            DisclosureGroup {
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
                                        .accessibilityLabel(Text(module: "Forget “\(path)”"))
                                    }
                                }
                            } label: {
                                // The count beside the name rather than in it:
                                // the name is what the "moved back" hint in
                                // every preview sends people to, word for word,
                                // and a count inside it is one more thing Polish
                                // would have to agree with.
                                HStack {
                                    Text(module: "Files you moved back")
                                    Spacer()
                                    Text(viewModel.watchPolicy.learnedExceptions.count, format: .number)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }

                Section(module: "Remind me") {
                    Toggle(
                        module: "Remind me to sort this folder",
                        isOn: Binding(
                            get: { viewModel.schedule.isEnabled },
                            set: { value in Task { await viewModel.setScheduleEnabled(value) } }
                        )
                    )
                    .accessibilityIdentifier("folder.reminder")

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
                        .accessibilityIdentifier("folder.reminder.summary")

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
                    .accessibilityIdentifier("folder.archiveSweep")
                    // Read at render time: a month written into the catalog is
                    // right for one month and stale for every one after it.
                    Text(FolderProfileViewModel.archiveSweepDescription())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(
                    // Asked for from the plan: the sweep has no editor, so the
                    // switch is what is pointed at.
                    viewModel.highlightedRule == KindRules.desktopArchive().id
                        ? Color.accentColor.opacity(0.16)
                        : nil
                )

                Section {
                    ForEach(viewModel.rules) { rule in
                        FolderRuleRow(rule: rule, viewModel: viewModel)
                    }
                    Text(module: "Tick the rules this folder uses. Each is one rule wherever it applies: editing it changes it in every folder that uses it. The order is the main list's, set in Rules.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if viewModel.hasArchiveSweep {
                        Text(module: "While the sweep is on, it takes every file before any of these rules.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text(module: "Rules this folder uses")
                        Spacer()
                        Button {
                            editor = viewModel.makeRuleEditor()
                        } label: {
                            Label(module: "Add Rule…", systemImage: "plus")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("folder.rules.add")
                    }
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

/// One rule of the list as a folder sees it: ticked when the folder uses it,
/// read back as its sentence, with the other folders that use it beside it
/// and an Edit that changes it for all of them.
private struct FolderRuleRow: View {
    let rule: TidyRule
    @Bindable var viewModel: FolderProfileViewModel

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle(
                isOn: Binding(
                    get: { viewModel.applies(rule) },
                    set: { value in Task { await viewModel.setApplies(value, rule: rule.id) } }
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
                    // Switched off is the list's, for every folder; ticking it
                    // here would otherwise look as though it did something.
                    if !rule.isEnabled {
                        Text(module: "Switched off in Rules settings, so it doesn't apply here")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("folder.rule.\(rule.id.rawValue)")

            Spacer()

            EditRuleButton(rule: rule) { viewModel.makeRuleEditor(editing: rule) }
        }
        .background {
            // Asked for from the plan.
            if viewModel.highlightedRule == rule.id {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.16))
                    .padding(-4)
            }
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
            // Both named for their rule, as VoiceOver reads them from a list
            // of rules, where "Edit, Edit, Edit" says nothing.
            if RuleRoundTrip.editableDrafts(for: rule) != nil {
                Button {
                    editor = makeEditor()
                } label: {
                    Label(module: "Edit the rule “\(rule.name)”", systemImage: "pencil")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("rules.edit.\(rule.id.rawValue)")
                .help(Text(module: "Edit this rule"))
            } else {
                Image(systemName: "pencil.slash")
                    .foregroundStyle(.tertiary)
                    .help(Text(module: "This rule does more than the sentence builder can show, so it can't be edited here. Delete it and write a new one to change it."))
                    .accessibilityLabel(Text(module: "The rule “\(rule.name)” can't be edited here"))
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
                            // Named for what it takes off the list, as both
                            // lists here are read by VoiceOver: "Remove" on
                            // every row said nothing about which.
                            Button(role: .destructive) {
                                Task { await viewModel.removeIgnoredPath(path) }
                            } label: {
                                Label(module: "Remove “\(path)” from this list", systemImage: "minus.circle")
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help(Text(module: "Let Sortbot move this again"))
                        }
                    }
                }

                HStack {
                    Text(module: "Files here are never moved, in any folder you sort.")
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
            .overlay {
                IgnoreListDropTarget { files in
                    Task {
                        for file in files { await viewModel.addIgnoredFile(at: file) }
                    }
                }
            }

            Section(module: "Name patterns") {
                ForEach(viewModel.snapshot.exclusions.ignoredNameGlobs, id: \.self) { pattern in
                    HStack {
                        Text(pattern)
                        Spacer()
                        Button(role: .destructive) {
                            Task { await viewModel.removeIgnoredPattern(pattern) }
                        } label: {
                            Label(module: "Remove “\(pattern)” from this list", systemImage: "minus.circle")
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

/// Takes files dropped on the ignore list, answering the drag the way the
/// main window does.
///
/// AppKit rather than SwiftUI's `dropDestination`, for the reason the main
/// window's drop is AppKit's (`FolderDropWindow`): SwiftUI answers every drag
/// with "copy", which a folder dragged out of the Finder's sidebar does not
/// offer, so the drop was refused and the Finder removed the sidebar item.
struct IgnoreListDropTarget: NSViewRepresentable {
    let onDrop: @MainActor ([URL]) -> Void

    func makeNSView(context: Context) -> IgnoreListDropView {
        let view = IgnoreListDropView()
        view.onDrop = onDrop
        return view
    }

    func updateNSView(_ view: IgnoreListDropView, context: Context) {
        view.onDrop = onDrop
    }
}

/// Laid over the rows of the ignore list, taking drags and nothing else.
///
/// It passes every click, scroll and hover through to the rows beneath, by
/// answering no to `hitTest(_:)`. A drag still finds it: AppKit picks a drag's
/// destination by the types a view registered for, not by `hitTest(_:)`.
final class IgnoreListDropView: NSView {
    /// Handed where the dropped files are, in the order the drag carried them,
    /// with the access each one arrived with already given back.
    var onDrop: @MainActor ([URL]) -> Void = { _ in }
    /// Gives back one URL's access. A test passes its own, to count.
    var relinquish: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used — this view is created in code")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        answer(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        answer(sender)
    }

    /// Asked of the pasteboard's types, never of its URLs: inspecting a
    /// dropped URL before the drop is accepted has voided the sandbox's grant
    /// before (docs/TODO.md, traps).
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        FolderDrop.hasFileURLs(on: sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = FolderDrop.fileURLs(on: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop(Self.locations(of: urls, relinquish: relinquish))
        return true
    }

    /// Where each dropped file is, with the access it arrived with given back.
    ///
    /// A URL read from a drop arrives with its security scope already started
    /// (docs/TODO.md, traps). The ignore list keeps only where a file is and
    /// never reads it, so each scope is stopped as soon as its path is read —
    /// once per URL, which balances the start the drop made — rather than left
    /// open toward the system's cap, one for every file ever dropped here. What
    /// is handed on is built from the path alone, holding no access at all.
    static func locations(of urls: [URL], relinquish: (URL) -> Void) -> [URL] {
        urls.map { url in
            let location = URL(filePath: url.path(percentEncoded: false))
            relinquish(url)
            return location
        }
    }

    /// An operation the drag allows that leaves the original where it is, as
    /// the main window answers; never move, and never delete.
    private func answer(_ sender: any NSDraggingInfo) -> NSDragOperation {
        FolderDrop.hasFileURLs(on: sender.draggingPasteboard)
            ? FolderDrop.operation(allowedBy: sender.draggingSourceOperationMask)
            : []
    }
}
