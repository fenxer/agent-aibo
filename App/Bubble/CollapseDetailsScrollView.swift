import AiboCore
import AppKit
import SwiftUI

/// AppKit scroll view rendering a compact list of agent hook statuses inside
/// the popped-out `.collapseDetails` bubble. Mirrors `InspectJSONScrollView`:
/// SwiftUI `ScrollView` expands to full height under `fixedSize(vertical: true)`,
/// while `NSScrollView` stays capped and receives forwarded wheel events from
/// `PassThroughHostingView`.
struct CollapseDetailsScrollView: NSViewRepresentable {
    var items: [StatusBubbleItem]
    var prefersLightInk: Bool
    var maxHeight: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .allowed
        scroll.wantsLayer = true
        scroll.layer?.masksToBounds = true

        let doc = CollapseDetailsDocumentView()
        scroll.documentView = doc
        context.coordinator.documentView = doc
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let doc = context.coordinator.documentView else { return }
        let width = max(1, scroll.contentView.bounds.width)
        doc.update(items: items, prefersLightInk: prefersLightInk, width: width)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NSScrollView,
        context: Context
    ) -> CGSize? {
        let width = max(1, proposal.width ?? 240)
        let listHeight = min(
            maxHeight,
            AgentHookCollapseLayout.detailListHeight(rowCount: items.count)
        )
        if let doc = context.coordinator.documentView ?? nsView.documentView as? CollapseDetailsDocumentView {
            doc.update(items: items, prefersLightInk: prefersLightInk, width: width)
        }
        return CGSize(width: width, height: listHeight)
    }

    final class Coordinator {
        fileprivate var documentView: CollapseDetailsDocumentView?
    }
}

/// Flipped document view hosting lightweight AppKit row views.
/// Never takes first responder on the non-activating panel.
fileprivate final class CollapseDetailsDocumentView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    private var rowViews: [CollapseDetailRowView] = []
    private var lastItems: [StatusBubbleItem] = []
    private var lastPrefersLightInk: Bool?
    private var lastWidth: CGFloat = 0

    func update(items: [StatusBubbleItem], prefersLightInk: Bool, width: CGFloat) {
        let contentSame = lastPrefersLightInk == prefersLightInk
            && lastItems.count == items.count
            && zip(lastItems, items).allSatisfy { $0.showsSamePresentedFace(as: $1) }
        let widthSame = abs(lastWidth - width) < 0.5
        if contentSame && widthSame { return }

        lastItems = items
        lastPrefersLightInk = prefersLightInk
        lastWidth = width

        let rowHeight = AgentHookCollapseLayout.detailRowHeight
        let rowSpacing = AgentHookCollapseLayout.detailRowSpacing
        let totalHeight = items.isEmpty
            ? rowHeight
            : CGFloat(items.count) * rowHeight + CGFloat(max(0, items.count - 1)) * rowSpacing

        frame = NSRect(x: 0, y: 0, width: max(1, width), height: totalHeight)

        // Reuse existing row views to avoid churn on updates.
        while rowViews.count > items.count {
            rowViews.removeLast().removeFromSuperview()
        }
        while rowViews.count < items.count {
            let row = CollapseDetailRowView()
            addSubview(row)
            rowViews.append(row)
        }

        for (index, item) in items.enumerated() {
            let y = CGFloat(index) * (rowHeight + rowSpacing)
            let row = rowViews[index]
            row.frame = NSRect(x: 0, y: y, width: max(1, width), height: rowHeight)
            row.configure(with: item, prefersLightInk: prefersLightInk)
        }
    }
}

