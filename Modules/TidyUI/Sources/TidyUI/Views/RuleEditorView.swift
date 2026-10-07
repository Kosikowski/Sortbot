internal import SwiftUI
internal import TidyDomain

/// Builds a rule as a sentence rather than a predicate editor: the user reads
/// what the rule will do while they build it.
struct RuleEditorView: View {
    @Bindable var viewModel: RuleEditorViewModel
    let dismiss: () -> Void

    /// The rules sharing the folder this one is leaving, while the question of
    /// whether they come along is on screen.
    @State private var leftBehind: [TidyRule] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(viewModel.sentence)
                    .font(.title3)
                Text(viewModel.scopeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            Form {
                if viewModel.canDescribeInWords {
                    Section {
                        HStack(spacing: 8) {
                            TextField(
                                module: "e.g. put invoices older than a month in Finance",
                                text: $viewModel.spokenDescription
                            )
                            .labelsHidden()
                            .onSubmit { viewModel.requestSuggestion() }

                            if viewModel.isSuggesting {
                                ProgressView().controlSize(.small)
                            } else {
                                Button(module: "Fill In") { viewModel.requestSuggestion() }
                                .disabled(!viewModel.canSuggest)
                            }
                        }

                        // Said plainly, because a filled-in rule that looks
                        // authoritative is exactly the kind someone saves
                        // without reading.
                        Text(module: "Fills in the conditions below for you to check and change. Nothing leaves your Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let message = viewModel.suggestionMessage {
                            Label(message, systemImage: "exclamationmark.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text(module: "Describe it")
                    }
                }

                Section {
                    // Only where there is a choice: one condition is fitted or
                    // not, whichever this says.
                    if viewModel.conditions.count > 1 {
                        Picker(module: "A file must fit", selection: $viewModel.matchesAny) {
                            Text(module: "All of these").tag(false)
                            Text(module: "Any of these").tag(true)
                        }
                    }
                    ForEach(viewModel.conditions) { condition in
                        ConditionRow(
                            condition: condition,
                            canRemove: viewModel.conditions.count > 1,
                            update: viewModel.update,
                            remove: { viewModel.removeCondition(id: condition.id) }
                        )
                    }
                    Button { viewModel.addCondition() } label: {
                        Label(module: "Add Condition", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Text(module: "Conditions")
                }

                Section {
                    TextField(module: "Folder, e.g. Finance/Invoices", text: $viewModel.destination)
                        .labelsHidden()
                        // Folders other rules already use, so several rules
                        // can share one — "PDFs" picked, not retyped.
                        .textInputSuggestions {
                            ForEach(viewModel.folderSuggestions, id: \.self) { folder in
                                Label(folder, systemImage: "folder")
                                    .textInputCompletion(folder)
                            }
                        }

                    Picker(module: "Inside it", selection: $viewModel.destinationStyle) {
                        Text(module: "Straight into that folder").tag(DestinationStyle.fixed)
                        ForEach(RuleEditorViewModel.offeredGranularities, id: \.self) { granularity in
                            Text(Self.label(for: granularity))
                                .tag(DestinationStyle.dated(field: datedField, granularity: granularity))
                        }
                    }

                    if case let .dated(field, granularity) = viewModel.destinationStyle {
                        Picker(
                            module: "Using the date",
                            selection: Binding(
                                get: { field },
                                set: { viewModel.destinationStyle = .dated(field: $0, granularity: granularity) }
                            )
                        ) {
                            ForEach(RuleEditorViewModel.offeredDateFields, id: \.self) { field in
                                Text(RuleEditorViewModel.describeAsDate(field)).tag(field)
                            }
                        }
                    }

                    // Both places, because the editor cannot say which: a rule
                    // can apply to several folders, and each can be set to
                    // file "In another folder" or not.
                    Text(module: "If the folder isn't there yet, it's made inside the folder you tidy, or inside the other folder you chose to file into.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text(module: "Move them to")
                }

                Section {
                    Picker(selection: $viewModel.renameStyle) {
                        ForEach(RuleEditorViewModel.offeredRenameStyles, id: \.self) { style in
                            Text(RuleEditorViewModel.describe(style)).tag(style)
                        }
                    } label: {
                        Text(module: "Names")
                    }
                    .labelsHidden()
                } header: {
                    Text(module: "Rename them")
                }

                Section {
                    TextField(module: "Optional — defaults to the folder name", text: $viewModel.name)
                        .labelsHidden()
                } header: {
                    Text(module: "Name")
                }

                // Offered only where there is a folder to narrow to. With no
                // folder remembered, a list of folders to tick would be empty.
                if viewModel.canChooseScope {
                    Section {
                        Picker(
                            module: "Applies to",
                            selection: $viewModel.appliesToEveryFolder
                        ) {
                            Text(module: "Every folder you tidy").tag(true)
                            Text(module: "Only the folders ticked below").tag(false)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .accessibilityIdentifier("ruleEditor.scope")

                        if !viewModel.appliesToEveryFolder {
                            ForEach(viewModel.choosableFolders) { folder in
                                Toggle(
                                    folder.displayName,
                                    isOn: Binding(
                                        get: { viewModel.isChosen(folder.id) },
                                        set: { viewModel.setChosen($0, folder: folder.id) }
                                    )
                                )
                                .toggleStyle(.checkbox)
                                .accessibilityIdentifier("ruleEditor.folder.\(folder.displayName)")
                            }
                        }

                        if let note = viewModel.sharedChangeNote {
                            Label(note, systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text(module: "Applies to")
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if let message = viewModel.validationMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(module: "Cancel", role: .cancel, action: dismiss)
                    .buttonStyle(.glass)

                Button {
                    // Asked before anything is written, so "Cancel" there
                    // leaves the rule as it was.
                    let sharing = viewModel.rulesLeftBehind
                    guard sharing.isEmpty else {
                        leftBehind = sharing
                        return
                    }
                    Task { if await viewModel.save() { dismiss() } }
                } label: {
                    if viewModel.isEditing {
                        Text(module: "Save Changes")
                    } else {
                        Text(module: "Add Rule")
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(!viewModel.canSave)
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 540, height: 460)
        // However the sheet goes — Cancel, a save, or the editor being
        // replaced — the model stops working for it.
        .onDisappear { viewModel.cancelSuggestion() }
        .confirmationDialog(
            Text(verbatim: leavingQuestion),
            isPresented: Binding(
                get: { !leftBehind.isEmpty },
                set: { if !$0 { leftBehind = [] } }
            )
        ) {
            Button(module: "Move Them Too") {
                let rules = leftBehind
                Task { if await viewModel.saveTakingAlong(rules) { dismiss() } }
            }
            Button(module: "Only This Rule") {
                Task { if await viewModel.save() { dismiss() } }
            }
            Button(module: "Cancel", role: .cancel) {}
        } message: {
            Text(leftBehind.map(\.name).formatted(.list(type: .and)))
        }
    }

    private var leavingQuestion: String {
        let target = viewModel.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        // No count in the question: the rules are named just below it, and a
        // count would need a plural form for every language.
        return localised("Other rules also file into this folder. Move them to “\(target)” too?")
    }
}

extension RuleEditorView {
    /// The date a granularity choice keeps, so switching from months to years
    /// does not quietly reset "date added" to the default.
    private var datedField: DateField {
        if case let .dated(field, _) = viewModel.destinationStyle { return field }
        return .created
    }

    static func label(for granularity: DateGranularity) -> String {
        switch granularity {
        case .day: localised("Into a folder for each day")
        case .month: localised("Into a folder for each month")
        case .year: localised("Into a folder for each year")
        }
    }
}

private struct ConditionRow: View {
    let condition: RuleConditionDraft
    let canRemove: Bool
    let update: (RuleConditionDraft) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // The clause reads as a sentence on screen, so its controls carry
            // no visible labels — which leaves VoiceOver with nothing to
            // announce unless each one is named here.
            Picker("", selection: binding(\.kind)) {
                ForEach(RuleConditionDraft.Kind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .labelsHidden()
            .accessibilityLabel(Text(module: "What to match"))
            // A minimum rather than a width: these labels are translated, and
            // "whose name contains" is two characters shorter than the Polish
            // for it. A fixed width would clip whichever language lost.
            .frame(minWidth: 170)

            if condition.kind.usesFileKind {
                Picker("", selection: binding(\.fileKind)) {
                    ForEach(RuleFileKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(Text(module: "Kind of file"))
            }

            if condition.kind.usesText {
                TextField(text: binding(\.text)) {
                    Text(verbatim: condition.kind.textPlaceholder)
                }
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
            }

            if condition.kind.usesNumber {
                ClauseNumberField(number: condition.number) { number in
                    var updated = condition
                    updated.number = number
                    update(updated)
                }
                if let unit = condition.kind.unitLabel {
                    Text(unit).foregroundStyle(.secondary)
                }
            }

            // Spec 03 §4.7 asks for created, modified and added. The draft has
            // carried the field since it was written and nothing ever set it, so
            // every date rule silently measured "modified".
            if condition.kind.usesDateField {
                Picker("", selection: binding(\.dateField)) {
                    ForEach(RuleEditorViewModel.offeredDateFields, id: \.self) { field in
                        Text(RuleEditorViewModel.describe(field)).tag(field)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(Text(module: "Which date"))
                .fixedSize()
            }

            Spacer()

            if canRemove {
                Button(role: .destructive, action: remove) {
                    Label(module: "Remove", systemImage: "minus.circle")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        }
    }

    private func binding<Value>(
        _ keyPath: WritableKeyPath<RuleConditionDraft, Value>
    ) -> Binding<Value> {
        Binding(
            get: { condition[keyPath: keyPath] },
            set: { newValue in
                var updated = condition
                updated[keyPath: keyPath] = newValue
                update(updated)
            }
        )
    }
}

/// A clause's number, kept as the text typed and read on every keystroke.
///
/// Bound through a number format, the field wrote back only text it could
/// read, and left the clause holding its old number otherwise: emptied, or
/// holding "abc" or "1.5", it went on saving the thirty it had started with
/// while showing something else. Read here as it is typed, the clause, the
/// sentence above and the field always agree. Text that is no number leaves
/// the clause without one, so it is unfinished and cannot be saved, and the
/// text stays where it was typed to be put right.
private struct ClauseNumberField: View {
    let number: Int
    let commit: (Int) -> Void

    @State private var text: String

    init(number: Int, commit: @escaping (Int) -> Void) {
        self.number = number
        self.commit = commit
        _text = State(initialValue: String(number))
    }

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(width: 60)
            .accessibilityLabel(Text(module: "Amount"))
            .onChange(of: text) { _, typed in
                let read = Self.read(typed)
                if read != number { commit(read) }
            }
            // Changed from elsewhere — a clause turned into pixels starts at
            // 800 — and not by what is in the field, which already reads so.
            .onChange(of: number) { _, changed in
                if Self.read(text) != changed { text = String(changed) }
            }
    }

    /// What the clause holds for this text: zero, which no clause accepts,
    /// for text that is not a number.
    private static func read(_ text: String) -> Int {
        RuleConditionDraft.number(from: text) ?? 0
    }
}
