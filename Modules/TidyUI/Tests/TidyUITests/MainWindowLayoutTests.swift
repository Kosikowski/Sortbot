import CoreGraphics
import Testing
import TidyUI

@Suite("Main window — one minimum for every layout")
struct MainWindowLayoutTests {
    @Test("Every layout is designed at a size the window can be", arguments: MainWindowLayout.allCases)
    func idealIsAtLeastMinimum(layout: MainWindowLayout) {
        #expect(layout.idealSize.width >= MainWindowLayout.minimumSize.width)
        #expect(layout.idealSize.height >= MainWindowLayout.minimumSize.height)
    }
}