private final class CollapseDetailRowView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    private let indicatorDot = NSView()
    private let indicatorIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let progressLabel = NSTextField(labelWithString: "")

    private var usesIcon = false
    private var hasTitle = false
    private var hasProgress = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        indicatorDot.wantsLayer = true
        indicatorDot.layer?.cornerRadius = 2
        addSubview(indicatorDot)

        indicatorIcon.imageScaling = .scaleProportionallyDown
        addSubview(indicatorIcon)

        for label in [titleLabel, statusLabel, progressLabel] {
            label.isEditable = false
            label.isSelectable = false
            label.isBordered = false
            label.drawsBackground = false
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.cell?.truncatesLastVisibleLine = true
            addSubview(label)
        }

        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusLabel.font = .systemFont(ofSize: 12, weight: .regular)
        progressLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with item: StatusBubbleItem, prefersLightInk: Bool) {
        let ink: NSColor = prefersLightInk ? .white : .black

        if item.isAwaitingApproval {
            usesIcon = true
            indicatorIcon.image = NSImage(
                systemSymbolName: "arrow.right.circle.fill",
                accessibilityDescription: nil
            )
            indicatorIcon.contentTintColor = ink
        } else if item.isDismissible {
            usesIcon = true
            indicatorIcon.image = NSImage(
                systemSymbolName: "xmark.circle.fill",
                accessibilityDescription: nil
            )
            indicatorIcon.contentTintColor = .systemRed
        } else if item.animatesEllipsis {
            usesIcon = false
            indicatorDot.layer?.backgroundColor = ink.withAlphaComponent(0.55).cgColor
        } else {
            usesIcon = true
            indicatorIcon.image = NSImage(
                systemSymbolName: "checkmark.circle.fill",
                accessibilityDescription: nil
            )
            indicatorIcon.contentTintColor = ink.withAlphaComponent(0.45)
        }
        indicatorIcon.isHidden = !usesIcon
        indicatorDot.isHidden = usesIcon

        let title: String
        if item.isSubagent {
            if let project = item.projectName, !project.isEmpty {
                title = "\(project) · Subagent"
            } else {
                title = "Subagent"
            }
        } else {
            title = item.projectName?.isEmpty == false ? (item.projectName ?? "") : ""
        }
        hasTitle = !title.isEmpty
        titleLabel.stringValue = title
        titleLabel.textColor = ink.withAlphaComponent(0.65)
        titleLabel.isHidden = !hasTitle

        statusLabel.stringValue = item.text
        statusLabel.textColor = ink

        if let progress = item.planProgress, progress.total > 0 {
            hasProgress = true
            progressLabel.stringValue = "\(progress.current)/\(progress.total)"
            progressLabel.textColor = ink.withAlphaComponent(0.55)
        } else {
            hasProgress = false
            progressLabel.stringValue = ""
        }
        progressLabel.isHidden = !hasProgress

        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        let centerY = h / 2

        let indicatorSlot: CGFloat = 14
        if usesIcon {
            let iconSize: CGFloat = 12
            indicatorIcon.frame = NSRect(
                x: 0,
                y: centerY - iconSize / 2,
                width: iconSize,
                height: iconSize
            )
        } else {
            let dotSize: CGFloat = 4
            indicatorDot.frame = NSRect(
                x: 4,
                y: centerY - dotSize / 2,
                width: dotSize,
                height: dotSize
            )
        }

        var cursorX = indicatorSlot + 6
        var rightEdge = w

        if hasProgress {
            let size = progressLabel.sizeThatFits(NSSize(width: 60, height: h))
            let pWidth = ceil(size.width)
            let pHeight = ceil(size.height)
            progressLabel.frame = NSRect(
                x: rightEdge - pWidth,
                y: centerY - pHeight / 2,
                width: pWidth,
                height: pHeight
            )
            rightEdge -= pWidth + 6
        }

        let available = max(0, rightEdge - cursorX)
        if hasTitle {
            let titleSize = titleLabel.sizeThatFits(NSSize(width: available, height: h))
            let maxTitleWidth = min(ceil(titleSize.width), available * 0.45)
            let tHeight = ceil(titleSize.height)
            titleLabel.frame = NSRect(
                x: cursorX,
                y: centerY - tHeight / 2,
                width: maxTitleWidth,
                height: tHeight
            )
            cursorX += maxTitleWidth + 6
        }

        let statusWidth = max(0, rightEdge - cursorX)
        let sHeight = ceil(statusLabel.sizeThatFits(NSSize(width: statusWidth, height: h)).height)
        statusLabel.frame = NSRect(
            x: cursorX,
            y: centerY - sHeight / 2,
            width: statusWidth,
            height: sHeight
        )
    }
}
