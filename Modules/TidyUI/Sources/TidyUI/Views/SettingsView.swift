public import SwiftUI
internal import AppKit
internal import TidyDomain

public struct SettingsView: View {
    @State private var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self._viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        TabView {
            Tab {
                GeneralSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "General", systemImage: "gearshape")
            }
            Tab {
                RulesSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "Rules", systemImage: "list.bullet")
            }
            Tab {
                FoldersSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "Folders", systemImage: "folder")
            }
            Tab {
                ExclusionsSettingsTab(viewModel: viewModel)
            } label: {
                Label(module: "Exclusions", systemImage: "nosign")
            }
        }
        .frame(width: 520, height: 420)
        .task { await viewModel.reload() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            Task { await viewModel.reload() }
        }
        .safeAreaInset(edge: .bottom) {
            if let warning = viewModel.warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial)
                    .onTapGesture { viewModel.dismissWarning() }
            }
        }
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel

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
                    module: "Keep TidyFolder in the menu bar after logging in",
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

private struct RulesSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var editor: RuleEditorViewModel?

    var body: some View {
        Form {
            Section(module: "Categories") {
                List {
                    ForEach(viewModel.snapshot.categories) { category in
                        CategoryRow(category: category, viewModel: viewModel)
                    }
                    .onMove { source, destination in
                        Task { await viewModel.moveCategories(fromOffsets: source, toOffset: destination) }
                    }
                }
                .frame(minHeight: 200)

                Text(module: "Order decides which category claims a file first. Built-in categories can be renamed and switched off, but not edited.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(module: "Your rules") {
                if viewModel.snapshot.customRules.isEmpty {
                    Text(module: "Your own rules take priority over the categories above.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.snapshot.customRules) { rule in
                        HStack {
                            Text(rule.name)
                            Spacer()
                            Text(rule.destinationSubpath)
                                .foregroundStyle(.secondary)
                            Button(role: .destructive) {
                                Task { await viewModel.deleteCustomRule(id: rule.id) }
                            } label: {
                                Label(module: "Delete", systemImage: "trash")
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                        }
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
        .sheet(item: $editor) { editor in
            RuleEditorView(viewModel: editor) { self.editor = nil }
        }
    }
}

private struct CategoryRow: View {
    let category: CategorySetting
    @Bindable var viewModel: SettingsViewModel
    @State private var destination: String = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack {
            Toggle(
                category.name,
                isOn: Binding(
                    get: { category.isEnabled },
                    set: { value in
                        Task { await viewModel.setCategoryEnabled(value, id: category.id) }
                    }
                )
            )
            .toggleStyle(.checkbox)

            Spacer()

            TextField(module: "Folder", text: $destination)
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
                .focused($isEditing)
                .onSubmit { commit() }
                .onChange(of: isEditing) { _, focused in
                    if !focused { commit() }
                }
        }
        .onAppear { destination = category.destinationSubpath }
    }

    private func commit() {
        guard destination != category.destinationSubpath else { return }
        Task { await viewModel.setCategoryDestination(destination, id: category.id) }
    }
}

private struct FoldersSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var editingProfile: FolderProfileViewModel?

    var body: some View {
        Form {
            Section(module: "Folders TidyFolder remembers") {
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
        if folder.ownCategoryOverrideCount > 0 {
            parts.append(localised("\(folder.ownCategoryOverrideCount) category changes"))
        }
        return parts.joined(separator: ", ")
    }
}

private func weekdayName(_ weekday: Int) -> String {
    let symbols = Calendar.current.weekdaySymbols
    let index = weekday - 1
    return symbols.indices.contains(index)
        ? localised("Every \(symbols[index])")
        : localised("That day")
}

private func gracePeriodLabel(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    switch hours {
    case ..<24: return localised("\(hours) hours")
    default: return localised("\(hours / 24) days")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(viewModel.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(16)

            Divider()

            Form {
                Section(module: "Watching") {
                    Toggle(
                        module: "Keep an eye on this folder",
                        isOn: Binding(
                            get: { viewModel.watchPolicy.isEnabled },
                            set: { value in Task { await viewModel.setWatching(value) } }
                        )
                    )
                    Text(module: "TidyFolder will tell you when files are ready, and never move anything on its own.")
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
                                Text(weekdayName(weekday)).tag(TidySchedule.Cadence.weekly(weekday: weekday))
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
                    Text(module: "Files go to “Desktop Archive/2026-09” by the month they were last changed, instead of being sorted by kind.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(module: "Rules for this folder only") {
                    if viewModel.usesGlobalRulesOnly {
                        Text(module: "Add a rule here to change what happens in this folder without affecting the others.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.rules) { rule in
                            HStack {
                                Text(rule.name)
                                Spacer()
                                Text(rule.destinationSubpath)
                                    .foregroundStyle(.secondary)
                                Button(role: .destructive) {
                                    Task { await viewModel.deleteRule(rule.id) }
                                } label: {
                                    Label(module: "Delete", systemImage: "trash")
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                            }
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
        .frame(width: 520, height: 400)
        .task { await viewModel.load() }
        .sheet(item: $editor) { editor in
            RuleEditorView(viewModel: editor) { self.editor = nil }
        }
    }
}

private struct ExclusionsSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var newPattern = ""
    @State private var pinnedTag = ""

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
                    .onSubmit { Task { await viewModel.setPinnedTag(pinnedTag) } }
                Text(module: "Files with this Finder tag are never moved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                        .onSubmit(addPattern)
                    Button(module: "Add", action: addPattern)
                        .disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { pinnedTag = viewModel.snapshot.exclusions.pinnedTag ?? "" }
    }

    private func addPattern() {
        let pattern = newPattern
        newPattern = ""
        Task { await viewModel.addIgnoredPattern(pattern) }
    }
}
