// Composes the App Store panels from the raw captures (docs/06).
//
//   xcrun swift scripts/screenshots/compose.swift <panels.json> <captures> <output>
//   xcrun swift scripts/screenshots/compose.swift --clock <language> <taken>   the menu bar clock
//
// Deterministic, so a change to the layout is a re-run over the kept captures
// rather than a new UI run. The one thing a panel takes from outside its
// capture is the menu bar clock, and that comes from beside it: the moment it
// was taken, kept in <capture>.json. Each panel is a flat sRGB PNG with no alpha, at the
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
        /// A piece of the menu bar drawn above the window, for the panel whose
        /// capture is the menu bar extra's popover: the capture holds the
        /// popover but not the bar it hangs from.
        let menuBar: MenuBar?
        /// An SF Symbol set before the footnote — the Apple Intelligence mark
        /// beside "needs Apple Intelligence".
        let footnoteSymbol: String?
    }

    struct MenuBar: Decodable {
        /// Where the app's status item sits, as a fraction of the capture's
        /// width: over the popover, which opens beneath it.
        let itemX: Double
        /// The status item's SF Symbol, as the app draws it in that state.
        let symbol: String
    }
}

/// What scripts/screenshots.sh keeps beside each capture.
struct CaptureStamp: Decodable {
    /// When the capture was taken, as the shooting Mac's clock read it, with
    /// that Mac's offset: "2026-10-05T19:16:03+01:00".
    let takenAt: String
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
    case usage, unreadable(String), missingCaption(String, String), unwritable(String), untimed(String)
    case missingCaptures([String])

    var description: String {
        switch self {
        case .usage: "usage: compose.swift <panels.json> <captures> <output> | --clock <language> <taken>"
        case let .unreadable(path): "cannot read \(path)"
        case let .missingCaption(locale, key): "captions/\(locale).json has no \"\(key)\""
        case let .unwritable(path): "cannot write \(path)"
        case let .untimed(name): "\(name) does not say when the capture was taken, which the menu bar clock needs: shoot it again"
        case let .missingCaptures(names):
            "\(names.count) panel\(names.count == 1 ? " has" : "s have") no capture to compose from: "
                + names.joined(separator: ", ") + ". Shoot \(names.count == 1 ? "it" : "them") first."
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

func compose(panel: Spec.Panel, caption: Caption, capture: CGImage, size: CGSize, clock: String?) -> CGImage {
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
        let height = drawFootnote(footnote, symbol: panel.footnoteSymbol, palette: palette,
                                  baseline: size.height * 0.03, size: size, context: context)
        bottom = size.height * 0.03 + height + size.height * 0.025
    }

    // The window, as large as the room under the caption allows — less a
    // strip for the menu bar, where the panel draws one.
    let barRoom = panel.menuBar == nil ? 0 : size.height * 0.04
    let room = CGRect(
        x: size.width * 0.06, y: bottom,
        width: size.width * 0.88, height: y - size.height * 0.05 - bottom - barRoom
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

    if let bar = panel.menuBar, let clock {
        drawMenuBar(bar, over: rect, scale: scale, dark: panel.appearance == "dark",
                    clock: clock, context: context)
    }

    return context.makeImage()!
}

/// A footnote on one centred line, with an SF Symbol before it when the panel
/// asks for one. Returns the line's height.
func drawFootnote(_ text: String, symbol: String?, palette: Palette, baseline: CGFloat,
                  size: CGSize, context: CGContext) -> CGFloat {
    let pointSize = size.width * 0.0105
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font(size: pointSize, weight: .regular),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): palette.subtitle
    ]))
    var ascent: CGFloat = 0, descent: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))

    let icon = symbol.flatMap {
        symbolImage($0, pointSize: pointSize * 1.15, weight: .regular, color: palette.subtitle)
    }
    let gap = icon == nil ? 0 : pointSize * 0.45
    let iconWidth = icon.map { $0.size.width } ?? 0
    var x = (size.width - (iconWidth + gap + width)) / 2

    if let icon {
        // Centred on the letters' x-height rather than the line box, which is
        // where the eye puts the middle of a line of text.
        let middle = baseline + descent + (ascent - descent) * 0.36
        drawSymbol(icon, at: CGPoint(x: x, y: middle - icon.size.height / 2), context: context)
        x += iconWidth + gap
    }
    context.textPosition = CGPoint(x: x, y: baseline + descent)
    CTLineDraw(line, context)
    return ceil(ascent + descent)
}

