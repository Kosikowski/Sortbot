public import CoreGraphics

/// The ways the main window can be laid out, one of which the user picks.
///
/// Three were designed side by side and are all kept switchable while a choice
/// between them is made: `ledger` is today's single column done properly,
/// `workbench` a sidebar of destination folders beside their contents, and
/// `beforeAfter` the folder as it is beside the tidy tree it becomes. `classic`
/// is the window as it was before any of them.
public enum MainWindowLayout: String, CaseIterable, Identifiable, Sendable {
    case ledger
    case workbench
    case beforeAfter
    case classic

    /// Where the choice is kept. View state rather than app state: it changes
    /// nothing about what a tidy does, which is what `UserDefaults` is for here.
    public static let storageKey = "mainWindowLayout"

    public static let `default` = MainWindowLayout.ledger

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ledger: localised("Ledger")
        case .workbench: localised("Workbench")
        case .beforeAfter: localised("Before & After")
        case .classic: localised("Classic")
        }
    }

    public var systemImage: String {
        switch self {
        case .ledger: "list.bullet.rectangle"
        case .workbench: "sidebar.left"
        case .beforeAfter: "rectangle.split.2x1"
        case .classic: "rectangle"
        }
    }

    /// The smallest room under the toolbar that every layout still works in.
    /// One for all of them, so switching layouts never squeezes the new one
    /// into a window the old one allowed.
    public static let minimumSize = CGSize(width: 780, height: 520)

    /// The room under the toolbar it was designed at, which the window grows
    /// to when the user switches to it and the window is smaller. Never below
    /// `minimumSize`.
    public var idealSize: CGSize {
        switch self {
        case .ledger, .classic: CGSize(width: 780, height: 560)
        case .workbench: CGSize(width: 820, height: 560)
        case .beforeAfter: CGSize(width: 840, height: 560)
        }
    }
}
