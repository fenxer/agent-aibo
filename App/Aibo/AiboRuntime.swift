import AiboCore
import AiboIngest
import Foundation
import SwiftUI

@MainActor
@Observable
final class AiboRuntime {
    static let shared = AiboRuntime()

    private(set) var world = AiboWorldState()
    /// Active status bubbles, newest first. Empty when idle.
    private(set) var bubbleItems: [StatusBubbleItem] = []
    /// Hook sprite for the desktop pet. `nil` while every session is idle.
    /// Published only when the resolved sprite or activity changes, so a hook
    /// burst does not redraw the pet or the bubbles.
    private(set) var hookPresentation: AiboDisplayPresentation?
    private(set) var cursorHooksInstalled = false
    private(set) var codexHooksInstalled = false
    private(set) var deepseekPluginInstalled = false
    private(set) var antigravityHooksInstalled = false
    private(set) var cursorHostAppInstalled = false
    private(set) var codexHostAppInstalled = false
    private(set) var antigravityHostAppInstalled = false
    private(set) var webhookListening = false
    private(set) var lastErrorMessage: String?
    /// Last tunnel probe result for Webhook settings (Unknown / OK / Down / …).
    private(set) var tunnelHealthStatus: TunnelHealthStatus = .unknown
    /// Newest-first webhook receive history shown in Settings (capped).
    private(set) var receiveLogEntries: [ReceiveLogEntry] = []
    /// Total records currently on disk (may exceed the UI window).
    private(set) var receiveLogTotalCount = 0

    enum TunnelHealthStatus: Equatable, Sendable {
        case unknown
        /// Webhook disabled or Public URL empty — probe skipped.
        case skipped
        /// HTTP probe in flight (Settings label feedback).
        case checking
        case ok
        case down
        /// Public URL set but local listener is not running.
        case listenerStopped

        var settingsLabel: String {
            switch self {
            case .unknown: String(localized: "Unknown")
            case .skipped: String(localized: "—")
            case .checking: String(localized: "Checking…")
            case .ok: String(localized: "OK")
            case .down: String(localized: "Down")
            case .listenerStopped: String(localized: "Listener stopped")
            }
        }

        /// SF Symbol for menu / glance UI (monochrome in AppKit menus).
        var menuSystemImage: String {
            switch self {
            case .ok: "checkmark.circle.fill"
            case .down, .listenerStopped: "xmark.octagon.fill"
            case .checking: "wave.3.left"
            case .unknown, .skipped: "questionmark.circle"
            }
        }

        var wireValue: SettingsTunnelHealthWire {
            switch self {
            case .unknown: .unknown
            case .skipped: .skipped
            case .checking: .checking
            case .ok: .ok
            case .down: .down
            case .listenerStopped: .listenerStopped
            }
        }

        init(wire: SettingsTunnelHealthWire) {
            switch wire {
            case .unknown: self = .unknown
            case .skipped: self = .skipped
            case .checking: self = .checking
            case .ok: self = .ok
            case .down: self = .down
            case .listenerStopped: self = .listenerStopped
            }
        }
    }

    func applyMirroredSnapshot(_ snapshot: SettingsMainSnapshot) {
        if cursorHooksInstalled != snapshot.cursorHooksInstalled {
            cursorHooksInstalled = snapshot.cursorHooksInstalled
        }
        if codexHooksInstalled != snapshot.codexHooksInstalled {
            codexHooksInstalled = snapshot.codexHooksInstalled
        }
        if deepseekPluginInstalled != snapshot.deepseekPluginInstalled {
            deepseekPluginInstalled = snapshot.deepseekPluginInstalled
        }
        if antigravityHooksInstalled != snapshot.antigravityHooksInstalled {
            antigravityHooksInstalled = snapshot.antigravityHooksInstalled
        }
        if cursorHostAppInstalled != snapshot.cursorHostAppInstalled {
            cursorHostAppInstalled = snapshot.cursorHostAppInstalled
        }
        if codexHostAppInstalled != snapshot.codexHostAppInstalled {
            codexHostAppInstalled = snapshot.codexHostAppInstalled
        }
        if antigravityHostAppInstalled != snapshot.antigravityHostAppInstalled {
            antigravityHostAppInstalled = snapshot.antigravityHostAppInstalled
        }
        if webhookListening != snapshot.webhookListening {
            webhookListening = snapshot.webhookListening
        }
        let nextTunnelStatus = TunnelHealthStatus(wire: snapshot.tunnelHealthStatus)
        if tunnelHealthStatus != nextTunnelStatus {
            tunnelHealthStatus = nextTunnelStatus
        }
        if lastErrorMessage != snapshot.lastRuntimeErrorMessage {
            lastErrorMessage = snapshot.lastRuntimeErrorMessage
        }
        if ingestLoggingEnabled != snapshot.ingestLoggingEnabled {
            ingestLoggingEnabled = snapshot.ingestLoggingEnabled
        }
        if ingestLogEntryCount != snapshot.ingestLogEntryCount {
            ingestLogEntryCount = snapshot.ingestLogEntryCount
        }
        if receiveLogEntries != snapshot.receiveLogEntries {
            receiveLogEntries = snapshot.receiveLogEntries
        }
        if receiveLogTotalCount != snapshot.receiveLogTotalCount {
            receiveLogTotalCount = snapshot.receiveLogTotalCount
        }
    }

    private static let tunnelWarningBubbleID = "tunnel:health"
    private static let tunnelProbeTimeout: TimeInterval = 10
    /// Automatic Down (wake / path / recovery) waits this long before the Warning bubble.
    /// Manual Check and settings changes present immediately. One-shot, not a poll.
    private static let tunnelWarningPresentGrace: Duration = .seconds(12)
    /// First time the warning was actually shown; kept across reprobes so relative time doesn't jump.
    private var tunnelWarningDetectedAt: Date?
    /// Consecutive `.ok` probes while a warning may be up — recovery series needs 2 before clear.
    private var consecutiveTunnelOKCount = 0
    /// Pending Warning present after present-grace; nil when none armed.
    private var tunnelWarningPresentTask: Task<Void, Never>?

    enum TunnelHealthClearPolicy: Sendable {
        /// Manual / settings: one OK clears; Down presents immediately.
        case immediate
        /// Wake / path recovery: two OKs to clear; Down waits for present grace.
        case recovery
    }

    /// Whether the tunnel warning bubble is currently shown (recovery series stops early when false after OK).
    var tunnelWarningBubbleVisible: Bool { tunnelWarningBubble != nil }

    private var server: UnixSocketServer?
    private var webhookServer: WebhookServer?
    private var consumeTask: Task<Void, Never>?
    /// Coalesces hook-driven bubble and panel updates onto the next turn.
    private var presentationCoalesceTask: Task<Void, Never>?
    /// Live socket lines waiting for one off-main parse + one presentation pass.
    private let liveHookLines = HookLineBuffer()
    private var liveHookDrainTask: Task<Void, Never>?
    private let ingestLogQueue = DispatchQueue(label: "work.fenx.aibo.ingest-log", qos: .utility)
    private let receiveLogQueue = DispatchQueue(label: "work.fenx.aibo.receive-log", qos: .utility)
    private var webhookTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    /// One-shot refresh when Cursor `.usingTool` has been silent long enough for the stall CTA.
    private var cursorUsingToolStallTasks: [SessionKey: Task<Void, Never>] = [:]
    private var waitingApprovalEscalationTasks: [SessionKey: Task<Void, Never>] = [:]
    private var webhookBubbles: [StatusBubbleItem] = []
    /// Separate from webhookBubbles so dismiss mode / Receive Log never touch it.
    private var tunnelWarningBubble: StatusBubbleItem?
    private var webhookExpiryTasks: [String: Task<Void, Never>] = [:]
    private var tunnelProbeTask: Task<TunnelHealthStatus, Never>?
    /// Bumps on each probe so a cancelled check doesn't clobber a newer one.
    private var tunnelProbeGeneration = 0
    /// Project / model labels keyed by session; merged across hook events.
    private var sessionDisplayMeta: [SessionKey: SessionDisplayMeta] = [:]
    /// Agent bubble id whose payload card is open. One at a time.
    private var inspectingBubbleID: String?
    /// Agent whose folded hook detail list bubble is currently popped out. One at a time.
    private var expandedCollapseAgent: AgentKind?
    /// Inspect Copy just succeeded; StatusBubble shows “Copied” until reset.
    private(set) var inspectJustCopiedID: String?
    private var inspectCopiedResetTask: Task<Void, Never>?
    /// Last hook event name per session — drives Petdex sprite row lookup.
    private var sessionHookEvents: [SessionKey: String] = [:]
    /// When true, every hook line is appended to ingest-log.jsonl. Default off.
    private(set) var ingestLoggingEnabled = false
    private(set) var ingestLogEntryCount = 0
    private static let ingestLoggingDefaultsKey = "settings.recordHookLog"
    private static let legacyIngestLoggingDefaultsKey = "debug.ingestLoggingEnabled"
    #if DEBUG
    private var debugBubbleItems: [StatusBubbleItem] = []
    private var debugPlanProgressTask: Task<Void, Never>?
    #endif