/// An SF Symbol tinted one colour, ready to draw.
func symbolImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: CGColor) -> NSImage? {
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil),
          let tint = NSColor(cgColor: color) else { return nil }
    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
    return base.withSymbolConfiguration(configuration)
}

func drawSymbol(_ image: NSImage, at origin: CGPoint, context: CGContext) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    image.draw(in: CGRect(origin: origin, size: image.size))
    NSGraphicsContext.restoreGraphicsState()
}

/// The right-hand end of a macOS menu bar, fading out to the left, sat above
/// the window: the app's status item — highlighted, since its popover is open
/// beneath it — then Wi-Fi, battery, Control Centre and the clock, dimmed.
///
/// Drawn a third larger than the window's own scale: at the size a panel is
/// seen in the store, a bar in true proportion is too small to read as one.
/// Every item is a system symbol or text: no other app's icon is in shot.
func drawMenuBar(_ bar: Spec.MenuBar, over window: CGRect, scale: CGFloat, dark: Bool,
                 clock: String, context: CGContext) {
    let point = CGFloat(captureScale) * scale * 1.35
    let height = 24 * point
    let ink = dark ? CGColor(gray: 0.96, alpha: 1) : CGColor(gray: 0.08, alpha: 1)
    // Everything but the app's own item is set back, so the eye goes to it.
    let dimmed = ink.copy(alpha: 0.3)!
    let fill = dark ? CGColor(srgbRed: 0.16, green: 0.17, blue: 0.2, alpha: 1)
                    : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    let hairline = dark ? CGColor(gray: 1, alpha: 0.12) : CGColor(gray: 0, alpha: 0.12)

    // Laid out from the status item rightwards, as macOS lays them out.
    let item = window.minX + window.width * CGFloat(bar.itemX)
    let iconSize = 13.5 * point
    let spacing = 24 * point
    let clockLine = CTLineCreateWithAttributedString(NSAttributedString(string: clock, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font(size: 13 * point, weight: .medium),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): dimmed
    ]))
    var ascent: CGFloat = 0, descent: CGFloat = 0
    let clockWidth = CGFloat(CTLineGetTypographicBounds(clockLine, &ascent, &descent, nil))
    let systemItems = ["wifi", "battery.75percent", "switch.2"]
    let clockX = item + spacing * CGFloat(systemItems.count) + 16 * point
    let right = clockX + clockWidth + 12 * point

    // Flush with the window's top edge: the popover hangs straight from it.
    let strip = CGRect(x: window.minX, y: window.maxY, width: right - window.minX, height: height)

    // The bar and the hairline under it, fading in from the left, so it reads
    // as the end of a bar that runs on across the screen.
    let fadeStops: [CGFloat] = [0, 0.4, 1]
    for (colour, band) in [
        (fill, strip),
        (hairline, CGRect(x: strip.minX, y: strip.minY - point * 0.5, width: strip.width, height: point * 0.5))
    ] {
        context.saveGState()
        context.clip(to: band)
        let fade = CGGradient(
            colorsSpace: sRGB,
            colors: [colour.copy(alpha: 0)!, colour, colour] as CFArray,
            locations: fadeStops
        )!
        context.drawLinearGradient(
            fade, start: CGPoint(x: band.minX, y: 0), end: CGPoint(x: band.maxX, y: 0), options: []
        )
        context.restoreGState()
    }

    // The status item, with the highlight an open menu bar extra has.
    let highlight = CGRect(x: item - 14 * point, y: strip.midY - 11 * point, width: 28 * point, height: 22 * point)
    context.setFillColor(dark ? CGColor(gray: 1, alpha: 0.2) : CGColor(gray: 0, alpha: 0.1))
    context.addPath(CGPath(roundedRect: highlight, cornerWidth: 5 * point, cornerHeight: 5 * point, transform: nil))
    context.fillPath()

    for (index, name) in ([bar.symbol] + systemItems).enumerated() {
        let colour = index == 0 ? ink : dimmed
        guard let icon = symbolImage(name, pointSize: iconSize, weight: .regular, color: colour) else { continue }
        let x = item + spacing * CGFloat(index) - icon.size.width / 2
        drawSymbol(icon, at: CGPoint(x: x, y: strip.midY - icon.size.height / 2), context: context)
    }

    context.textPosition = CGPoint(x: clockX, y: strip.midY - (ascent - descent) / 2)
    CTLineDraw(clockLine, context)
}

