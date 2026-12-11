public import SwiftUI

/// The tidy as a panel of another app's window: the plan, the tidy and the
/// receipt, without the window around them.
///
/// `MainWindowView` is Sortbot's window. It sets the window's title and
/// toolbar, asks for a window at least 780 points wide, and shows the unlock
/// sheet; inside another app's window every one of those would take over
/// something that is not its own. This is the same Classic layout with only
/// what belongs to the plan: the rule editor a plan opens, and the question
/// before a changed plan is thrown away.
///
/// Its keyboard shortcuts follow `tidyShortcutsEnabled`, which the host sets
/// to whether the panel has the keyboard.
public struct TidyPanelView: View {
    @Bindable private var viewModel: MainViewModel

    public init(viewModel: MainViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ClassicWindowContent(viewModel: viewModel)
            .sheet(item: Binding(
                get: { viewModel.ruleEditor },
                set: { viewModel.ruleEditor = $0 }
            )) { editor in
                RuleEditorView(viewModel: editor) { viewModel.ruleEditor = nil }
            }
            .confirmationDialog(
                localised("Discard your changes to this plan?"),
                isPresented: Binding(
                    get: { viewModel.isConfirmingCancel },
                    set: { if !$0 { viewModel.keepPlan() } }
                ),
                titleVisibility: .visible
            ) {
                Button(role: .destructive) {
                    viewModel.discardPlan()
                } label: {
                    Text(module: "Discard Changes")
                }
                Button(role: .cancel) {
                    viewModel.keepPlan()
                } label: {
                    Text(module: "Keep Plan")
                }
            } message: {
                Text(module: "The files you unticked, the name clashes you settled and the suggestions you took up will be lost. Nothing has been moved.")
            }
    }
}
