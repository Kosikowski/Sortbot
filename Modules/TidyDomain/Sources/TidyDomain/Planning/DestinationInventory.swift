/// The names already present in each destination directory, so the planner can
/// spot collisions before anything moves.
///
/// Comparison is case-insensitive because the default macOS volume format is:
/// "Report.pdf" and "report.pdf" collide on APFS.
public struct DestinationInventory: Hashable, Sendable {
    private var namesByDirectory: [String: Set<String>]

    public init(namesByDirectory: [String: Set<String>] = [:]) {
        self.namesByDirectory = namesByDirectory.reduce(into: [:]) { result, pair in
            result[pair.key] = Set(pair.value.map { $0.lowercased() })
        }
    }

    public static let empty = DestinationInventory()

    public func contains(_ name: String, in directory: String) -> Bool {
        namesByDirectory[directory]?.contains(name.lowercased()) ?? false
    }

    public mutating func reserve(_ name: String, in directory: String) {
        namesByDirectory[directory, default: []].insert(name.lowercased())
    }
}
