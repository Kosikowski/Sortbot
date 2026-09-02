/// What to do when a file of the same name already exists at the destination.
public enum ConflictResolution: String, Hashable, Sendable, Codable, CaseIterable {
    /// Move the file under a numbered name ("report 2.pdf"). The default: it is
    /// the only resolution that cannot lose data.
    case keepBoth
    case skip
    case replace
}

/// What to do with files whose contents are not on disk (iCloud or third-party
/// File Provider placeholders).
public enum DatalessPolicy: String, Hashable, Sendable, Codable, CaseIterable {
    case skip
    case download
}

public struct TidyOptions: Hashable, Sendable, Codable {
    public var includesSubfolders: Bool
    public var movesFolders: Bool
    public var removesEmptiedFolders: Bool
    public var defaultConflictResolution: ConflictResolution
    public var datalessPolicy: DatalessPolicy
    /// Optional wrapper directory placed above every category folder, used by
    /// the date-stamped destination option ("Tidied 2026-09-02").
    public var destinationPrefix: String

    public init(
        includesSubfolders: Bool = false,
        movesFolders: Bool = false,
        removesEmptiedFolders: Bool = false,
        defaultConflictResolution: ConflictResolution = .keepBoth,
        datalessPolicy: DatalessPolicy = .skip,
        destinationPrefix: String = ""
    ) {
        self.includesSubfolders = includesSubfolders
        self.movesFolders = movesFolders
        self.removesEmptiedFolders = removesEmptiedFolders
        self.defaultConflictResolution = defaultConflictResolution
        self.datalessPolicy = datalessPolicy
        self.destinationPrefix = destinationPrefix
    }

    public static let standard = TidyOptions()
}
