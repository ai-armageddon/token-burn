import Foundation

/// Dimensions in Deck points, before the window's resize factor is applied.
struct DeckLayout {
    static let verticalKey = "TokenBurnVerticalMode"
    static let compactKey = "TokenBurnCompactMode"
    static let pageSize = 5

    let vertical: Bool
    let compact: Bool
    let accountCount: Int

    var slim: Bool { vertical && compact }
    var width: CGFloat { slim ? 132 : vertical || compact ? 298 : 428 }
    var headerHeight: CGFloat { slim ? 60 : compact ? 30 : vertical ? 38 : 44 }
    var headerInset: CGFloat { slim ? 7.5 : vertical || compact ? 9 : 15 }
    var footerHeight: CGFloat {
        if !compact { return 28 }
        return accountCount > Self.pageSize ? (vertical ? 24 : 20) : 0
    }

    var tileWidth: CGFloat {
        if vertical { return width - (compact ? 10 : 16) }
        return compact ? 54 : accountCount >= Self.pageSize ? 76 : 95
    }
    var tileHeight: CGFloat { vertical ? (compact ? 48 : 68) : (compact ? 79 : 157) }
    var tilesHeight: CGFloat {
        guard vertical else { return compact ? 89 : 168 }
        // Keep the page arrows stationary on a partially filled last page.
        let rows = min(Self.pageSize, max(1, accountCount))
        return CGFloat(rows) * tileHeight + (compact ? 8 : 12)
    }
    var size: CGSize { CGSize(width: width, height: headerHeight + 1 + tilesHeight + footerHeight) }
}
