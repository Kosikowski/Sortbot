public import SwiftUI

extension EnvironmentValues {
    /// Whether the tidy's own keyboard shortcuts — Esc to cancel, ⌘↩ to tidy,
    /// ⌘Z to undo — are live.
    ///
    /// On in Sortbot's window, which is the tidy and nothing else. Off where
    /// the tidy is one panel of another app's window: a SwiftUI shortcut is
    /// the whole window's, so ⌘↩ pressed in the panel beside it would run a
    /// tidy the person was not looking at.
    @Entry public var tidyShortcutsEnabled = true
}

extension View {
    /// A keyboard shortcut the host can switch off with
    /// `tidyShortcutsEnabled`.
    func tidyShortcut(_ shortcut: KeyboardShortcut) -> some View {
        modifier(TidyShortcut(shortcut: shortcut))
    }
}

private struct TidyShortcut: ViewModifier {
    let shortcut: KeyboardShortcut
    @Environment(\.tidyShortcutsEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.keyboardShortcut(isEnabled ? shortcut : nil)
    }
}
