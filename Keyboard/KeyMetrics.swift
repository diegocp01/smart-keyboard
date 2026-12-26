import UIKit

/// Key sizes in points, measured from Apple's keyboard on each kind of screen.
struct KeyMetrics: Equatable {
    var side: CGFloat
    var gap: CGFloat
    var rowGap: CGFloat
    var keyHeight: CGFloat
    var top: CGFloat
    var bottom: CGFloat
    var radius: CGFloat
    var letterSize: CGFloat
    var labelSize: CGFloat
    var iconSize: CGFloat
    /// Widths of 123, the globe and return, where 1 is a letter key and its gap.
    var smallKeyUnits: CGFloat
    var returnUnits: CGFloat

    var totalHeight: CGFloat { top + keyHeight * 4 + rowGap * 3 + bottom }

    /// Any iPhone held upright, and the iPhone Duo folded.
    static let phone = KeyMetrics(
        side: 7, gap: 6, rowGap: 11, keyHeight: 43, top: 5.5, bottom: 5.5, radius: 8.5,
        letterSize: 23, labelSize: 17, iconSize: 18, smallKeyUnits: 1.25, returnUnits: 2.5
    )

    /// iPhone Duo unfolded, held tall.
    static let unfoldedTall = KeyMetrics(
        side: 11, gap: 9, rowGap: 14.7, keyHeight: 49.2, top: 6, bottom: 3, radius: 12,
        letterSize: 25, labelSize: 18, iconSize: 20, smallKeyUnits: 0.935, returnUnits: 1.4
    )

    /// iPhone Duo unfolded, held wide.
    static let unfoldedWide = KeyMetrics(
        side: 10, gap: 10, rowGap: 13, keyHeight: 42.3, top: 5.5, bottom: 3.5, radius: 12,
        letterSize: 25, labelSize: 18, iconSize: 20, smallKeyUnits: 0.935, returnUnits: 1.4
    )

    /// An iPhone on its side, where height is tight.
    static let short = KeyMetrics(
        side: 7, gap: 6, rowGap: 8, keyHeight: 32, top: 4, bottom: 4, radius: 8,
        letterSize: 22, labelSize: 16, iconSize: 17, smallKeyUnits: 1.25, returnUnits: 2.4
    )

    static func fitting(width: CGFloat, isShort: Bool) -> KeyMetrics {
        if isShort { return .short }
        if width < 560 { return .phone }
        return width < 760 ? .unfoldedTall : .unfoldedWide
    }
}
