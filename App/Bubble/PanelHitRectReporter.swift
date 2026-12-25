import AiboCore
import AppKit
import SwiftUI

/// Registers an invisible marker `NSView` so `AiboPanelController` can query its
/// live frame in `AiboPanel` content-view coordinates on hit-testing and clicks.
///
/// Querying live via weak references avoids stale cached rects when siblings
/// shift a bubble's origin without changing its size (which skips `layout()`).
struct PanelHitRectReporter: NSViewRepresentable {
    var key: HitKey

    enum HitKey: Hashable, Sendable {
        case collapseTray(AgentKind)
        case collapseDetailsClose
    }

    func makeNSView(context: Context) -> HitRectTrackingNSView {
        HitRectTrackingNSView(key: key)
    }

    func updateNSView(_ nsView: HitRectTrackingNSView, context: Context) {
        nsView.updateKey(key)
    }

    static func dismantleNSView(_ nsView: HitRectTrackingNSView, coordinator: ()) {
        nsView.unregister()
    }
}

final class HitRectTrackingNSView: NSView {
    private var key: PanelHitRectReporter.HitKey
    private var registeredKey: PanelHitRectReporter.HitKey?

    init(key: PanelHitRectReporter.HitKey) {
        self.key = key
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func updateKey(_ newKey: PanelHitRectReporter.HitKey) {
        if let old = registeredKey, old != newKey {
            AiboPanelController.shared.unregisterCollapseHitView(self, for: old)
            registeredKey = nil
        }
        key = newKey
        registerIfAttached()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            unregister()
        } else {
            registerIfAttached()
        }
    }

    func unregister() {
        guard let registeredKey else { return }
        AiboPanelController.shared.unregisterCollapseHitView(self, for: registeredKey)
        self.registeredKey = nil
    }

    private func registerIfAttached() {
        guard AppProcessRole.isMain, window != nil else { return }
        registeredKey = key
        AiboPanelController.shared.registerCollapseHitView(self, for: key)
    }
}
