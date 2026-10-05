/// An image's size in pixels, as it is displayed: after the orientation the
/// camera recorded is applied, so a portrait photo is taller than it is wide
/// even when its pixels are stored on their side.
public struct PixelSize: Hashable, Sendable, Codable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}
