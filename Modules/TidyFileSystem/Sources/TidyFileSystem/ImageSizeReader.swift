internal import Foundation
internal import ImageIO
internal import TidyDomain

/// Reads an image's size from its header, as it is displayed.
///
/// ImageIO's properties come from the header: nothing is decoded and no
/// pixels are cached. It is not free — a millisecond or two for a phone's
/// HEIC — which is why the scanner only asks when a rule needs a size, and
/// remembers what it was told (`PixelSizeMemory`). The orientation the camera
/// recorded is applied — orientations 5 to 8 turn the picture on its side — so
/// a portrait photo whose pixels are stored landscape is measured as the
/// person sees it; checked against ImageIO's own rotated rendering of real
/// iPhone photos.
enum ImageSizeReader {
    /// What reading a file's header came to.
    enum Measurement: Hashable, Sendable {
        /// Its size as displayed.
        case size(PixelSize)
        /// Read, and there is no size in it: not an image ImageIO knows,
        /// damaged or cut short, no dimensions in its header, or a side of no
        /// pixels. True for as long as the file stays as it is — and a file
        /// still being written does not: its length changes as it grows, and
        /// it is read again then.
        case noSize
        /// Not read at all: the file could not be opened. Perhaps only for
        /// now — a volume gone for a moment — so not remembered.
        case failed
    }

    /// The displayed size, or `nil` when there is none to read.
    static func size(of url: URL) -> PixelSize? {
        if case let .size(size) = measure(url) { return size }
        return nil
    }

    /// The displayed size, or why there is none.
    ///
    /// A header claiming zero pixels describes no picture, and as a size it
    /// would be smaller than any limit.
    static func measure(_ url: URL) -> Measurement {
        autoreleasepool {
            let noCaching = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, noCaching) else { return .failed }
            // The image a viewer shows: a HEIC can carry others beside it.
            // No count is taken first — asking for properties at an index
            // with no image already answers nil.
            let index = CGImageSourceGetPrimaryImageIndex(source)
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, noCaching) as? [CFString: Any],
                  let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  let size = displayedSize(
                      width: width,
                      height: height,
                      orientation: (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
                  )
            else { return .noSize }
            return .size(size)
        }
    }

    /// The size a header describes, as shown, or `nil` for one with a side of
    /// no pixels.
    static func displayedSize(width: Int, height: Int, orientation: Int) -> PixelSize? {
        guard width > 0, height > 0 else { return nil }
        return isOnItsSide(orientation)
            ? PixelSize(width: height, height: width)
            : PixelSize(width: width, height: height)
    }

    /// EXIF orientations 5 to 8 are a quarter turn, with or without a mirror:
    /// stored width is displayed height. 1 to 4 — upright, mirrored, upside
    /// down — keep their sides, as does a value outside the eight.
    static func isOnItsSide(_ orientation: Int) -> Bool {
        (5 ... 8).contains(orientation)
    }
}
