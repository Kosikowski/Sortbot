// Composes the App Store panels from the raw captures (docs/06).
//
//   xcrun swift scripts/screenshots/compose.swift <panels.json> <captures> <output>
//
// Deterministic, so a change to the layout is a re-run over the kept captures
// rather than a new UI run. Each panel is a flat sRGB PNG with no alpha, at the
// size panels.json asks for, one folder per language; the captions come from
// captions/<language>.json beside panels.json, so a translation is a file.
//
// A window capture is the screen inside the window's frame: every pixel is
// opaque, and the wedges outside its rounded corners hold whatever was behind
// it. So the corners are cut here, with a radius measured from the captures,
// and the shadow is cast from a fill of the same path — a clip would take the
// shadow away with the corners.
import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Spec: Decodable {
    let size: [Int]
    let locales: [String]
    let panels: [Panel]

    struct Panel: Decodable {
        let name: String
        let capture: String
        let appearance: String
        let caption: String
        /// The window's corner radius in points, which no API reports. Measured
        /// from the captures on macOS 26 — the clip that leaves the fewest dark
        /// pixels inside and cuts the fewest window pixels off: 27 pt for the
        /// main window, which has a toolbar, and 17 pt for Settings. Measure
        /// again when the OS changes.
        let cornerRadius: Double?
        /// How far a small window may be enlarged before it goes soft.
        let maxScale: Double?
    }
}

struct Caption: Decodable {
    let title: String
    let subtitle: String?
    /// Small print a caption needs to stay true — "needs Apple Intelligence".
    let footnote: String?
}

struct Palette {
    let top: CGColor
    let bottom: CGColor
    let title: CGColor
    let subtitle: CGColor
    let shadow: CGColor

    static let light = Palette(
        top: rgb(0xF3F7FF), bottom: rgb(0xD9E6FB),
        title: rgb(0x0B1B33), subtitle: rgb(0x46556D),
        shadow: CGColor(srgbRed: 0.05, green: 0.12, blue: 0.3, alpha: 0.28)
    )
    static let dark = Palette(
        top: rgb(0x1A2944), bottom: rgb(0x080E1B),
        title: rgb(0xF4F7FF), subtitle: rgb(0xA8B5CB),
        shadow: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6)
    )

    static func rgb(_ hex: Int) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum Failure: Error, CustomStringConvertible {
    case usage, unreadable(String), missingCaption(String, String), unwritable(String)

    var description: String {
        switch self {
        case .usage: "usage: compose.swift <panels.json> <captures> <output>"
        case let .unreadable(path): "cannot read \(path)"
        case let .missingCaption(locale, key): "captions/\(locale).json has no \"\(key)\""
        case let .unwritable(path): "cannot write \(path)"
        }
    }
}

/// Captures are taken on a Retina display: two pixels to the point.
let captureScale = 2.0
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func loadImage(_ url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw Failure.unreadable(url.path) }
    return image
}

func font(size: CGFloat, weight: NSFont.Weight) -> CTFont {
    NSFont.systemFont(ofSize: size, weight: weight) as CTFont
}

/// Lays out centred text in a box of the given width, returning the frame and
/// its height so what follows can sit under it.
func textFrame(_ text: String, font: CTFont, color: CGColor, width: CGFloat, lineHeight: CGFloat)
    -> (frame: CTFramesetter, height: CGFloat)
{
    var alignment = CTTextAlignment.center
    var lineHeightMultiple = lineHeight
    let paragraph = withUnsafeBytes(of: &alignment) { alignment in
        withUnsafeBytes(of: &lineHeightMultiple) { multiple in
            let settings = [
                CTParagraphStyleSetting(spec: .alignment, valueSize: alignment.count, value: alignment.baseAddress!),
                CTParagraphStyleSetting(spec: .lineHeightMultiple, valueSize: multiple.count, value: multiple.baseAddress!)
            ]
            return CTParagraphStyleCreate(settings, settings.count)
        }
    }
    let attributed = NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph
    ])
    let setter = CTFramesetterCreateWithAttributedString(attributed)
    let size = CTFramesetterSuggestFrameSizeWithConstraints(
        setter, CFRange(), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil
    )
    return (setter, ceil(size.height))
}

func draw(_ setter: CTFramesetter, in rect: CGRect, context: CGContext) {
    let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
    CTFrameDraw(frame, context)
}

