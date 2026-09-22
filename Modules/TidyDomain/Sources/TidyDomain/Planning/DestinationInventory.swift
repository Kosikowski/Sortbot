/// The names already present in each destination directory, so the planner can
/// spot collisions before anything moves.
///
/// Comparison is case-insensitive because the default macOS volume format is:
/// "Report.pdf" and "report.pdf" collide on APFS — and so do the directories
/// "Images" and "images", which is why the directories are folded too. Listing a
/// rule's "Images" on such a volume reads the user's "images", and two spellings
/// of one folder must not become two inventories that disagree.
public struct DestinationInventory: Hashable, Sendable {
    private var namesByDirectory: [String: Set<String>]
    private var fingerprints: [String: [String: FileFingerprint]]

    public init(
        namesByDirectory: [String: Set<String>] = [:],
        fingerprints: [String: [String: FileFingerprint]] = [:]
    ) {
        self.namesByDirectory = namesByDirectory.reduce(into: [:]) { result, pair in
            result[pair.key.lowercased(), default: []].formUnion(pair.value.map { $0.lowercased() })
        }
        self.fingerprints = fingerprints.reduce(into: [:]) { result, pair in
            for (name, fingerprint) in pair.value {
                result[pair.key.lowercased(), default: [:]][name.lowercased()] = fingerprint
            }
        }
    }

    public static let empty = DestinationInventory()

    public func contains(_ name: String, in directory: String) -> Bool {
        namesByDirectory[directory.lowercased()]?.contains(name.lowercased()) ?? false
    }

    /// What the file of this name looked like when the directory was listed,
    /// when that was recorded.
    public func fingerprint(of name: String, in directory: String) -> FileFingerprint? {
        fingerprints[directory.lowercased()]?[name.lowercased()]
    }

    public mutating func reserve(_ name: String, in directory: String) {
        namesByDirectory[directory.lowercased(), default: []].insert(name.lowercased())
    }
}
