internal import SwiftUI
internal import TidyDomain

/// Builds a rule as a sentence rather than a predicate editor: the user reads
/// what the rule will do while they build it.
struct RuleEditorView: View {
    @Bindable var viewModel: RuleEditorViewModel
    let dismiss: () -> Void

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
                    Section("Describe it") {
                        HStack(spacing: 8) {
                            TextField(
                                "e.g. put invoices older than a month in Finance",
                                text: $viewModel.spokenDescription
                            )
                            .onSubmit { Task { await viewModel.suggestFromDescription() } }

                            if viewModel.isSuggesting {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("Fill In") {
                                    Task { await viewModel.suggestFromDescription() }
                                }
                                .disabled(!viewModel.canSuggest)
                            }
                        }

                        // Said plainly, because a filled-in rule that looks
                        // authoritative is exactly the kind someone saves
                        // without reading.
                        Text("Fills in the conditions below for you to check and change. Nothing leaves your Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let message = viewModel.suggestionMessage {
                            Label(message, systemImage: "exclamationmark.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Conditions") {
                    ForEach(viewModel.conditions) { condition in
                        ConditionRow(
                            condition: condition,
                            canRemove: viewModel.conditions.count > 1,
                            update: viewModel.update,
                            remove: { viewModel.removeCondition(id: condition.id) }
                        )
                    }
                    Button("Add Condition", systemImage: "plus") { viewModel.addCondition() }
                        .buttonStyle(.borderless)
                }

                Section("Move them to") {
                    TextField("Folder, e.g. Finance/Invoices", text: $viewModel.destination)
                }

                Section("Rename them") {
                    Picker("Names", selection: $viewModel.renameStyle) {
                        ForEach(RuleEditorViewModel.offeredRenameStyles, id: \.self) { style in
                            Text(RuleEditorViewModel.describe(style)).tag(style)
                        }
                    }
                    .labelsHidden()
                }

                Section("Name") {
                    TextField("Optional — defaults to the folder name", text: $viewModel.name)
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

                Button("Cancel", role: .cancel, action: dismiss)
                    .buttonStyle(.glass)

                Button("Add Rule") {
                    Task { if await viewModel.save() { dismiss() } }
                }
                .buttonStyle(.glassProminent)
                .disabled(!viewModel.canSave)
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 540, height: 460)
    }
}

private struct ConditionRow: View {
    let condition: RuleConditionDraft
    let canRemove: Bool
    let update: (RuleConditionDraft) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: binding(\.kind)) {
                ForEach(RuleConditionDraft.Kind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .labelsHidden()
            .frame(width: 170)

            if condition.kind.usesFileKind {
                Picker("", selection: binding(\.fileKind)) {
                    ForEach(RuleFileKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .labelsHidden()
            }

            if condition.kind.usesText {
                TextField("value", text: binding(\.text))
                    .textFieldStyle(.roundedBorder)
            }

            if condition.kind.usesNumber {
                TextField("", value: binding(\.number), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                Text(condition.kind == .largerThan ? "MB" : "days")
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if canRemove {
                Button("Remove", systemImage: "minus.circle", role: .destructive, action: remove)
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
