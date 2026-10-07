import SwiftUI
import Testing
@testable import TidyUI

/// Reduce Motion was honoured by two drop views and nowhere else: chevrons
/// turned and rows slid in, drop targets sprang, highlights eased, whatever
/// the person had asked their Mac for. Every layout now asks these two.
@Suite("The layouts move only as much as the person has asked for")
struct ReduceMotionTests {
    @Test("A fold happens at once when motion is reduced, and animates otherwise")
    func fold() {
        #expect(Animation.fold(reduceMotion: true) == nil)
        #expect(Animation.fold(reduceMotion: false) != nil)
    }

    @Test("A change of look fades when motion is reduced, rather than springing")
    func change() {
        let spring = Animation.spring(duration: 0.25)

        #expect(Animation.change(spring, reduceMotion: false) == spring)
        #expect(Animation.change(spring, reduceMotion: true) == .easeInOut(duration: 0.15))
    }
}

@Suite("A file's size reads the same in every layout")
struct FileSizeTextTests {
    @Test("Sizes are written the Finder's way, from one shared style", arguments: [Int64(0), 86_000, 1_400_000, 7_900_000_000])
    func finderWay(bytes: Int64) {
        #expect(FileSizeText.string(bytes) == bytes.formatted(.byteCount(style: .file)))
    }
}
