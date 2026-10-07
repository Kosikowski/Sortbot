internal import AppKit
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

/// "Create Rule…" for a file in the plan: from every file picked, when this
/// one is among them, or from this one alone. Absent where the app gave the
/// window no way to make a rule.
struct CreateRuleMenuItem: View {
    let viewModel: MainViewModel
    /// The row the menu is for, whose targets are the picks it is among —
    /// read when the menu is drawn, so a pick made since is in it — or nil
    /// when the list said which rows the menu is for.
    private let clicked: String?
    private let listed: Set<String>

    /// For a row the layout draws itself: the picked files if it is one of
    /// them, or it alone.
    init(viewModel: MainViewModel, path: String) {
        self.viewModel = viewModel
        self.clicked = path
        self.listed = []
    }

    /// For a Table or List that keeps its own selection and says which rows a
    /// menu is for.
    init(viewModel: MainViewModel, targets: Set<String>) {
        self.viewModel = viewModel
        self.clicked = nil
        self.listed = targets
    }

    /// Read here rather than when the row is built, so only the menu item
    /// follows the picks, not every row that offers one.
    var targets: Set<String> {
        clicked.map(viewModel.ruleTargets(clicked:)) ?? listed
    }

    var body: some View {
        let targets = self.targets
        if viewModel.canCreateRules, let first = targets.first {
            Button {
                Task { await viewModel.createRule(from: targets) }
            } label: {
                if targets.count == 1 {
                    let name = (first as NSString).lastPathComponent
                    Text(module: "Create Rule from “\(name)”…")
                } else {
                    Text(module: "Create Rule from These Files…")
                }
            }
        }
    }
}

extension View {
    /// Makes a file row one that can be picked for a rule — clicked alone, ⌘
    /// to add or take away, ⇧ for a run — where the layout draws its own rows
    /// rather than a List or Table that picks by itself.
    ///
    /// A plain click on the row, not on its checkbox or menu: those keep their
    /// own meaning, and a tap here does not reach them.
    func pickableForRule(_ path: String, viewModel: MainViewModel) -> some View {
        modifier(PickableForRule(path: path, viewModel: viewModel))
    }
}

extension EnvironmentValues {
    /// The files a layout shows that can be picked for a rule, in the order it
    /// shows them: what a ⇧-click's run is taken over. Empty, a ⇧-click picks
    /// the one file, never files nobody can see.
    @Entry var pickableFiles: [String] = []
}

private struct PickableForRule: ViewModifier {
    let path: String
    let viewModel: MainViewModel
    @Environment(\.pickableFiles) private var shown

    func body(content: Content) -> some View {
        let isPicked = viewModel.pickedForRule.contains(path)
        content
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isPicked ? Color.accentColor.opacity(0.16) : .clear)
                    .padding(.horizontal, -6)
            )
            .contentShape(.rect)
            .onTapGesture {
                let flags = NSEvent.modifierFlags
                if flags.contains(.command) {
                    viewModel.pick(path, .toggle)
                } else if flags.contains(.shift) {
                    viewModel.pick(path, .extend(over: shown))
                } else {
                    viewModel.pick(path, .alone)
                }
            }
            .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
