internal import SwiftUI
internal import TidyDomain

/// The plan's rule-sources line, as a way into the rules that made the plan.
///
/// The preview is where a person sees a file going somewhere they did not
/// want; this is how they get from there to the rule, without hunting for it
/// in Settings. Each layout draws the line its own way, so the label is theirs.
struct RuleSourcesButton<Label: View>: View {
    let viewModel: MainViewModel
    @ViewBuilder let label: () -> Label

    @Environment(SettingsNavigator.self) private var navigator: SettingsNavigator?
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if let destination = viewModel.ruleSourcesDestination, let navigator {
            Button {
                navigator.go(to: destination)
                openSettings()
            } label: {
                label()
            }
            .buttonStyle(.link)
            .help(Text(module: "Open these rules in Settings"))
        } else {
            label()
        }
    }
}

/// "Edit Rule…" for a group in the plan: one entry per rule that filled it,
/// since rules sharing a folder share a group. Nothing for a group only an
/// accepted suggestion filled, which no rule made.
struct RuleEditMenuItems: View {
    let group: PlanGroup
    let viewModel: MainViewModel

    @Environment(SettingsNavigator.self) private var navigator: SettingsNavigator?
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if let navigator {
            let rules = group.rules
            ForEach(rules, id: \.id) { rule in
                Button {
                    navigator.go(to: .rule(rule.id, folder: viewModel.previewedFolderID))
                    openSettings()
                } label: {
                    if rules.count == 1 {
                        Text(module: "Edit Rule…")
                    } else {
                        Text(module: "Edit Rule “\(rule.name)”…")
                    }
                }
            }
        }
    }
}
