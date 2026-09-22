import AppKit
import SwiftUI

/// The colour tokens every direction shares.
///
/// Tidy Mint as specified (#3EBFA5 / #4AD6BA) is too light to carry white text
/// (2.3:1) or to stand on its own as a mark on white (also 2.3:1, under the 3:1
/// that graphics need). So the mocks split it by job: a deeper "ink" mint for
/// anything that is text, a checkbox or a filled button, and the brand mint for
/// large marks where it sits on its own wash or on a dark window.
enum Theme {
    /// Tint for links, checkboxes and selection. #12806A is 4.9:1 on white.
    static let mint = Color.dynamic(light: 0x12806A, dark: 0x3CCBAE)
    /// Fill of the one prominent button. White on it is 4.9:1 light, 4.3:1 dark.
    static let mintFill = Color.dynamic(light: 0x12806A, dark: 0x148A72)
    /// Large marks: the receipt check, highlight strokes, the drop target.
    static let mintMark = Color.dynamic(light: 0x1E9C84, dark: 0x4AD6BA)
    /// Background wash behind mint marks.
    static let mintWash = Color.dynamic(light: 0x1E9C84, dark: 0x4AD6BA, opacity: 0.12)

    /// The icon's folder blue, for destination folders only (Before & After).
    static let folderBlue = Color.dynamic(light: 0x3A8BF0, dark: 0x5CA8FF)

    static let caution = Color(nsColor: .systemOrange)
    static let cautionWash = Color.dynamic(light: 0xF5A524, dark: 0xF5A524, opacity: 0.12)
    static let danger = Color(nsColor: .systemRed)

    static let windowBackground = Color(nsColor: .windowBackgroundColor)
    static let contentBackground = Color(nsColor: .textBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor)
    /// `.secondary` as a concrete colour, for tints: a menu tinted with the
    /// hierarchical style draws its label in the primary colour instead.
    static let secondaryLabel = Color(nsColor: .secondaryLabelColor)
}

extension Color {
    /// A colour that follows the appearance of whatever draws it, the way an
    /// asset-catalog colour would.
    static func dynamic(light: UInt32, dark: UInt32, opacity: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: opacity)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Font {
    /// The one expressive typographic touch: rounded numerals for counts that
    /// matter. Monospaced digits so a live count never jitters.
    static func count(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        .system(style, design: .rounded).weight(weight).monospacedDigit()
    }
}

/// Real window sizes. Ledger keeps today's window; the two split layouts need
/// room for two columns and say so.
public enum MockWindowSize {
    public static let ledger = CGSize(width: 640, height: 520)
    public static let workbench = CGSize(width: 820, height: 560)
    public static let beforeAfter = CGSize(width: 840, height: 560)
}