/// The menu bar clock as macOS writes it in that language — "Fri 25 Sep 10:41"
/// — at the moment the capture was taken. The invented Mac dates every file
/// from its launch, so a clock fixed at one moment soon showed a day before
/// the newest screenshots in the window under it.
///
/// In the zone of the Mac that took it, which the moment carries: left to the
/// composing Mac's, one capture read 10:41 in London and 11:41 in Warsaw, and
/// two machines drew two panels. Nil for a moment it cannot read.
func clockText(locale: String, taken: String) -> String? {
    // "2026-10-05T19:16:03+01:00": the offset is the last six characters.
    let offset = taken.suffix(6)
    guard let moment = ISO8601DateFormatter().date(from: taken),
          let sign = offset.first, sign == "+" || sign == "-",
          let hours = Int(offset.dropFirst().prefix(2)), let minutes = Int(offset.suffix(2)),
          let zone = TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * (hours * 3_600 + minutes * 60))
    else { return nil }
    let region = Locale(identifier: locale == "pl" ? "pl_PL" : "en_GB")
    let day = DateFormatter()
    day.locale = region
    day.timeZone = zone
    day.setLocalizedDateFormatFromTemplate("EEEdMMM")
    let time = DateFormatter()
    time.locale = region
    time.timeZone = zone
    time.setLocalizedDateFormatFromTemplate("HHmm")
    let date = day.string(from: moment).replacingOccurrences(of: ",", with: "")
    return "\(date)  \(time.string(from: moment))"
}

func write(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw Failure.unwritable(url.path) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw Failure.unwritable(url.path) }
}

func run() throws {
    let arguments = CommandLine.arguments
    if arguments.count == 4, arguments[1] == "--clock" {
        guard let clock = clockText(locale: arguments[2], taken: arguments[3]) else {
            throw Failure.untimed(arguments[3])
        }
        print(clock)
        return
    }
    guard arguments.count == 4 else { throw Failure.usage }
    let specURL = URL(fileURLWithPath: arguments[1])
    let captures = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let output = URL(fileURLWithPath: arguments[3], isDirectory: true)

    let spec = try JSONDecoder().decode(Spec.self, from: Data(contentsOf: specURL))
    let size = CGSize(width: spec.size[0], height: spec.size[1])
    let captionsDirectory = specURL.deletingLastPathComponent().appending(path: "captions")

    // A panel without its capture is a failure, not a skip: the set is what
    // goes to App Store Connect, and one quietly short of a panel looked, by
    // the count printed under it, like a whole one. The rest are still
    // composed, so a single run names every capture that is missing.
    var missing: [String] = []
    for locale in spec.locales {
        let captions = try JSONDecoder().decode(
            [String: Caption].self,
            from: Data(contentsOf: captionsDirectory.appending(path: "\(locale).json"))
        )
        let folder = output.appending(path: locale, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var composed = 0
        for panel in spec.panels {
            guard let caption = captions[panel.caption] else { throw Failure.missingCaption(locale, panel.caption) }
            let captureURL = captures.appending(path: "\(panel.capture)__\(locale)__\(panel.appearance).png")
            guard FileManager.default.fileExists(atPath: captureURL.path) else {
                print("    missing \(locale)/\(panel.name): no \(captureURL.lastPathComponent)")
                missing.append(captureURL.lastPathComponent)
                continue
            }
            var clock: String?
            if panel.menuBar != nil {
                let stampURL = captureURL.deletingPathExtension().appendingPathExtension("json")
                guard let data = try? Data(contentsOf: stampURL),
                      let stamp = try? JSONDecoder().decode(CaptureStamp.self, from: data),
                      let text = clockText(locale: locale, taken: stamp.takenAt)
                else { throw Failure.untimed(stampURL.lastPathComponent) }
                clock = text
            }
            let image = compose(panel: panel, caption: caption, capture: try loadImage(captureURL),
                                size: size, clock: clock)
            try write(image, to: folder.appending(path: "\(panel.name).png"))
            composed += 1
        }
        print("    \(locale): \(composed) of \(spec.panels.count) panels")
    }
    if !missing.isEmpty { throw Failure.missingCaptures(missing) }
}

do {
    try run()
} catch {
    // After what was printed, which is buffered when it goes to a pipe.
    fflush(stdout)
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
