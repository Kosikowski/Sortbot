/// A file's uniform type identifier together with its transitive conformance
/// chain, resolved by the infrastructure layer so the domain can classify files
/// without linking `UniformTypeIdentifiers`.
public struct FileTypeDescriptor: Hashable, Sendable, Codable {
    public let identifier: String
    public let conformanceChain: Set<String>

    public init(identifier: String, conformsTo conformanceChain: Set<String> = []) {
        self.identifier = identifier
        self.conformanceChain = conformanceChain
    }

    public func conforms(to identifier: String) -> Bool {
        self.identifier == identifier || conformanceChain.contains(identifier)
    }
}