    /// Sprite row for one session (idle mapping when the hook file has no row).
    func sprite(for key: SessionKey, snapshot: SessionSnapshot) -> PetdexSpriteState {
        HookSpriteSettings.shared.resolve(
            agent: key.agent,
            hookEventName: sessionHookEvents[key],
            activity: snapshot.activity
        )
    }

    private struct SessionDisplayMeta: Equatable, Sendable {
        var projectName: String?
        var modelName: String?
        var isSubagent: Bool = false
        /// Codex plan mode / update_plan — show “is planning” while `.thinking`.
        var prefersPlanningCopy: Bool = false
        /// Codex `update_plan` checklist. Sticky until the session goes idle.
        var planProgress: AgentPlanProgress? = nil
        /// Codex `PermissionRequest` tool name. Cleared on any other event.
        var waitingToolName: String? = nil
        /// Last applied hook stdin line. Memory only; not written to ingest-log.
        var lastHookJSON: String? = nil
    }

    private enum HookIngestSource: String {
        case queue
        case socket
    }

    private init() {
        if UserDefaults.standard.object(forKey: Self.ingestLoggingDefaultsKey) != nil {
            ingestLoggingEnabled = UserDefaults.standard.bool(forKey: Self.ingestLoggingDefaultsKey)
        } else if UserDefaults.standard.object(forKey: Self.legacyIngestLoggingDefaultsKey) != nil {
            ingestLoggingEnabled = UserDefaults.standard.bool(forKey: Self.legacyIngestLoggingDefaultsKey)
        }
    }

    func start() {
        refreshHookInstallation()
        refreshHostAppPresence()
        reloadReceiveLog()
        refreshIngestLogCount()

        do {
            let queued = try HookQueue.drain()
            recordIngestDrain(count: queued.count)
            let drainedAt = Date()
            for item in queued {
                handle(
                    jsonLine: item.line,
                    at: drainedAt,
                    source: .queue,
                    queuedAt: item.queuedAt
                )
            }

            let server = UnixSocketServer()
            let stream = try server.start()
            self.server = server

            consumeTask?.cancel()
            // Detached so a burst can queue lines without occupying the main
            // actor. The drain below parses off-main and publishes once.
            consumeTask = Task.detached { [weak self] in
                for await line in stream {
                    await self?.enqueueLiveHookLine(line)
                }
            }
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to start hook listener")
        }

        syncWebhookServer()
        syncMusicPlaybackMonitor()
        scheduleWatchdog()
        TunnelHealthMonitor.shared.syncMonitoringState()
    }

    func stop() {
        TunnelHealthMonitor.shared.stop()
        consumeTask?.cancel()
        liveHookDrainTask?.cancel()
        liveHookDrainTask = nil
        presentationCoalesceTask?.cancel()
        presentationCoalesceTask = nil
        webhookTask?.cancel()
        idleTask?.cancel()
        watchdogTask?.cancel()
        tunnelProbeTask?.cancel()
        tunnelProbeTask = nil
        cancelDeferredTunnelWarning()
        for task in cursorUsingToolStallTasks.values {
            task.cancel()
        }
        cursorUsingToolStallTasks.removeAll()
        for task in waitingApprovalEscalationTasks.values {
            task.cancel()
        }
        waitingApprovalEscalationTasks.removeAll()
        for task in webhookExpiryTasks.values {
            task.cancel()
        }
        webhookExpiryTasks.removeAll()
        server?.stop()
        server = nil
        webhookServer?.stop()
        webhookServer = nil
        webhookListening = false
        MusicPlaybackMonitor.shared.stop()
    }

    func syncMusicPlaybackMonitor() {
        if AppSettings.shared.musicNotesEnabled {
            MusicPlaybackMonitor.shared.start()
        } else {
            MusicPlaybackMonitor.shared.stop()
        }
    }

    func syncWebhookServer() {
        webhookTask?.cancel()
        webhookTask = nil
        webhookServer?.stop()
        webhookServer = nil
        webhookListening = false

        guard AppSettings.shared.webhookEnabled else {
            TunnelHealthMonitor.shared.syncMonitoringState(triggerCheck: true)
            return
        }

        let port = AppSettings.shared.webhookPort
        // Snapshot for the accept queue; regenerate restarts the server via syncWebhookServer().
        let secret = AppSettings.shared.webhookSecret
        let server = WebhookServer(port: port, secretProvider: { secret })

        do {
            let stream = try server.start()
            webhookServer = server
            webhookListening = true
            lastErrorMessage = nil

            webhookTask = Task { [weak self] in
                for await delivery in stream {
                    await MainActor.run {
                        self?.ingestWebhook(delivery)
                    }
                }
                await MainActor.run {
                    self?.webhookListening = false
                }
            }
        } catch {
            webhookServer = nil
            webhookListening = false
            lastErrorMessage = String(localized: "Failed to start webhook listener")
        }
        TunnelHealthMonitor.shared.syncMonitoringState(triggerCheck: true)
    }

    /// Probe the configured public URL once. GET: 405 from our listener means the tunnel reached this Mac.
    @discardableResult
    func checkTunnelHealth(clearPolicy: TunnelHealthClearPolicy = .immediate) async -> TunnelHealthStatus {
        tunnelProbeTask?.cancel()
        tunnelProbeTask = nil

        guard AppSettings.shared.webhookEnabled else {
            applyTunnelHealth(.skipped, clearPolicy: clearPolicy)
            return .skipped
        }
        guard AppSettings.shared.resolvedPublicWebhookURL != nil else {
            applyTunnelHealth(.skipped, clearPolicy: clearPolicy)
            return .skipped
        }
        guard webhookListening else {
            applyTunnelHealth(.listenerStopped, clearPolicy: clearPolicy)
            return .listenerStopped
        }

        tunnelProbeGeneration += 1
        let generation = tunnelProbeGeneration
        let statusBeforeProbe: TunnelHealthStatus =
            tunnelHealthStatus == .checking ? .unknown : tunnelHealthStatus
        tunnelHealthStatus = .checking

        let probe = Task { await Self.probePublicWebhookURL() }
        tunnelProbeTask = probe
        let status = await probe.value
        if generation == tunnelProbeGeneration {
            tunnelProbeTask = nil
        }
        guard !Task.isCancelled, !probe.isCancelled else {
            if generation == tunnelProbeGeneration, tunnelHealthStatus == .checking {
                tunnelHealthStatus = statusBeforeProbe
            }
            return tunnelHealthStatus
        }
        guard generation == tunnelProbeGeneration else { return status }
        applyTunnelHealth(status, clearPolicy: clearPolicy)
        return status
    }

    /// Local network path is unsatisfied — tunnel cannot work; skip HTTP.
    /// Warning bubble uses recovery grace (lid-open / Wi-Fi reconnect is usually brief).
    func markTunnelOfflineFromLocalPath() {
        guard AppSettings.shared.webhookEnabled else {
            applyTunnelHealth(.skipped, clearPolicy: .immediate)
            return
        }
        guard AppSettings.shared.resolvedPublicWebhookURL != nil else {
            applyTunnelHealth(.skipped, clearPolicy: .immediate)
            return
        }
        applyTunnelHealth(.down, clearPolicy: .recovery)
    }

    private func applyTunnelHealth(_ status: TunnelHealthStatus, clearPolicy: TunnelHealthClearPolicy) {
        switch status {
        case .down:
            consecutiveTunnelOKCount = 0
            tunnelHealthStatus = .down
            if clearPolicy == .immediate {
                cancelDeferredTunnelWarning()
                presentTunnelWarningBubble()
            } else {
                scheduleDeferredTunnelWarning()
            }
        case .ok:
            cancelDeferredTunnelWarning()
            consecutiveTunnelOKCount += 1
            tunnelHealthStatus = .ok
            let shouldClear =
                tunnelWarningBubble == nil
                || clearPolicy == .immediate
                || consecutiveTunnelOKCount >= 2
            if shouldClear {
                consecutiveTunnelOKCount = 0
                clearTunnelWarningBubble(resetDetectionClock: true)
            }
        case .skipped:
            cancelDeferredTunnelWarning()
            consecutiveTunnelOKCount = 0
            tunnelHealthStatus = .skipped
            clearTunnelWarningBubble(resetDetectionClock: true)
        case .unknown, .listenerStopped:
            // Transient listener restarts must not clear/recreate the warning
            // (that was resetting lastEventAt and making “40s” jump to “18s”).
            tunnelHealthStatus = status
        case .checking:
            tunnelHealthStatus = .checking
        }
    }

