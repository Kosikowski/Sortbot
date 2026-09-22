/// Whether a tidy may run, which is app policy rather than a store fact.
///
/// Everything else is free — opening a folder, the preview in full, undo and
/// history, watching and reminders — so a person sees exactly what a tidy
/// would do before being asked to pay for doing it. Only the tidy itself is
/// counted: five free, then the one-time unlock.
public enum TidyAccess: Hashable, Sendable {
    case unlocked
    /// Free tidies left: at least one.
    case free(remaining: Int)
    /// The free tidies are used up and the unlock is not owned.
    case exhausted

    /// How many tidies are free before the unlock is needed.
    public static let freeTidies = 5

    /// - Parameter freeTidiesUsed: tidies that used a free one. A tidy undone
    ///   in full has given its one back, so is not in this count.
    public init(isUnlocked: Bool, freeTidiesUsed: Int) {
        if isUnlocked {
            self = .unlocked
        } else {
            let remaining = Self.freeTidies - freeTidiesUsed
            self = remaining > 0 ? .free(remaining: remaining) : .exhausted
        }
    }

    public var allowsTidy: Bool {
        self != .exhausted
    }
}

/// Raised by a tidy asked for when the free ones are used up and the unlock is
/// not owned. The window asks first and offers the unlock instead, so this is
/// the last gate, not the usual way the question is answered.
public enum TidyAccessError: Error, Equatable, Sendable {
    case unlockRequired
}