func compose(panel: Spec.Panel, caption: Caption, capture: CGImage, size: CGSize) -> CGImage {
    // No alpha: App Store Connect refuses a panel that has any.
    let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height),
        bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    let palette = panel.appearance == "dark" ? Palette.dark : .light

    let ground = CGGradient(colorsSpace: sRGB, colors: [palette.top, palette.bottom] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(ground, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])

    // Caption, from the top down. Core Graphics counts up from the bottom.
    let textWidth = size.width * 0.84
    let textX = (size.width - textWidth) / 2
    var y = size.height - size.height * 0.085

    let title = textFrame(caption.title, font: font(size: size.width * 0.041, weight: .bold),
                          color: palette.title, width: textWidth, lineHeight: 1.02)
    y -= title.height
    draw(title.frame, in: CGRect(x: textX, y: y, width: textWidth, height: title.height), context: context)

    if let subtitle = caption.subtitle {
        y -= size.width * 0.009
        let text = textFrame(subtitle, font: font(size: size.width * 0.0185, weight: .regular),
                             color: palette.subtitle, width: textWidth, lineHeight: 1.1)
        y -= text.height
        draw(text.frame, in: CGRect(x: textX, y: y, width: textWidth, height: text.height), context: context)
    }

    var bottom = size.height * 0.06
    if let footnote = caption.footnote {
        let note = textFrame(footnote, font: font(size: size.width * 0.0105, weight: .regular),
                             color: palette.subtitle, width: textWidth, lineHeight: 1)
        draw(note.frame, in: CGRect(x: textX, y: size.height * 0.03, width: textWidth, height: note.height), context: context)
        bottom = size.height * 0.03 + note.height + size.height * 0.025
    }

    // The window, as large as the room under the caption allows.
    let room = CGRect(
        x: size.width * 0.06, y: bottom,
        width: size.width * 0.88, height: y - size.height * 0.05 - bottom
    )
    let scale = min(room.width / CGFloat(capture.width), room.height / CGFloat(capture.height),
                    CGFloat(panel.maxScale ?? 1))
    let drawn = CGSize(width: CGFloat(capture.width) * scale, height: CGFloat(capture.height) * scale)
    let rect = CGRect(
        x: ((size.width - drawn.width) / 2).rounded(), y: room.minY + (room.height - drawn.height) / 2,
        width: drawn.width, height: drawn.height
    ).integral
    let radius = CGFloat((panel.cornerRadius ?? 27) * captureScale) * scale
    let outline = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size.height * 0.012), blur: size.height * 0.05, color: palette.shadow)
    context.addPath(outline)
    context.setFillColor(palette.bottom)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(outline)
    context.clip()
    context.interpolationQuality = .high
    context.draw(capture, in: rect)
    context.restoreGState()

    return context.makeImage()!
}

func write(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw Failure.unwritable(url.path) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw Failure.unwritable(url.path) }
}

func run() throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 4 else { throw Failure.usage }
    let specURL = URL(fileURLWithPath: arguments[1])
    let captures = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let output = URL(fileURLWithPath: arguments[3], isDirectory: true)

    let spec = try JSONDecoder().decode(Spec.self, from: Data(contentsOf: specURL))
    let size = CGSize(width: spec.size[0], height: spec.size[1])
    let captionsDirectory = specURL.deletingLastPathComponent().appending(path: "captions")

    for locale in spec.locales {
        let captions = try JSONDecoder().decode(
            [String: Caption].self,
            from: Data(contentsOf: captionsDirectory.appending(path: "\(locale).json"))
        )
        let folder = output.appending(path: locale, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for panel in spec.panels {
            guard let caption = captions[panel.caption] else { throw Failure.missingCaption(locale, panel.caption) }
            let captureURL = captures.appending(path: "\(panel.capture)__\(locale)__\(panel.appearance).png")
            guard FileManager.default.fileExists(atPath: captureURL.path) else {
                print("    skipped \(locale)/\(panel.name): no \(captureURL.lastPathComponent)")
                continue
            }
            let image = compose(panel: panel, caption: caption, capture: try loadImage(captureURL), size: size)
            try write(image, to: folder.appending(path: "\(panel.name).png"))
        }
        print("    \(locale): \(spec.panels.count) panels")
    }
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