    private func scheduleDeferredTunnelWarning() {
        guard tunnelWarningBubble == nil else { return }
        guard tunnelWarningPresentTask == nil else { return }
        tunnelWarningPresentTask = Task { [weak self] in
            try? await Task.sleep(for: Self.tunnelWarningPresentGrace)
            guard !Task.isCancelled else { return }
            self?.finishDeferredTunnelWarning()
        }
    }

    private func cancelDeferredTunnelWarning() {
        tunnelWarningPresentTask?.cancel()
        tunnelWarningPresentTask = nil
    }

    private func finishDeferredTunnelWarning() {
        tunnelWarningPresentTask = nil
        guard AppSettings.shared.webhookEnabled else { return }
        guard AppSettings.shared.resolvedPublicWebhookURL != nil else { return }
        // Not cancelled by OK/skipped — present even if a probe is in flight (.checking).
        presentTunnelWarningBubble()
    }

    private func presentTunnelWarningBubble() {
        let detectedAt = tunnelWarningDetectedAt ?? Date()
        tunnelWarningDetectedAt = detectedAt
        let item = StatusBubbleItem(
            id: Self.tunnelWarningBubbleID,
            text: String(localized: "Tunnel is down, take a look!"),
            lastEventAt: detectedAt,
            kind: .warning,
            isDismissible: true,
            animatesEllipsis: false
        )
        if tunnelWarningBubble != item {
            tunnelWarningBubble = item
            refreshPresentedInterface()
        }
    }

    private func clearTunnelWarningBubble(resetDetectionClock: Bool = false) {
        if resetDetectionClock {
            tunnelWarningDetectedAt = nil
        }
        guard tunnelWarningBubble != nil else { return }
        tunnelWarningBubble = nil
        refreshPresentedInterface()
    }

    private static func probePublicWebhookURL() async -> TunnelHealthStatus {
        guard let url = AppSettings.shared.resolvedPublicWebhookURL else {
            return .skipped
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = tunnelProbeTimeout
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            // Origin reached (our listener answers 405 to GET). Gateway/tunnel failures are 5xx.
            if code >= 500 || code < 0 {
                return .down
            }
            return .ok
        } catch {
            return .down
        }
    }

    func ingestWebhook(_ delivery: WebhookDelivery) {
        let trimmedSummary = delivery.summary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedStatus = delivery.status?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let summaryText =
            if let trimmedSummary, !trimmedSummary.isEmpty {
                trimmedSummary
            } else {
                delivery.displayText
            }
        let dismissMode = AppSettings.shared.webhookDismissMode
        let item = StatusBubbleItem(
            id: "webhook:\(delivery.id)",
            text: summaryText,
            lastEventAt: delivery.receivedAt,
            kind: .webhook,
            isDismissible: dismissMode == .onClick,
            animatesEllipsis: false,
            agentName: delivery.source,
            statusLabel: (trimmedStatus?.isEmpty == false) ? trimmedStatus : nil
        )
        webhookBubbles.removeAll { $0.id == item.id }
        webhookBubbles.append(item)
        if !delivery.skipReceiveLog {
            recordReceive(delivery)
        }
        refreshPresentedInterface()
        switch dismissMode {
        case .onClick:
            cancelWebhookExpiry(for: item.id)
        case .afterSeconds:
            scheduleWebhookExpiry(
                for: item.id,
                seconds: AppSettings.shared.webhookAutoDismissSeconds
            )
        }
    }

