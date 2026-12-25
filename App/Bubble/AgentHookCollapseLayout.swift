import CoreGraphics

/// Shared geometry for collapsed agent-hook trays and the popped-out list bubble.
enum AgentHookCollapseLayout {
    /// Visible height added below a collapsed agent bubble.
    static let trayPeekHeight: CGFloat = 28
    /// Small upward overlap behind the main card's bottom corners so there is no gap.
    /// Kept below the main card's 12pt content padding so it never touches text.
    static let trayOverlap: CGFloat = 5
    /// Horizontal inset relative to the main card body (matches screenshot mockup).
    static let trayHorizontalInset: CGFloat = 20
    static let trayCornerRadius: CGFloat = 14
    static let trayHorizontalPadding: CGFloat = 12

    /// Vertical gap between the main bubble and the expanded folded-hooks bubble below it.
    static let detailStackSpacing: CGFloat = 4
    /// Max height of the entire expanded collapse-hooks bubble (header + padding + scrollable list).
    static let detailCardMaxHeight: CGFloat = 236
    static let detailHeaderHeight: CGFloat = 20
    static let detailSectionSpacing: CGFloat = 8
    static let detailRowHeight: CGFloat = 24
    static let detailRowSpacing: CGFloat = 2
    static let detailContentPadding: CGFloat = 12
    static let detailCornerRadius: CGFloat = 16
    static let detailMinWidth: CGFloat = 220

    static var detailMaxHeight: CGFloat {
        max(
            detailRowHeight,
            detailCardMaxHeight - (detailContentPadding * 2 + detailHeaderHeight + detailSectionSpacing)
        )
    }

    static func detailListHeight(rowCount: Int) -> CGFloat {
        guard rowCount > 0 else { return detailRowHeight }
        let raw = CGFloat(rowCount) * detailRowHeight
            + CGFloat(max(0, rowCount - 1)) * detailRowSpacing
        return min(detailMaxHeight, raw)
    }

    static func detailCardHeight(rowCount: Int) -> CGFloat {
        detailContentPadding * 2
            + detailHeaderHeight
            + detailSectionSpacing
            + detailListHeight(rowCount: rowCount)
    }
}
