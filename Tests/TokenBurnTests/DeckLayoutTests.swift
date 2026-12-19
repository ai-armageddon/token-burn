import Foundation
import Testing
@testable import TokenBurn

struct DeckLayoutTests {
    @Test(arguments: [false, true])
    func verticalDeckFitsTheAccountCountAndKeepsThePagerInPlace(compact: Bool) {
        func layout(_ count: Int) -> DeckLayout {
            DeckLayout(vertical: true, compact: compact, accountCount: count)
        }
        #expect(layout(0).size == layout(1).size)
        #expect(layout(3).size.height == layout(1).size.height + 2 * layout(1).tileHeight)
        #expect(layout(5).size == CGSize(width: compact ? 132 : 298, height: compact ? 309 : 419))
        #expect(layout(6).size == layout(10).size)
        #expect(layout(6).tilesHeight == layout(5).tilesHeight)
        #expect(layout(6).footerHeight > 0)
        #expect(layout(6).size.height == layout(5).size.height + (compact ? 24 : 0))
    }
}