    /// Local test / DEBUG helper: format raw body the same way as HTTP ingest.
    /// Skips Receive Log — Development probes must not pollute real inbound history.
    func ingestWebhookBody(_ body: Data, id: String = UUID().uuidString) {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.debugIngestWebhookBody(body))
            return
        }
        let parsed = WebhookMessageFormatter.parse(from: body)
        ingestWebhook(
            WebhookDelivery(
                id: id,
                source: parsed.source,
                status: parsed.status,
                summary: parsed.summary,
                displayText: parsed.displayText,
                receivedAt: Date(),
                skipReceiveLog: true
            )
        )
    }

    func toggleHookInspect(id: String) {
        guard bubbleItems.contains(where: {
            $0.id == id && $0.kind == .agent && $0.hookJSON != nil
        }) else { return }
        let closing = inspectingBubbleID == id
        inspectingBubbleID = closing ? nil : id
        if closing { clearInspectCopied() }
        // Closing: the card animates back to its status height; keep the panel
        // tall until that finishes so the shrinking card isn't clipped.
        refreshPresentedInterface(deferShrink: closing)
    }

    func toggleCollapseDetails(for agent: AgentKind) {
        let closing = expandedCollapseAgent == agent
        expandedCollapseAgent = closing ? nil : agent
        refreshPresentedInterface(deferShrink: closing)
    }

    func closeCollapseDetails() {
        guard expandedCollapseAgent != nil else { return }
        expandedCollapseAgent = nil
        refreshPresentedInterface(deferShrink: true)
    }

    func noteInspectCopied(id: String) {
        inspectJustCopiedID = id
        inspectCopiedResetTask?.cancel()
        inspectCopiedResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            if inspectJustCopiedID == id {
                inspectJustCopiedID = nil
            }
            inspectCopiedResetTask = nil
        }
    }

    private func clearInspectCopied() {
        inspectCopiedResetTask?.cancel()
        inspectCopiedResetTask = nil
        inspectJustCopiedID = nil
    }

    /// Drops a local agent session (stale hook state). Inspect card goes with it.
    func dismissAgentBubble(id: String) {
        let sessionID = id
        #if DEBUG
        if debugBubbleItems.contains(where: { $0.id == sessionID }) {
            if inspectingBubbleID == sessionID {
                inspectingBubbleID = nil
            }
            clearInspectCopied()
            if sessionID == Self.debugPlanProgressID {
                cancelDebugPlanProgress()
            }
            debugBubbleItems.removeAll { $0.id == sessionID }
            refreshPresentedInterface()
            return
        }
        #endif
        for key in world.sessions.keys {
            let itemID = "\(key.agent.rawValue):\(key.conversationID)"
            guard itemID == sessionID else { continue }
            if inspectingBubbleID == itemID {
                inspectingBubbleID = nil
            }
            clearInspectCopied()
            sessionDisplayMeta.removeValue(forKey: key)
            sessionHookEvents.removeValue(forKey: key)
            apply(.agent(session: key, transition: .removeSession, at: Date()))
            return
        }
    }

    /// Clears a dismissible bubble on user click (webhook, tunnel warning, or `.failed` agent status).
    func dismissBubble(id: String) {
        if tunnelWarningBubble?.id == id {
            // User dismissed — keep detection clock so a later re-show stays stable
            // until the tunnel actually recovers.
            consecutiveTunnelOKCount = 0
            clearTunnelWarningBubble(resetDetectionClock: false)
            return
        }
        if webhookBubbles.contains(where: { $0.id == id && $0.isDismissible }) {
            removeWebhookBubble(id: id)
            return
        }
        for (key, snapshot) in world.sessions {
            guard snapshot.activity == .failed else { continue }
            let itemID = "\(key.agent.rawValue):\(key.conversationID)"
            guard itemID == id else { continue }
            apply(.agent(session: key, transition: .apply(.idle), at: Date()))
            return
        }
    }

    #if DEBUG
    /// Stacks the tunnel Warning bubble for Bubble Preview (no probe).
    func showDebugTunnelWarningBubble() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.debugShowTunnelWarningBubble)
            return
        }
        cancelDeferredTunnelWarning()
        let detectedAt = tunnelWarningDetectedAt ?? Date()
        tunnelWarningDetectedAt = detectedAt
        tunnelWarningBubble = StatusBubbleItem(
            id: Self.tunnelWarningBubbleID,
            text: String(localized: "Tunnel is down, take a look!"),
            lastEventAt: detectedAt,
            kind: .warning,
            isDismissible: true,
            animatesEllipsis: false
        )
        tunnelHealthStatus = .down
        refreshPresentedInterface()
    }
    #endif

    func clearReceiveLog() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.clearReceiveLog)
            return
        }
        receiveLogEntries = []
        receiveLogTotalCount = 0
        lastErrorMessage = nil
        receiveLogQueue.async {
            do {
                try ReceiveLogStore.clear()
            } catch {
                Task { @MainActor in
                    AiboRuntime.shared.lastErrorMessage = String(localized: "Failed to clear received log")
                }
            }
        }
    }

    func exportReceiveLog() -> Data? {
        do {
            return try receiveLogQueue.sync {
                try ReceiveLogStore.exportJSON()
            }
        } catch {
            lastErrorMessage = String(localized: "Failed to export received log")
            return nil
        }
    }

    private func recordReceive(_ delivery: WebhookDelivery) {
        let entry = ReceiveLogEntry(
            receivedAt: delivery.receivedAt,
            source: delivery.source,
            message: delivery.displayText,
            deliveryID: delivery.id
        )
        receiveLogEntries.insert(entry, at: 0)
        if receiveLogEntries.count > ReceiveLogStore.uiDisplayLimit {
            receiveLogEntries = Array(receiveLogEntries.prefix(ReceiveLogStore.uiDisplayLimit))
        }
        let nextCount = receiveLogTotalCount + 1
        if nextCount - ReceiveLogStore.diskMaxEntries > 0,
           (nextCount - ReceiveLogStore.diskMaxEntries).isMultiple(of: 100)
        {
            receiveLogTotalCount = ReceiveLogStore.diskMaxEntries
        } else {
            receiveLogTotalCount = nextCount
        }
        receiveLogQueue.async {
            do {
                try ReceiveLogStore.append(entry, knownLineCount: nextCount)
            } catch {
                Task { @MainActor in
                    AiboRuntime.shared.lastErrorMessage = String(localized: "Failed to write received log")
                }
            }
        }
    }

    private func reloadReceiveLog() {
        receiveLogQueue.async {
            let loaded = (try? ReceiveLogStore.loadWithCount(limit: ReceiveLogStore.uiDisplayLimit))
                ?? (entries: [], totalCount: 0)
            Task { @MainActor in
                let runtime = AiboRuntime.shared
                if runtime.receiveLogEntries.isEmpty {
                    runtime.receiveLogEntries = loaded.entries
                    runtime.receiveLogTotalCount = loaded.totalCount
                }
            }
        }
    }

    func installCursorHooks() {
        do {
            let command = try Self.hookCommandPath()
            try CursorHooksFile.install(command: command)
            cursorHooksInstalled = true
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to install Grok Build hooks")
        }
    }

    func uninstallCursorHooks() {
        do {
            try CursorHooksFile.uninstall()
            cursorHooksInstalled = false
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to uninstall Grok Build hooks")
        }
    }

    func installCodexHooks() {
        do {
            let command = try Self.hookCommandPath()
            try CodexHooksFile.install(command: command)
            codexHooksInstalled = true
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to install Codex hooks")
        }
    }

    func uninstallCodexHooks() {
        do {
            try CodexHooksFile.uninstall()
            codexHooksInstalled = false
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to uninstall Codex hooks")
        }
    }

    func installDeepSeekPlugin() {
        do {
            let source = try Self.bundledDeepSeekPluginDirectory()
            try DshAiboPluginFile.install(sourceDirectory: source)
            deepseekPluginInstalled = true
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to install DeepSeek plugin")
        }
    }

    func uninstallDeepSeekPlugin() {
        do {
            try DshAiboPluginFile.uninstall()
            deepseekPluginInstalled = false
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to uninstall DeepSeek plugin")
        }
    }

    func installAntigravityHooks() {
        do {
            let command = try Self.hookCommandPath()
            try AntigravityHooksFile.install(binaryPath: command)
            antigravityHooksInstalled = true
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to install Antigravity hooks")
        }
    }

    func uninstallAntigravityHooks() {
        do {
            try AntigravityHooksFile.uninstall()
            antigravityHooksInstalled = false
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = String(localized: "Failed to uninstall Antigravity hooks")
        }
    }

    func isHookInstalled(for agent: AgentKind) -> Bool {
        switch agent {
        case .cursor: cursorHooksInstalled
        case .codex: codexHooksInstalled
        case .deepseek: deepseekPluginInstalled
        case .antigravity: antigravityHooksInstalled
        }
    }

    func isHostAppInstalled(for agent: AgentKind) -> Bool {
        switch agent {
        case .cursor: cursorHostAppInstalled
        case .codex: codexHostAppInstalled
        case .deepseek: true
        case .antigravity: antigravityHostAppInstalled
        }
    }

    /// Re-reads hook files. Cleanup can delete aibo's entries without going
    /// through `uninstallHooks(for:)`, and this flag would otherwise stay stale.
    func refreshHookInstallation() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.refreshHookInstallation)
            return
        }
        cursorHooksInstalled = (try? CursorHooksFile.isInstalled()) ?? false
        codexHooksInstalled = (try? CodexHooksFile.isInstalled()) ?? false
        deepseekPluginInstalled = (try? DshAiboPluginFile.isInstalled()) ?? false
        antigravityHooksInstalled = (try? AntigravityHooksFile.isInstalled()) ?? false
    }

    func refreshHostAppPresence() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.refreshHostAppPresence)
            return
        }
        cursorHostAppInstalled = SourceAppActivator.isHostAppInstalled(.cursor)
        codexHostAppInstalled = SourceAppActivator.isHostAppInstalled(.codex)
        antigravityHostAppInstalled = SourceAppActivator.isHostAppInstalled(.antigravity)
    }

    func installHooks(for agent: AgentKind) {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.installHooks(agent))
            return
        }
        guard isHostAppInstalled(for: agent) else { return }
        switch agent {
        case .cursor: installCursorHooks()
        case .codex: installCodexHooks()
        case .deepseek: installDeepSeekPlugin()
        case .antigravity: installAntigravityHooks()
        }
    }

    func uninstallHooks(for agent: AgentKind) {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.uninstallHooks(agent))
            return
        }
        switch agent {
        case .cursor: uninstallCursorHooks()
        case .codex: uninstallCodexHooks()
        case .deepseek: uninstallDeepSeekPlugin()
        case .antigravity: uninstallAntigravityHooks()
        }
    }

    #if DEBUG
    /// Adds an arbitrary bubble for local UI testing.
    ///
    /// - Parameter stack: When true, appends; when false, replaces any existing debug bubbles.
    /// - Parameter isAwaitingApproval: Renders the approval CTA row (arrow + localized prompt).
    /// - Parameter showsPlanProgress: Animates a 3-step checklist from `1/3` through a full `3/3`.
    /// - Parameter planProgressIntervalSeconds: Delay between steps (default 5; clamped 1...60).
    func showDebugBubble(
        text: String,
        agentName: String = "Cursor",
        projectName: String? = nil,
        modelName: String? = nil,
        showCursorIcon: Bool = true,
        isSubagent: Bool = false,
        stack: Bool = false,
        isAwaitingApproval: Bool = false,
        showsPlanProgress: Bool = false,
        planProgressIntervalSeconds: Int = 5
    ) {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.debugShowBubble(
                SettingsDebugBubblePayload(
                    text: text,
                    agentName: agentName,
                    projectName: projectName,
                    modelName: modelName,
                    showCursorIcon: showCursorIcon,
                    isSubagent: isSubagent,
                    stack: stack,
                    isAwaitingApproval: isAwaitingApproval,
                    showsPlanProgress: showsPlanProgress,
                    planProgressIntervalSeconds: planProgressIntervalSeconds
                )
            ))
            return
        }
        let trimmedAgent = agentName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayAgent = isSubagent
            ? "Subagent"
            : (trimmedAgent.isEmpty ? "Debug" : trimmedAgent)
        let agentKind = Self.debugAgentKind(from: trimmedAgent)
        let trimmedText: String
        if isAwaitingApproval {
            trimmedText = StatusCopy.stuckPhrase
        } else {
            trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else { return }
        }
        let trimmedProject = projectName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = modelName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let usesAgentCapsule = isAwaitingApproval || showsPlanProgress
        let shouldAnimatePlan = showsPlanProgress && !isSubagent
        let planProgress: AgentPlanProgress? = shouldAnimatePlan
            ? Self.debugPlanProgressSteps[0]
            : nil
        let iconAssetName: String? = {
            if usesAgentCapsule {
                return Self.iconAssetName(for: agentKind)
            }
            return showCursorIcon ? "cursor" : nil
        }()
        if !stack {
            cancelDebugPlanProgress()
            debugBubbleItems = []
        } else if shouldAnimatePlan {
            cancelDebugPlanProgress()
            debugBubbleItems.removeAll { $0.id == Self.debugPlanProgressID }
        }
        let itemID = shouldAnimatePlan ? Self.debugPlanProgressID : "debug-\(UUID().uuidString)"
        let item = StatusBubbleItem(
            id: itemID,
            text: trimmedText,
            lastEventAt: Date.distantFuture.addingTimeInterval(TimeInterval(debugBubbleItems.count)),
            animatesEllipsis: !isAwaitingApproval,
            isAwaitingApproval: isAwaitingApproval,
            agentName: displayAgent,
            iconAssetName: iconAssetName,
            projectName: (trimmedProject?.isEmpty == false) ? trimmedProject : nil,
            modelName: (trimmedModel?.isEmpty == false) ? trimmedModel : nil,
            isSubagent: isSubagent && !isAwaitingApproval,
            agent: agentKind,
            allowsSourceAppActivation: usesAgentCapsule,
            planProgress: planProgress,
            forcesPlanProgressShader: shouldAnimatePlan,
            hookJSON: Self.debugHookJSON(
                agent: agentKind,
                conversationID: itemID,
                projectName: trimmedProject,
                modelName: trimmedModel,
                isSubagent: isSubagent && !isAwaitingApproval,
                isAwaitingApproval: isAwaitingApproval,
                showsPlanProgress: shouldAnimatePlan
            )
        )
        debugBubbleItems.append(item)
        refreshPresentedInterface()
        if shouldAnimatePlan {
            startDebugPlanProgress(intervalSeconds: planProgressIntervalSeconds)
        }
    }

    func clearDebugBubble() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.debugClearBubble)
            return
        }
        cancelDebugPlanProgress()
        if let inspecting = inspectingBubbleID,
           debugBubbleItems.contains(where: { $0.id == inspecting })
        {
            inspectingBubbleID = nil
        }
        debugBubbleItems = []
        cancelDeferredTunnelWarning()
        clearTunnelWarningBubble(resetDetectionClock: true)
        refreshPresentedInterface()
    }

    private static let debugPlanProgressID = "debug-plan-progress"

    /// Realistic `update_plan` walk: step 1 in progress → … → last step in progress → all completed.
    private static let debugPlanProgressSteps: [AgentPlanProgress] = [
        AgentPlanProgress(current: 1, total: 3, completed: 0),
        AgentPlanProgress(current: 2, total: 3, completed: 1),
        AgentPlanProgress(current: 3, total: 3, completed: 2),
        AgentPlanProgress(current: 3, total: 3, completed: 3),
    ]

    private func startDebugPlanProgress(intervalSeconds: Int) {
        let interval = min(60, max(1, intervalSeconds))
        let steps = Self.debugPlanProgressSteps
        debugPlanProgressTask = Task { [weak self] in
            for index in 1..<steps.count {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { return }
                self?.applyDebugPlanProgress(steps[index])
            }
            self?.debugPlanProgressTask = nil
        }
    }

    private func applyDebugPlanProgress(_ progress: AgentPlanProgress) {
        guard let index = debugBubbleItems.firstIndex(where: { $0.id == Self.debugPlanProgressID })
        else {
            cancelDebugPlanProgress()
            return
        }
        debugBubbleItems[index].planProgress = progress
        refreshPresentedInterface()
    }

    private func cancelDebugPlanProgress() {
        debugPlanProgressTask?.cancel()
        debugPlanProgressTask = nil
    }

    /// Compact sample stdin so Bubble Preview can exercise the inspect card.
    private static func debugHookJSON(
        agent: AgentKind,
        conversationID: String,
        projectName: String?,
        modelName: String?,
        isSubagent: Bool,
        isAwaitingApproval: Bool,
        showsPlanProgress: Bool
    ) -> String {
        var payload: [String: Any] = [:]
        let projectPath = projectName.flatMap { name -> String? in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : "/tmp/\(trimmed)"
        }
        let model = modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasModel = model?.isEmpty == false

        if showsPlanProgress {
            payload["session_id"] = conversationID
            payload["hook_event_name"] = "PreToolUse"
            payload["tool_name"] = "update_plan"
            payload["tool_input"] = [
                "explanation": "preview checklist",
                "plan": [
                    ["step": "Parse hooks", "status": "pending"],
                    ["step": "Log todos", "status": "in_progress"],
                    ["step": "Show bubble", "status": "pending"],
                ],
            ]
            if let projectPath { payload["cwd"] = projectPath }
            if hasModel { payload["model"] = model }
            return encodeDebugHookJSON(payload, conversationID: conversationID)
        }

        switch agent {
        case .cursor:
            payload["conversation_id"] = conversationID
            if isSubagent {
                payload["hook_event_name"] = "subagentStart"
                payload["subagent_id"] = conversationID
                payload["parent_conversation_id"] = "debug-parent"
                payload["task"] = "Preview subagent"
                if hasModel { payload["subagent_model"] = model }
            } else if isAwaitingApproval {
                payload["hook_event_name"] = "preToolUse"
                payload["tool_name"] = "Shell"
            } else {
                payload["hook_event_name"] = "beforeSubmitPrompt"
            }
            if let projectPath { payload["workspace_roots"] = [projectPath] }
            if hasModel, !isSubagent { payload["model"] = model }
        case .codex, .deepseek:
            payload["session_id"] = conversationID
            if agent == .deepseek {
                payload["aibo_agent"] = "deepseek"
            }
            if isAwaitingApproval {
                payload["hook_event_name"] = "PermissionRequest"
                payload["tool_name"] = "Bash"
            } else if isSubagent {
                payload["hook_event_name"] = "SubagentStart"
            } else {
                payload["hook_event_name"] = "UserPromptSubmit"
                payload["prompt"] = "Preview prompt"
            }
            if let projectPath { payload["cwd"] = projectPath }
            if hasModel { payload["model"] = model }
        case .antigravity:
            payload["aibo_agent"] = "antigravity"
            payload["conversationId"] = conversationID
            payload["hook_event_name"] = "PreInvocation"
            if let projectPath { payload["workspacePaths"] = [projectPath] }
            if hasModel { payload["modelName"] = model }
        }
        return encodeDebugHookJSON(payload, conversationID: conversationID)
    }

    private static func encodeDebugHookJSON(
        _ payload: [String: Any],
        conversationID: String
    ) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8)
        else {
            return #"{"hook_event_name":"debugPreview","conversation_id":"\#(conversationID)"}"#
        }
        return text
    }

    private static func debugAgentKind(from agentName: String) -> AgentKind {
        let lowered = agentName.lowercased()
        if lowered.contains("antigravity") { return .antigravity }
        if lowered.contains("deepseek") { return .deepseek }
        if lowered.contains("codex") { return .codex }
        return .cursor
    }

    /// Posts a signed webhook to the local listener (requires webhook enabled).
    func postTestWebhook(body: Data) async -> String? {
        if AppProcessRole.isSettings {
            if case .testWebhookResult(let error) = await SettingsProcessClient.shared.request(
                .postTestWebhook(body: body)
            ) {
                return error
            }
            return String(localized: "Webhook test request failed")
        }
        guard AppSettings.shared.webhookEnabled else {
            return String(localized: "Enable the webhook listener in Webhook settings first.")
        }
        let secret = AppSettings.shared.webhookSecret
        let urlString = AppSettings.shared.webhookURLString
        guard let url = URL(string: urlString) else {
            return String(localized: "Invalid webhook URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(WebhookSignature.sign(body: body, secret: secret), forHTTPHeaderField: "X-Webhook-Signature")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Webhook-ID")
        request.setValue("1", forHTTPHeaderField: WebhookRequestHandler.testHeaderName)
        request.httpBody = body

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            if (200..<300).contains(code) { return nil }
            return String(localized: "Webhook test failed (\(code))")
        } catch {
            return String(localized: "Webhook test request failed")
        }
    }

    #endif

    func setIngestLoggingEnabled(_ enabled: Bool) {
        if AppProcessRole.isSettings {
            ingestLoggingEnabled = enabled
            SettingsProcessClient.shared.sendCommand(.setIngestLoggingEnabled(enabled))
            return
        }
        guard ingestLoggingEnabled != enabled else { return }
        ingestLoggingEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.ingestLoggingDefaultsKey)
    }

    func clearIngestLog() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.clearIngestLog)
            return
        }
        ingestLogEntryCount = 0
        lastErrorMessage = nil
        ingestLogQueue.async {
            do {
                try IngestLogStore.clear()
            } catch {
                Task { @MainActor in
                    AiboRuntime.shared.lastErrorMessage = String(localized: "Failed to clear ingest log")
                }
            }
        }
    }

    /// Raw JSONL for pasting into a bug report.
    func copyIngestLogJSONL() -> String? {
        do {
            let data = try ingestLogQueue.sync {
                try IngestLogStore.exportJSONL()
            }
            guard !data.isEmpty else { return "" }
            return String(data: data, encoding: .utf8)
        } catch {
            lastErrorMessage = String(localized: "Failed to read ingest log")
            return nil
        }
    }

    func refreshIngestLogCount() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.refreshIngestLogCount)
            return
        }
        ingestLogQueue.async {
            let count = (try? IngestLogStore.count()) ?? 0
            Task { @MainActor in
                AiboRuntime.shared.ingestLogEntryCount = count
            }
        }
    }

    /// Copies the live hook log aside so an export does not race an append. `nil` when no log has been written.
    func copyIngestLogForBackup() throws -> URL? {
        try ingestLogQueue.sync {
            let source = AiboPaths.ingestLogURL
            guard FileManager.default.fileExists(atPath: source.path) else { return nil }
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("aibo-hook-log-\(UUID().uuidString).jsonl")
            do {
                try FileManager.default.copyItem(at: source, to: destination)
            } catch {
                throw AiboBackupError.ioFailed
            }
            return destination
        }
    }

    /// Replaces the hook log on this Mac. Runs on the log queue so an append cannot land on the old file.
    func importIngestLog(from source: URL) throws {
        try ingestLogQueue.sync {
            try AiboBackupArchive.replaceRegularFile(at: AiboPaths.ingestLogURL, with: source)
        }
        refreshIngestLogCount()
    }

    private func recordIngestDrain(count: Int) {
        guard ingestLoggingEnabled else { return }
        appendIngestLog(
            IngestLogEntry(
                kind: "drain",
                outcome: "summary",
                detail: "count=\(count)",
                activeSessionCount: activeSessionCount()
            )
        )
    }

    private func recordIngestEvent(
        at date: Date,
        source: HookIngestSource,
        queuedAt: Date?,
        eventName: String?,
        activity: String?,
        outcome: String,
        detail: String?,
        parsed: ParsedHookLine?
    ) {
        guard ingestLoggingEnabled else { return }
        appendIngestLog(
            IngestLogEntry(
                at: date,
                kind: "event",
                source: source.rawValue,
                queuedAt: queuedAt,
                eventName: eventName,
                agent: parsed?.session.agent.rawValue,
                conversationID: parsed?.session.conversationID,
                projectName: parsed?.projectName,
                modelName: parsed?.modelName,
                isSubagent: parsed?.isSubagent,
                activity: activity,
                outcome: outcome,
                detail: detail,
                activeSessionCount: activeSessionCount()
            )
        )
    }

    private func appendIngestLog(_ entry: IngestLogEntry) {
        let nextCount = ingestLogEntryCount + 1
        if nextCount - IngestLogStore.diskMaxEntries > 0,
           (nextCount - IngestLogStore.diskMaxEntries).isMultiple(of: 100)
        {
            ingestLogEntryCount = IngestLogStore.diskMaxEntries
        } else {
            ingestLogEntryCount = nextCount
        }
        // File IO stays off the main actor. A hook burst used to rewrite this
        // log on the UI thread and pin a core for the whole burst.
        ingestLogQueue.async {
            try? IngestLogStore.append(entry, knownLineCount: nextCount)
        }
    }

    private func activeSessionCount() -> Int {
        world.sessions.values.reduce(0) { partial, snapshot in
            partial + (snapshot.activity == .idle ? 0 : 1)
        }
    }

    private static func activityLabel(for transition: StateTransition) -> String {
        switch transition {
        case .removeSession:
            return "removeSession"
        case let .apply(activity):
            switch activity {
            case .idle: return "idle"
            case .registered: return "registered"
            case .thinking: return "thinking"
            case let .usingTool(name): return "usingTool:\(name)"
            case .responding: return "responding"
            case .waiting: return "waiting"
            case .done: return "done"
            case .interrupted: return "interrupted"
            case .failed: return "failed"
            }
        }
    }

    private static func rawHookEventName(from jsonLine: String) -> String? {
        guard let data = jsonLine.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let name = object["hook_event_name"] as? String, !name.isEmpty { return name }
        if let name = object["hookEventName"] as? String, !name.isEmpty { return name }
        return nil
    }

    /// Socket lines share one drain. `schedulesFollowUp` is for the startup
    /// queue, which is already a single pass.
    @discardableResult
    private func handle(
        jsonLine: String,
        at date: Date,
        source: HookIngestSource,
        queuedAt: Date?,
        schedulesFollowUp: Bool = true
    ) -> Bool {
        do {
            guard let parsed = try HookLineParser.parse(jsonLine: jsonLine) else {
                recordIngestEvent(
                    at: date,
                    source: source,
                    queuedAt: queuedAt,
                    eventName: Self.rawHookEventName(from: jsonLine),
                    activity: nil,
                    outcome: "ignored",
                    detail: "unparsed",
                    parsed: nil
                )
                return false
            }
            return commit(
                parsed: parsed,
                jsonLine: jsonLine,
                at: date,
                source: source,
                queuedAt: queuedAt,
                schedulesFollowUp: schedulesFollowUp
            )
        } catch {
            // Malformed hook payloads are ignored; agents are fail-open and so are we.
            recordIngestEvent(
                at: date,
                source: source,
                queuedAt: queuedAt,
                eventName: Self.rawHookEventName(from: jsonLine),
                activity: nil,
                outcome: "malformed",
                detail: String(describing: error),
                parsed: nil
            )
            return false
        }
    }

    /// Applies an already-parsed line. Returns whether bubbles or the pet sprite
    /// need a refresh. Repeated same-face hooks only move the session clock.
    @discardableResult
    private func commit(
        parsed: ParsedHookLine,
        jsonLine: String,
        at date: Date,
        source: HookIngestSource,
        queuedAt: Date?,
        schedulesFollowUp: Bool
    ) -> Bool {
        let presentationChanged = !keepsPresentedFace(parsed)
        if presentationChanged {
            #if DEBUG
            cancelDebugPlanProgress()
            debugBubbleItems = []
            #endif
            mergeDisplayMeta(
                for: parsed.session,
                projectName: parsed.projectName,
                modelName: parsed.modelName,
                isSubagent: parsed.isSubagent,
                prefersPlanningCopy: parsed.prefersPlanningCopy,
                planProgress: parsed.planProgress,
                waitingToolName: parsed.waitingToolName,
                lastHookJSON: jsonLine
            )
            if case .removeSession = parsed.transition {
                sessionDisplayMeta.removeValue(forKey: parsed.session)
                sessionHookEvents.removeValue(forKey: parsed.session)
            } else if case .apply = parsed.transition {
                sessionHookEvents[parsed.session] = parsed.eventName
            }
            if schedulesFollowUp {
                apply(
                    .agent(session: parsed.session, transition: parsed.transition, at: date),
                    coalescesPresentation: true
                )
            } else {
                world = AiboStateMachine.reduce(
                    world,
                    event: .agent(session: parsed.session, transition: parsed.transition, at: date)
                )
            }
        } else if case let .apply(activity) = parsed.transition {
            let idleAt = AiboStateMachine.idleFallbackDelay(for: activity).map {
                date.addingTimeInterval($0)
            }
            world.sessions[parsed.session] = SessionSnapshot(
                activity: activity,
                lastEventAt: date,
                idleAt: idleAt
            )
            if var meta = sessionDisplayMeta[parsed.session] {
                meta.lastHookJSON = jsonLine
                sessionDisplayMeta[parsed.session] = meta
            }
        }
        recordIngestEvent(
            at: date,
            source: source,
            queuedAt: queuedAt,
            eventName: parsed.eventName,
            activity: Self.activityLabel(for: parsed.transition),
            outcome: "applied",
            detail: parsed.ingestDetail,
            parsed: parsed
        )
        if schedulesFollowUp {
            scheduleWatchdog()
            if case let .apply(activity) = parsed.transition,
               AiboStateMachine.schedulesIdleFallback(activity)
            {
                scheduleIdleDeadline()
            }
        }
        return presentationChanged
    }

    /// True when this hook would not change bubble copy, order inputs that are
    /// visible, or the pet sprite. The session clock still moves.
    private func keepsPresentedFace(_ parsed: ParsedHookLine) -> Bool {
        guard case let .apply(activity) = parsed.transition else { return false }
        guard let snapshot = world.sessions[parsed.session], snapshot.activity == activity else {
            return false
        }
        guard sessionHookEvents[parsed.session] == parsed.eventName else { return false }
        let itemID = "\(parsed.session.agent.rawValue):\(parsed.session.conversationID)"
        if inspectingBubbleID == itemID { return false }
        // Stall / approval CTA is derived from silence. A new hook must redraw
        // that bubble back to the live status instead of leaving “got stuck?”.
        if bubbleItems.contains(where: { item in
            if item.id == itemID && item.isAwaitingApproval { return true }
            return item.collapseItems.contains(where: {
                $0.id == itemID && $0.isAwaitingApproval
            })
        }) {
            return false
        }
        let meta = sessionDisplayMeta[parsed.session]
        if let projectName = parsed.projectName, projectName != meta?.projectName { return false }
        if let modelName = parsed.modelName, modelName != meta?.modelName { return false }
        if parsed.isSubagent, meta?.isSubagent != true { return false }
        if parsed.prefersPlanningCopy != (meta?.prefersPlanningCopy ?? false) { return false }
        if let planProgress = parsed.planProgress, planProgress != meta?.planProgress { return false }
        if parsed.waitingToolName != meta?.waitingToolName { return false }
        return true
    }

    private func enqueueLiveHookLine(_ line: String) {
        liveHookLines.append(line)
        guard liveHookDrainTask == nil else { return }
        liveHookDrainTask = Task { @MainActor [weak self] in
            await Task.yield()
            await self?.drainLiveHookLines()
        }
    }

    private func drainLiveHookLines() async {
        var needsPresentation = false
        var didApply = false
        while true {
            let lines = liveHookLines.takeAll()
            if lines.isEmpty { break }
            didApply = true
            let parsed = await Self.parseHookLines(lines)
            guard !Task.isCancelled else {
                liveHookDrainTask = nil
                return
            }
            let now = Date()
            for item in parsed {
                switch item {
                case let .parsed(line, parsedLine):
                    if commit(
                        parsed: parsedLine,
                        jsonLine: line,
                        at: now,
                        source: .socket,
                        queuedAt: nil,
                        schedulesFollowUp: false
                    ) {
                        needsPresentation = true
                    }
                case let .ignored(eventName):
                    recordIngestEvent(
                        at: now,
                        source: .socket,
                        queuedAt: nil,
                        eventName: eventName,
                        activity: nil,
                        outcome: "ignored",
                        detail: "unparsed",
                        parsed: nil
                    )
                case let .malformed(message):
                    recordIngestEvent(
                        at: now,
                        source: .socket,
                        queuedAt: nil,
                        eventName: nil,
                        activity: nil,
                        outcome: "malformed",
                        detail: message,
                        parsed: nil
                    )
                }
            }
        }
        liveHookDrainTask = nil
        guard didApply else { return }
        scheduleWatchdog()
        scheduleIdleDeadline()
        syncCursorUsingToolStallTimers()
        syncWaitingApprovalEscalationTimers()
        if needsPresentation {
            refreshPresentedInterface()
        }
    }

    private enum ParsedLiveHook: Sendable {
        case parsed(String, ParsedHookLine)
        case ignored(String?)
        case malformed(String)
    }

    private static func parseHookLines(_ lines: [String]) async -> [ParsedLiveHook] {
        await Task.detached(priority: .userInitiated) {
            lines.map { line in
                do {
                    if let parsed = try HookLineParser.parse(jsonLine: line) {
                        return ParsedLiveHook.parsed(line, parsed)
                    }
                    return ParsedLiveHook.ignored(Self.eventName(in: line))
                } catch {
                    return ParsedLiveHook.malformed(String(describing: error))
                }
            }
        }.value
    }

    private nonisolated static func eventName(in jsonLine: String) -> String? {
        guard let data = jsonLine.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let name = object["hook_event_name"] as? String, !name.isEmpty { return name }
        if let name = object["hookEventName"] as? String, !name.isEmpty { return name }
        return nil
    }

    private func mergeDisplayMeta(
        for session: SessionKey,
        projectName: String?,
        modelName: String?,
        isSubagent: Bool = false,
        prefersPlanningCopy: Bool = false,
        planProgress: AgentPlanProgress? = nil,
        waitingToolName: String? = nil,
        lastHookJSON: String? = nil
    ) {
        var meta = sessionDisplayMeta[session] ?? SessionDisplayMeta()
        if let projectName { meta.projectName = projectName }
        if let modelName { meta.modelName = modelName }
        // Sticky: once marked a subagent, keep the outline capsule for the session.
        if isSubagent { meta.isSubagent = true }
        meta.prefersPlanningCopy = prefersPlanningCopy
        // Sticky: keep the last checklist until a newer `update_plan` replaces it.
        if let planProgress { meta.planProgress = planProgress }
        meta.waitingToolName = waitingToolName
        if let lastHookJSON { meta.lastHookJSON = lastHookJSON }
        sessionDisplayMeta[session] = meta
    }

    private func apply(_ event: AiboEvent, coalescesPresentation: Bool = false) {
        world = AiboStateMachine.reduce(world, event: event)
        syncCursorUsingToolStallTimers()
        syncWaitingApprovalEscalationTimers()
        if coalescesPresentation {
            schedulePresentationRefresh()
        } else {
            refreshPresentedInterface()
        }
    }

    func reloadPresentedBubbles() {
        refreshPresentedInterface()
    }

    /// Hook sprite settings changed outside a hook. Bubbles stay as they are.
    func noteHookSpriteMappingChanged() {
        syncHookPresentation()
    }

    /// One refresh for a burst of hook lines. The next turn sees the latest
    /// state, which is the frame that would have been painted anyway.
    private func schedulePresentationRefresh() {
        guard presentationCoalesceTask == nil else { return }
        presentationCoalesceTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.refreshPresentedInterface()
        }
    }

    private func refreshPresentedInterface(deferShrink: Bool = false) {
        presentationCoalesceTask?.cancel()
        presentationCoalesceTask = nil
        syncHookPresentation()
        if refreshBubbleItems() {
            AiboPanelController.shared.refreshContent(deferShrink: deferShrink)
        }
    }

    private func syncHookPresentation() {
        let next = AiboActionMapping.hookDrivenPresentation(
            sessions: world.sessions,
            spriteFor: { key, snapshot in
                sprite(for: key, snapshot: snapshot)
            }
        )
        if next != hookPresentation {
            hookPresentation = next
        }
    }

    private func refreshBubbleItems() -> Bool {
        if OnboardingController.shared.isActive {
            let items = OnboardingController.shared.currentBubbleItems
            if !items.isEmpty {
                return assignBubbleItems(items)
            }
        }
        let now = Date()
        var items: [StatusBubbleItem] = []
        var staleIdleKeys: [SessionKey] = []
        for (key, snapshot) in world.sessions {
            if snapshot.activity == .idle {
                sessionDisplayMeta.removeValue(forKey: key)
                sessionHookEvents.removeValue(forKey: key)
                staleIdleKeys.append(key)
                continue
            }
            let isEscalatedWaiting = WaitingApprovalEscalationHint.isDue(
                agent: key.agent,
                activity: snapshot.activity,
                lastEventAt: snapshot.lastEventAt,
                now: now
            )
            let isStalledUsingTool = CursorUsingToolStallHint.isDue(
                agent: key.agent,
                activity: snapshot.activity,
                lastEventAt: snapshot.lastEventAt,
                now: now
            )
            let isCodexWaiting = key.agent == .codex && snapshot.activity == .waiting
            let showsAttentionCTA = isEscalatedWaiting || isStalledUsingTool || isCodexWaiting
            let meta = sessionDisplayMeta[key]
            guard let phrase = StatusCopy.statusPhrase(
                for: snapshot.activity,
                waitingToolName: key.agent == .codex ? nil : meta?.waitingToolName
            ) else { continue }
            let text: String
            if isStalledUsingTool {
                text = StatusCopy.stuckPhrase
            } else if isEscalatedWaiting {
                text = StatusCopy.stuckPhrase
            } else if isCodexWaiting {
                text = StatusCopy.requestPermissionPhrase
            } else if snapshot.activity == .thinking, meta?.prefersPlanningCopy == true {
                text = StatusCopy.planningPhrase
            } else {
                text = phrase
            }
            let isSubagent = meta?.isSubagent == true
            items.append(
                StatusBubbleItem(
                    id: "\(key.agent.rawValue):\(key.conversationID)",
                    text: text,
                    lastEventAt: snapshot.lastEventAt,
                    isDismissible: snapshot.activity == .failed,
                    animatesEllipsis: !showsAttentionCTA
                        && !snapshot.activity.waitsForUserReply
                        && Self.animatesEllipsis(for: snapshot.activity),
                    isAwaitingApproval: showsAttentionCTA,
                    agentName: isSubagent ? "Subagent" : StatusCopy.capsuleName(key.agent),
                    iconAssetName: Self.iconAssetName(for: key.agent),
                    projectName: meta?.projectName,
                    modelName: meta?.modelName,
                    isSubagent: isSubagent,
                    agent: key.agent,
                    planProgress: isSubagent ? nil : meta?.planProgress,
                    hookJSON: meta?.lastHookJSON
                )
            )
        }
        if !staleIdleKeys.isEmpty {
            for key in staleIdleKeys {
                world.sessions.removeValue(forKey: key)
            }
        }
        items.append(contentsOf: webhookBubbles)
        if let tunnelWarningBubble {
            items.append(tunnelWarningBubble)
        }
        #if DEBUG
        items.append(contentsOf: debugBubbleItems)
        #endif
        if let inspecting = inspectingBubbleID,
           let index = items.firstIndex(where: {
               $0.id == inspecting && $0.kind == .agent && $0.hookJSON != nil
           })
        {
            items[index].isInspecting = true
        } else {
            inspectingBubbleID = nil
        }
        let sorted = items.sorted { $0.lastEventAt > $1.lastEventAt }
        let presented = applyAgentHookCollapse(to: sorted)
        return assignBubbleItems(presented)
    }

    private func applyAgentHookCollapse(to items: [StatusBubbleItem]) -> [StatusBubbleItem] {
        let isEnabled = AppSettings.shared.collapseAgentHooks
        let entries = items.map { item in
            AgentHookCollapseEntry(
                id: item.id,
                agent: item.kind == .agent ? item.agent : nil,
                lastEventAt: item.lastEventAt,
                isInspecting: item.isInspecting,
                isAwaitingApproval: item.isAwaitingApproval,
                isDismissible: item.isDismissible
            )
        }
        let slots = AgentHookCollapse.group(
            entries,
            isEnabled: isEnabled,
            expandedAgent: nil
        )
        var stillHasExpandedDetails = false
        var output: [StatusBubbleItem] = []
        output.reserveCapacity(slots.count)
        for slot in slots {
            switch slot {
            case let .single(index):
                output.append(items[index])
            case let .collapsed(agent, primaryIndex, memberIndices):
                var primary = items[primaryIndex]
                let foldedMembers = memberIndices.dropFirst().map { items[$0] }
                primary.collapsedCount = foldedMembers.count
                let isExpanded = (expandedCollapseAgent == agent) && !foldedMembers.isEmpty
                primary.isCollapseDetailsExpanded = isExpanded
                primary.collapseItems = isExpanded ? foldedMembers : []
                if isExpanded {
                    stillHasExpandedDetails = true
                }
                output.append(primary)
            case .details:
                break
            }
        }
        if !stillHasExpandedDetails, expandedCollapseAgent != nil {
            expandedCollapseAgent = nil
        }
        return output
    }

    @discardableResult
    private func assignBubbleItems(_ next: [StatusBubbleItem]) -> Bool {
        if next.count == bubbleItems.count,
           zip(next, bubbleItems).allSatisfy({ item, current in
               item.showsSamePresentedFace(as: current)
           })
        {
            return false
        }
        let oldIDs = Set(bubbleItems.map(\.id))
        let newIDs = Set(next.map(\.id))
        guard oldIDs != newIDs else {
            bubbleItems = next
            return true
        }
        // Only animate the assignment for pure removals (Pow poof). Inserts are
        // driven by AnimatedStatusBubble.onAppear — wrapping inserts in
        // withAnimation fights the initial @State and can zero the NSPanel.
        let onlyRemovals = newIDs.isSubset(of: oldIDs)
        if onlyRemovals {
            withAnimation(BubbleMotion.disappear) {
                bubbleItems = next
            }
        } else {
            bubbleItems = next
        }
        return true
    }

    private static func iconAssetName(for agent: AgentKind) -> String? {
        switch agent {
        case .cursor: "cursor"
        case .codex: "codex"
        case .deepseek: "deepseek"
        case .antigravity: "antigravity"
        }
    }

    /// Terminal statuses keep static copy — no loading-dot cycle.
    /// Codex `.waiting` uses the arrow CTA (no ellipsis); DeepSeek keeps
    /// ellipsis until the delayed “got stuck?” CTA.
    private static func animatesEllipsis(for activity: AiboActivityState) -> Bool {
        switch activity {
        case .done, .interrupted: false
        default: true
        }
    }

    private func scheduleWebhookExpiry(for id: String, seconds: Int) {
        cancelWebhookExpiry(for: id)
        let delay = max(1, seconds)
        webhookExpiryTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.removeWebhookBubble(id: id)
            }
        }
    }

    private func cancelWebhookExpiry(for id: String) {
        webhookExpiryTasks[id]?.cancel()
        webhookExpiryTasks[id] = nil
    }

    private func removeWebhookBubble(id: String) {
        cancelWebhookExpiry(for: id)
        let before = webhookBubbles.count
        webhookBubbles.removeAll { $0.id == id }
        guard webhookBubbles.count != before else { return }
        refreshPresentedInterface()
    }

    private func scheduleIdleDeadline() {
        idleTask?.cancel()
        let now = Date()
        guard let nextDeadline = world.sessions.values.compactMap(\.idleAt).min() else { return }
        let delay = max(0, nextDeadline.timeIntervalSince(now))
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.apply(.idleDeadline(at: Date()))
                // Other sessions may still have a later `idleAt` (e.g. responding @ 60s).
                if self.world.sessions.values.contains(where: { $0.idleAt != nil }) {
                    self.scheduleIdleDeadline()
                }
            }
        }
    }

    /// One-shot wake-ups so Cursor `.usingTool` stall CTAs appear without polling.
    private func syncCursorUsingToolStallTimers() {
        let now = Date()
        var active = Set<SessionKey>()
        for (key, snapshot) in world.sessions {
            guard key.agent == .cursor, case .usingTool = snapshot.activity else { continue }
            active.insert(key)
            let fireAt = snapshot.lastEventAt.addingTimeInterval(CursorUsingToolStallHint.delay)
            let delay = fireAt.timeIntervalSince(now)
            cancelCursorUsingToolStallTask(for: key)
            // Already due — `refreshBubbleItems` derives the CTA from `lastEventAt`.
            guard delay > 0 else { continue }
            let expectedLastEventAt = snapshot.lastEventAt
            cursorUsingToolStallTasks[key] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    guard let current = self.world.sessions[key],
                          case .usingTool = current.activity,
                          current.lastEventAt == expectedLastEventAt
                    else { return }
                    self.cursorUsingToolStallTasks[key] = nil
                    self.refreshPresentedInterface()
                }
            }
        }
        for key in cursorUsingToolStallTasks.keys where !active.contains(key) {
            cancelCursorUsingToolStallTask(for: key)
        }
    }

    private func cancelCursorUsingToolStallTask(for key: SessionKey) {
        cursorUsingToolStallTasks[key]?.cancel()
        cursorUsingToolStallTasks[key] = nil
    }

    /// One-shot wake-ups so non-Codex `.waiting` escalates to the approval CTA
    /// without polling. Codex keeps the tool name on the bubble instead.
    private func syncWaitingApprovalEscalationTimers() {
        let now = Date()
        var active = Set<SessionKey>()
        for (key, snapshot) in world.sessions {
            guard snapshot.activity == .waiting else { continue }
            guard key.agent != .codex else { continue }
            active.insert(key)
            let fireAt = snapshot.lastEventAt.addingTimeInterval(WaitingApprovalEscalationHint.delay)
            let delay = fireAt.timeIntervalSince(now)
            cancelWaitingApprovalEscalationTask(for: key)
            guard delay > 0 else { continue }
            let expectedLastEventAt = snapshot.lastEventAt
            waitingApprovalEscalationTasks[key] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    guard let current = self.world.sessions[key],
                          current.activity == .waiting,
                          current.lastEventAt == expectedLastEventAt
                    else { return }
                    self.waitingApprovalEscalationTasks[key] = nil
                    self.refreshPresentedInterface()
                }
            }
        }
        for key in waitingApprovalEscalationTasks.keys where !active.contains(key) {
            cancelWaitingApprovalEscalationTask(for: key)
        }
    }

    private func cancelWaitingApprovalEscalationTask(for key: SessionKey) {
        waitingApprovalEscalationTasks[key]?.cancel()
        waitingApprovalEscalationTasks[key] = nil
    }

    private func scheduleWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = nil
        let timeout = AiboStateMachine.defaultWatchdogTimeout
        let earliestExpiry = world.sessions.values
            .filter { $0.activity != .idle && !$0.activity.waitsForUserReply }
            .map { $0.lastEventAt.addingTimeInterval(timeout) }
            .min()
        guard let earliestExpiry else { return }
        let delay = max(0, earliestExpiry.timeIntervalSinceNow)
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.apply(.watchdog(at: Date(), timeout: timeout))
                self.scheduleWatchdog()
            }
        }
    }

    static func hookCommandPath() throws -> String {
        let candidate = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/aibo-hook", isDirectory: false)
            .path
        guard FileManager.default.isExecutableFile(atPath: candidate) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return candidate
    }

    static func bundledDeepSeekPluginDirectory() throws -> URL {
        if let bundled = DshAiboPluginFile.bundledPluginDirectory(),
           FileManager.default.fileExists(
               atPath: bundled.appendingPathComponent(
                   DeepSeekHarnessPlugin.pluginMainFileName
               ).path
           )
        {
            return bundled
        }
        throw CocoaError(.fileNoSuchFile)
    }
}

/// Socket lines queued until the next main-actor drain. Touched only on the main actor.
private final class HookLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    func takeAll() -> [String] {
        lock.lock()
        let taken = lines
        lines.removeAll(keepingCapacity: true)
        lock.unlock()
        return taken
    }
}
