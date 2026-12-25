import AiboCore
import AiboIngest
import AppKit
import Foundation
import Security
import SwiftUI

enum MusicNotesColorMode: String, CaseIterable, Identifiable, Sendable, Hashable {
    case aiboAccent
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aiboAccent: String(localized: "Aibo Accent Color")
        case .custom: String(localized: "Custom")
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private enum Keys {
        static let themeMode = "settings.themeMode"
        static let languageMode = "settings.languageMode"
        static let bubbleGlassStyle = "settings.bubbleGlassStyle"
        static let bubbleGlassTint = "settings.bubbleGlassTint"
        static let cursorBubbleGlassStyle = "settings.agentBubbleGlassStyle.cursor"
        static let codexBubbleGlassStyle = "settings.agentBubbleGlassStyle.codex"
        static let deepseekBubbleGlassStyle = "settings.agentBubbleGlassStyle.deepseek"
        static let antigravityBubbleGlassStyle = "settings.agentBubbleGlassStyle.antigravity"
        static let cursorBubbleGlassTint = "settings.agentBubbleGlassTint.cursor"
        static let codexBubbleGlassTint = "settings.agentBubbleGlassTint.codex"
        static let deepseekBubbleGlassTint = "settings.agentBubbleGlassTint.deepseek"
        static let antigravityBubbleGlassTint = "settings.agentBubbleGlassTint.antigravity"
        static let cursorCapsuleColor = "settings.agentCapsuleColor.cursor"
        static let codexCapsuleColor = "settings.agentCapsuleColor.codex"
        static let deepseekCapsuleColor = "settings.agentCapsuleColor.deepseek"
        static let antigravityCapsuleColor = "settings.agentCapsuleColor.antigravity"
        static let codexPlanProgressShaderEnabled = "settings.planProgressShaderEnabled.codex"
        static let codexPlanProgressShaderPrimary = "settings.planProgressShaderPrimary.codex"
        static let deepseekPlanProgressShaderEnabled = "settings.planProgressShaderEnabled.deepseek"
        static let deepseekPlanProgressShaderPrimary = "settings.planProgressShaderPrimary.deepseek"
        static let aiboScalePercent = "settings.aiboScalePercent"
        static let restoreLastAiboPosition = "settings.restoreLastAiboPosition"
        static let hideWhenFullscreen = "settings.hideWhenFullscreen"
        static let disableMouseTracking = "settings.disableMouseTracking"
        static let mouseShakeDodgeEnabled = "settings.mouseShakeDodgeEnabled"
        static let aiboPositionXPercent = "settings.aiboPositionXPercent"
        static let aiboPositionYPercent = "settings.aiboPositionYPercent"
        static let aiboPositionScreenUUID = "settings.aiboPositionScreenUUID"
        static let musicNotesEnabled = "settings.musicNotesEnabled"
        static let keystrokeOverlayEnabled = "settings.keystrokeOverlayEnabled"
        static let keystrokeLingerSeconds = "settings.keystrokeLingerSeconds"
        static let keystrokeMaxCount = "settings.keystrokeMaxCount"
        static let collapseAgentHooks = "settings.collapseAgentHooks"
        static let musicNotesColorMode = "settings.musicNotesColorMode"
        static let musicNotesCustomColor = "settings.musicNotesCustomColor"
        static let customMusicNotificationNames = "settings.customMusicNotificationNames"
        static let webhookEnabled = "settings.webhookEnabled"
        static let webhookPort = "settings.webhookPort"
        static let webhookDismissMode = "settings.webhookDismissMode"
        static let webhookAutoDismissSeconds = "settings.webhookAutoDismissSeconds"
        static let publicWebhookURL = "settings.publicWebhookURL"
        static let settingsWindowHeight = "settings.windowHeight"
        static let webhookSecretAccount = "webhook.sharedSecret"
    }

    static let defaultWebhookPort: UInt16 = 8787
    /// Aibo image size as a percentage of the base 96pt sprite. Range 0…300; default 100.
    nonisolated static let defaultAiboScalePercent: Double = 100
    static let aiboScalePercentRange: ClosedRange<Double> = 0...300
    /// Discrete sizes while Pixel Optimization is on (integer-scale display).
    nonisolated static let pixelOptimizationScalePercents: [Double] = [50, 100, 150, 200, 250, 300]
    static let defaultWebhookAutoDismissSeconds = 12
    static let webhookAutoDismissSecondsRange = 1...600
    static let defaultKeystrokeLingerSeconds = 3
    /// `0` keeps the group until the next one replaces it.
    static let keystrokeLingerSecondsRange = 0...60
    static let defaultKeystrokeMaxCount = KeystrokeStripLayout.defaultLimit
    /// `0` means no numeric cap. The strip still stops at 10 rows.
    static let keystrokeMaxCountRange = 0...KeystrokeStripLayout.visualCap
    /// Playground `Color.primary` `#0935E5`.
    static let defaultPlanProgressShaderPrimary = Color(
        .sRGB,
        red: 9 / 255,
        green: 53 / 255,
        blue: 229 / 255
    )

    /// Default Settings content size. The window can shrink to the minimums
    /// and grow up to the screen it is on; the last frame is stored by AppKit autosave.
    static let settingsWindowWidth: CGFloat = 720
    static let defaultSettingsWindowHeight: CGFloat = 720
    /// Sidebar column minimum (160) plus a usable detail column.
    static let settingsWindowMinWidth: CGFloat = 560
    static let settingsWindowMinHeight: CGFloat = 420

    /// Suppresses echo back over IPC while applying a snapshot from the peer process.
    @ObservationIgnored var isApplyingRemoteSync = false

    /// Color scheme: follow system (default), force light, or force dark.
    var themeMode: AppThemeMode {
        didSet {
            guard oldValue != themeMode else { return }
            UserDefaults.standard.set(themeMode.rawValue, forKey: Keys.themeMode)
            Self.applyAppearance(themeMode)
            notifyPanelContentChanged()
        }
    }

    /// UI language: follow system (default), or pin English / Simplified Chinese.
    var languageMode: AppLanguageMode {
        didSet {
            guard oldValue != languageMode else { return }
            UserDefaults.standard.set(languageMode.rawValue, forKey: Keys.languageMode)
            Self.applyLanguage(languageMode)
            guard !isApplyingRemoteSync else { return }
            if AppProcessRole.isSettings {
                SettingsProcessClient.shared.sendCommand(.relaunchMainApp)
            } else {
                Self.relaunchApplication()
            }
        }
    }

    /// When true, the aibo opens at its last screen-relative position. Default on.
    var restoreLastAiboPosition: Bool {
        didSet {
            guard oldValue != restoreLastAiboPosition else { return }
            UserDefaults.standard.set(restoreLastAiboPosition, forKey: Keys.restoreLastAiboPosition)
            notifyPeerPreferencesChanged()
        }
    }

    /// When true, hide the aibo for native fullscreen (Spaces type 4) or
    /// `currentSystemPresentationOptions` containing `.fullScreen`. Default on.
    var hideWhenFullscreen: Bool {
        didSet {
            guard oldValue != hideWhenFullscreen else { return }
            UserDefaults.standard.set(hideWhenFullscreen, forKey: Keys.hideWhenFullscreen)
            if AppProcessRole.isMain {
                AiboPanelController.shared.syncFullscreenPolicy()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// When true, V2 idle pets stay on idle instead of looking at the pointer. Default off.
    var disableMouseTracking: Bool {
        didSet {
            guard oldValue != disableMouseTracking else { return }
            UserDefaults.standard.set(disableMouseTracking, forKey: Keys.disableMouseTracking)
            if AppProcessRole.isMain {
                AiboPanelController.shared.syncLookDirection()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// When true, a rapid left/right pointer shake over Aibo hops it toward
    /// the screen center. Default on.
    var mouseShakeDodgeEnabled: Bool {
        didSet {
            guard oldValue != mouseShakeDodgeEnabled else { return }
            UserDefaults.standard.set(mouseShakeDodgeEnabled, forKey: Keys.mouseShakeDodgeEnabled)
            if AppProcessRole.isMain {
                AiboPanelController.shared.syncMouseShakeDodgeEnabled()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// Pet center X within the screen `visibleFrame`, 0…1. `nil` until the user has moved the aibo.
    private(set) var savedAiboCenterXPercent: Double?
    /// Pet center Y within the screen `visibleFrame`, 0…1. `nil` until the user has moved the aibo.
    private(set) var savedAiboCenterYPercent: Double?
    /// Display the percents belong to. `NSScreen.main` is the focused/menu-bar screen, often the laptop.
    private(set) var savedAiboPositionScreenUUID: String?

    /// Keycaps beside the aibo. While on, status and plugin bubbles stay hidden.
    var keystrokeOverlayEnabled: Bool {
        didSet {
            guard oldValue != keystrokeOverlayEnabled else { return }
            UserDefaults.standard.set(keystrokeOverlayEnabled, forKey: Keys.keystrokeOverlayEnabled)
            if AppProcessRole.isMain {
                KeystrokeMonitor.shared.setEnabled(keystrokeOverlayEnabled, promptForAccessibility: true)
                AiboPanelController.shared.syncKeystrokeGeometry()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// How long a finished key group stays. `0` waits for the next group.
    var keystrokeLingerSeconds: Int {
        didSet {
            let clamped = Self.clampKeystrokeLingerSeconds(keystrokeLingerSeconds)
            if clamped != keystrokeLingerSeconds {
                keystrokeLingerSeconds = clamped
                return
            }
            guard oldValue != keystrokeLingerSeconds else { return }
            UserDefaults.standard.set(keystrokeLingerSeconds, forKey: Keys.keystrokeLingerSeconds)
            if AppProcessRole.isMain {
                KeystrokeMonitor.shared.lingerDurationChanged()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// Most keycaps in one group. `0` keeps every press inside the interval,
    /// still bounded by the 10-row strip.
    var keystrokeMaxCount: Int {
        didSet {
            let clamped = Self.clampKeystrokeMaxCount(keystrokeMaxCount)
            if clamped != keystrokeMaxCount {
                keystrokeMaxCount = clamped
                return
            }
            guard oldValue != keystrokeMaxCount else { return }
            UserDefaults.standard.set(keystrokeMaxCount, forKey: Keys.keystrokeMaxCount)
            if AppProcessRole.isMain {
                KeystrokeMonitor.shared.maxCountChanged()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// When true, multiple active hooks from the same agent collapse into one
    /// bubble with a peeking count layer. Default on.
    var collapseAgentHooks: Bool {
        didSet {
            guard oldValue != collapseAgentHooks else { return }
            UserDefaults.standard.set(collapseAgentHooks, forKey: Keys.collapseAgentHooks)
            if AppProcessRole.isMain {
                AiboRuntime.shared.reloadPresentedBubbles()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// Overlay music-note rise effect while a known player is playing. Default on.
    var musicNotesEnabled: Bool {
        didSet {
            guard oldValue != musicNotesEnabled else { return }
            UserDefaults.standard.set(musicNotesEnabled, forKey: Keys.musicNotesEnabled)
            if AppProcessRole.isMain {
                AiboRuntime.shared.syncMusicPlaybackMonitor()
                AiboPanelController.shared.refreshContent()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// Default `.aiboAccent` — notes follow the selected aibo’s dominant color.
    var musicNotesColorMode: MusicNotesColorMode {
        didSet {
            guard oldValue != musicNotesColorMode else { return }
            UserDefaults.standard.set(musicNotesColorMode.rawValue, forKey: Keys.musicNotesColorMode)
            notifyPanelContentChanged()
        }
    }

    /// Used when `musicNotesColorMode == .custom`.
    var musicNotesCustomColor: Color {
        didSet {
            guard oldValue != musicNotesCustomColor else { return }
            Self.persistColor(musicNotesCustomColor, key: Keys.musicNotesCustomColor)
            notifyPanelContentChanged()
        }
    }

    /// Extra distributed notification names (one per line) beyond built-in Music / Spotify.
    var customMusicNotificationNames: String {
        didSet {
            guard oldValue != customMusicNotificationNames else { return }
            UserDefaults.standard.set(customMusicNotificationNames, forKey: Keys.customMusicNotificationNames)
            if AppProcessRole.isMain {
                MusicPlaybackMonitor.shared.reloadObservers()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// Liquid Glass variant for the status bubble. Default matches prior `.clear` look.
    var bubbleGlassStyle: BubbleGlassStyle {
        didSet {
            guard oldValue != bubbleGlassStyle else { return }
            UserDefaults.standard.set(bubbleGlassStyle.rawValue, forKey: Keys.bubbleGlassStyle)
            notifyPanelContentChanged()
        }
    }

    /// Optional glass tint. `nil` means no tint (system default).
    var bubbleGlassTint: Color? {
        didSet {
            guard oldValue != bubbleGlassTint else { return }
            Self.persistColor(bubbleGlassTint, key: Keys.bubbleGlassTint)
            notifyPanelContentChanged()
        }
    }

    /// Optional Cursor agent-capsule fill. `nil` keeps the default black/white capsule.
    var cursorCapsuleColor: Color? {
        didSet {
            guard oldValue != cursorCapsuleColor else { return }
            Self.persistColor(cursorCapsuleColor, key: Keys.cursorCapsuleColor)
            notifyPanelContentChanged()
        }
    }

    /// Optional Codex agent-capsule fill. `nil` keeps the default black/white capsule.
    var codexCapsuleColor: Color? {
        didSet {
            guard oldValue != codexCapsuleColor else { return }
            Self.persistColor(codexCapsuleColor, key: Keys.codexCapsuleColor)
            notifyPanelContentChanged()
        }
    }

    /// Optional DeepSeek agent-capsule fill. `nil` keeps the default black/white capsule.
    var deepseekCapsuleColor: Color? {
        didSet {
            guard oldValue != deepseekCapsuleColor else { return }
            Self.persistColor(deepseekCapsuleColor, key: Keys.deepseekCapsuleColor)
            notifyPanelContentChanged()
        }
    }

    /// Optional Antigravity agent-capsule fill. `nil` keeps the default black/white capsule.
    var antigravityCapsuleColor: Color? {
        didSet {
            guard oldValue != antigravityCapsuleColor else { return }
            Self.persistColor(antigravityCapsuleColor, key: Keys.antigravityCapsuleColor)
            notifyPanelContentChanged()
        }
    }

    /// Codex plasma fill behind TODO progress. Default on.
    var codexPlanProgressShaderEnabled: Bool {
        didSet {
            guard oldValue != codexPlanProgressShaderEnabled else { return }
            UserDefaults.standard.set(
                codexPlanProgressShaderEnabled,
                forKey: Keys.codexPlanProgressShaderEnabled
            )
            notifyPanelContentChanged()
        }
    }

    /// Custom Codex shader primary, or `nil` for `defaultPlanProgressShaderPrimary`.
    var codexPlanProgressShaderPrimary: Color? {
        didSet {
            guard oldValue != codexPlanProgressShaderPrimary else { return }
            Self.persistColor(
                codexPlanProgressShaderPrimary,
                key: Keys.codexPlanProgressShaderPrimary
            )
            notifyPanelContentChanged()
        }
    }

    /// DeepSeek plasma fill behind to-do progress. Default on, matching Codex.
    var deepseekPlanProgressShaderEnabled: Bool {
        didSet {
            guard oldValue != deepseekPlanProgressShaderEnabled else { return }
            UserDefaults.standard.set(
                deepseekPlanProgressShaderEnabled,
                forKey: Keys.deepseekPlanProgressShaderEnabled
            )
            notifyPanelContentChanged()
        }
    }

    /// Custom DeepSeek shader primary, or `nil` for `defaultPlanProgressShaderPrimary`.
    var deepseekPlanProgressShaderPrimary: Color? {
        didSet {
            guard oldValue != deepseekPlanProgressShaderPrimary else { return }
            Self.persistColor(
                deepseekPlanProgressShaderPrimary,
                key: Keys.deepseekPlanProgressShaderPrimary
            )
            notifyPanelContentChanged()
        }
    }

    /// Cursor bubble glass. Seeded from the former global style when unset.
    var cursorBubbleGlassStyle: BubbleGlassStyle {
        didSet {
            guard oldValue != cursorBubbleGlassStyle else { return }
            UserDefaults.standard.set(cursorBubbleGlassStyle.rawValue, forKey: Keys.cursorBubbleGlassStyle)
            notifyPanelContentChanged()
        }
    }

    var codexBubbleGlassStyle: BubbleGlassStyle {
        didSet {
            guard oldValue != codexBubbleGlassStyle else { return }
            UserDefaults.standard.set(codexBubbleGlassStyle.rawValue, forKey: Keys.codexBubbleGlassStyle)
            notifyPanelContentChanged()
        }
    }

    var deepseekBubbleGlassStyle: BubbleGlassStyle {
        didSet {
            guard oldValue != deepseekBubbleGlassStyle else { return }
            UserDefaults.standard.set(deepseekBubbleGlassStyle.rawValue, forKey: Keys.deepseekBubbleGlassStyle)
            notifyPanelContentChanged()
        }
    }

    var antigravityBubbleGlassStyle: BubbleGlassStyle {
        didSet {
            guard oldValue != antigravityBubbleGlassStyle else { return }
            UserDefaults.standard.set(
                antigravityBubbleGlassStyle.rawValue,
                forKey: Keys.antigravityBubbleGlassStyle
            )
            notifyPanelContentChanged()
        }
    }

    /// Optional Cursor glass tint. `nil` means no tint.
    var cursorBubbleGlassTint: Color? {
        didSet {
            guard oldValue != cursorBubbleGlassTint else { return }
            Self.persistColor(cursorBubbleGlassTint, key: Keys.cursorBubbleGlassTint)
            notifyPanelContentChanged()
        }
    }

    var codexBubbleGlassTint: Color? {
        didSet {
            guard oldValue != codexBubbleGlassTint else { return }
            Self.persistColor(codexBubbleGlassTint, key: Keys.codexBubbleGlassTint)
            notifyPanelContentChanged()
        }
    }

    var deepseekBubbleGlassTint: Color? {
        didSet {
            guard oldValue != deepseekBubbleGlassTint else { return }
            Self.persistColor(deepseekBubbleGlassTint, key: Keys.deepseekBubbleGlassTint)
            notifyPanelContentChanged()
        }
    }

    var antigravityBubbleGlassTint: Color? {
        didSet {
            guard oldValue != antigravityBubbleGlassTint else { return }
            Self.persistColor(antigravityBubbleGlassTint, key: Keys.antigravityBubbleGlassTint)
            notifyPanelContentChanged()
        }
    }

    var webhookEnabled: Bool {
        didSet {
            guard oldValue != webhookEnabled else { return }
            UserDefaults.standard.set(webhookEnabled, forKey: Keys.webhookEnabled)
            if AppProcessRole.isMain {
                AiboRuntime.shared.syncWebhookServer()
            }
            notifyPeerPreferencesChanged()
        }
    }

    var webhookPort: UInt16 {
        didSet {
            guard oldValue != webhookPort else { return }
            UserDefaults.standard.set(Int(webhookPort), forKey: Keys.webhookPort)
            if AppProcessRole.isMain {
                AiboRuntime.shared.syncWebhookServer()
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// Public HTTPS URL that reaches this Mac via the user’s tunnel (e.g. Cloudflare Tunnel).
    /// Empty → skip tunnel health checks. Not the loopback listener URL.
    var publicWebhookURLString: String {
        didSet {
            let trimmed = Self.normalizedPublicWebhookURL(publicWebhookURLString)
            if trimmed != publicWebhookURLString {
                publicWebhookURLString = trimmed
                return
            }
            guard oldValue != publicWebhookURLString else { return }
            UserDefaults.standard.set(publicWebhookURLString, forKey: Keys.publicWebhookURL)
            if AppProcessRole.isMain {
                TunnelHealthMonitor.shared.syncMonitoringState(triggerCheck: true)
            }
            notifyPeerPreferencesChanged()
        }
    }

    /// Default `.onClick` — webhook bubbles stay until the user dismisses them.
    var webhookDismissMode: WebhookDismissMode {
        didSet {
            guard oldValue != webhookDismissMode else { return }
            UserDefaults.standard.set(webhookDismissMode.rawValue, forKey: Keys.webhookDismissMode)
            notifyPeerPreferencesChanged()
        }
    }

    /// Used when `webhookDismissMode == .afterSeconds`.
    var webhookAutoDismissSeconds: Int {
        didSet {
            let clamped = Self.clampWebhookAutoDismissSeconds(webhookAutoDismissSeconds)
            if clamped != webhookAutoDismissSeconds {
                webhookAutoDismissSeconds = clamped
                return
            }
            guard oldValue != webhookAutoDismissSeconds else { return }
            UserDefaults.standard.set(webhookAutoDismissSeconds, forKey: Keys.webhookAutoDismissSeconds)
            notifyPeerPreferencesChanged()
        }
    }

    internal(set) var webhookSecret: String

    var webhookURLString: String {
        "http://127.0.0.1:\(webhookPort)\(WebhookRequestHandler.path)"
    }

    /// Trimmed public URL suitable for probing, or `nil` when unset/invalid.
    var resolvedPublicWebhookURL: URL? {
        let raw = publicWebhookURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil
        else { return nil }
        return url
    }

    private init() {
        Self.migrateLegacyPetKeys()

        let languageRaw = UserDefaults.standard.string(forKey: Keys.languageMode)
            ?? AppLanguageMode.system.rawValue
        let resolvedLanguage = AppLanguageMode(rawValue: languageRaw) ?? .system
        languageMode = resolvedLanguage
        Self.applyLanguage(resolvedLanguage)

        let themeRaw = UserDefaults.standard.string(forKey: Keys.themeMode)
            ?? AppThemeMode.system.rawValue
        let resolvedTheme = AppThemeMode(rawValue: themeRaw) ?? .system
        themeMode = resolvedTheme
        Self.applyAppearance(resolvedTheme)

        let glassRaw = UserDefaults.standard.string(forKey: Keys.bubbleGlassStyle)
            ?? BubbleGlassStyle.clear.rawValue
        let resolvedGlassStyle = BubbleGlassStyle(rawValue: glassRaw) ?? .clear
        let resolvedGlassTint = Self.loadColor(key: Keys.bubbleGlassTint)
        bubbleGlassStyle = resolvedGlassStyle
        bubbleGlassTint = resolvedGlassTint
        let cursorGlass = Self.migrateAgentGlass(
            styleKey: Keys.cursorBubbleGlassStyle,
            tintKey: Keys.cursorBubbleGlassTint,
            globalStyle: resolvedGlassStyle,
            globalTint: resolvedGlassTint
        )
        cursorBubbleGlassStyle = cursorGlass.style
        cursorBubbleGlassTint = cursorGlass.tint
        let codexGlass = Self.migrateAgentGlass(
            styleKey: Keys.codexBubbleGlassStyle,
            tintKey: Keys.codexBubbleGlassTint,
            globalStyle: resolvedGlassStyle,
            globalTint: resolvedGlassTint
        )
        codexBubbleGlassStyle = codexGlass.style
        codexBubbleGlassTint = codexGlass.tint
        let deepseekGlass = Self.migrateAgentGlass(
            styleKey: Keys.deepseekBubbleGlassStyle,
            tintKey: Keys.deepseekBubbleGlassTint,
            globalStyle: resolvedGlassStyle,
            globalTint: resolvedGlassTint
        )
        deepseekBubbleGlassStyle = deepseekGlass.style
        deepseekBubbleGlassTint = deepseekGlass.tint
        let antigravityGlass = Self.migrateAgentGlass(
            styleKey: Keys.antigravityBubbleGlassStyle,
            tintKey: Keys.antigravityBubbleGlassTint,
            globalStyle: resolvedGlassStyle,
            globalTint: resolvedGlassTint
        )
        antigravityBubbleGlassStyle = antigravityGlass.style
        antigravityBubbleGlassTint = antigravityGlass.tint
        cursorCapsuleColor = Self.loadColor(key: Keys.cursorCapsuleColor)
        codexCapsuleColor = Self.loadColor(key: Keys.codexCapsuleColor)
        deepseekCapsuleColor = Self.loadColor(key: Keys.deepseekCapsuleColor)
        antigravityCapsuleColor = Self.loadColor(key: Keys.antigravityCapsuleColor)
        if UserDefaults.standard.object(forKey: Keys.codexPlanProgressShaderEnabled) != nil {
            codexPlanProgressShaderEnabled = UserDefaults.standard.bool(
                forKey: Keys.codexPlanProgressShaderEnabled
            )
        } else {
            codexPlanProgressShaderEnabled = true
        }
        codexPlanProgressShaderPrimary = Self.loadColor(key: Keys.codexPlanProgressShaderPrimary)
        if UserDefaults.standard.object(forKey: Keys.deepseekPlanProgressShaderEnabled) != nil {
            deepseekPlanProgressShaderEnabled = UserDefaults.standard.bool(
                forKey: Keys.deepseekPlanProgressShaderEnabled
            )
        } else {
            deepseekPlanProgressShaderEnabled = true
        }
        deepseekPlanProgressShaderPrimary = Self.loadColor(
            key: Keys.deepseekPlanProgressShaderPrimary
        )

        if UserDefaults.standard.object(forKey: Keys.restoreLastAiboPosition) != nil {
            restoreLastAiboPosition = UserDefaults.standard.bool(forKey: Keys.restoreLastAiboPosition)
        } else {
            restoreLastAiboPosition = true
        }

        if UserDefaults.standard.object(forKey: Keys.hideWhenFullscreen) != nil {
            hideWhenFullscreen = UserDefaults.standard.bool(forKey: Keys.hideWhenFullscreen)
        } else {
            hideWhenFullscreen = true
        }

        disableMouseTracking = UserDefaults.standard.bool(forKey: Keys.disableMouseTracking)

        if UserDefaults.standard.object(forKey: Keys.mouseShakeDodgeEnabled) != nil {
            mouseShakeDodgeEnabled = UserDefaults.standard.bool(forKey: Keys.mouseShakeDodgeEnabled)
        } else {
            mouseShakeDodgeEnabled = true
        }

        if UserDefaults.standard.object(forKey: Keys.aiboPositionXPercent) != nil,
           UserDefaults.standard.object(forKey: Keys.aiboPositionYPercent) != nil
        {
            savedAiboCenterXPercent = UserDefaults.standard.double(forKey: Keys.aiboPositionXPercent)
            savedAiboCenterYPercent = UserDefaults.standard.double(forKey: Keys.aiboPositionYPercent)
        } else {
            savedAiboCenterXPercent = nil
            savedAiboCenterYPercent = nil
        }
        if let uuid = UserDefaults.standard.string(forKey: Keys.aiboPositionScreenUUID), !uuid.isEmpty {
            savedAiboPositionScreenUUID = uuid
        } else {
            savedAiboPositionScreenUUID = nil
        }

        keystrokeOverlayEnabled = UserDefaults.standard.bool(forKey: Keys.keystrokeOverlayEnabled)
        if UserDefaults.standard.object(forKey: Keys.keystrokeLingerSeconds) != nil {
            keystrokeLingerSeconds = Self.clampKeystrokeLingerSeconds(
                UserDefaults.standard.integer(forKey: Keys.keystrokeLingerSeconds)
            )
        } else {
            keystrokeLingerSeconds = Self.defaultKeystrokeLingerSeconds
        }
        if UserDefaults.standard.object(forKey: Keys.keystrokeMaxCount) != nil {
            keystrokeMaxCount = Self.clampKeystrokeMaxCount(
                UserDefaults.standard.integer(forKey: Keys.keystrokeMaxCount)
            )
        } else {
            keystrokeMaxCount = Self.defaultKeystrokeMaxCount
        }

        if UserDefaults.standard.object(forKey: Keys.collapseAgentHooks) != nil {
            collapseAgentHooks = UserDefaults.standard.bool(forKey: Keys.collapseAgentHooks)
        } else {
            collapseAgentHooks = true
        }

        if UserDefaults.standard.object(forKey: Keys.musicNotesEnabled) != nil {
            musicNotesEnabled = UserDefaults.standard.bool(forKey: Keys.musicNotesEnabled)
        } else {
            musicNotesEnabled = true
        }
        let notesColorRaw = UserDefaults.standard.string(forKey: Keys.musicNotesColorMode)
            ?? MusicNotesColorMode.aiboAccent.rawValue
        musicNotesColorMode = MusicNotesColorMode(rawValue: notesColorRaw) ?? .aiboAccent
        musicNotesCustomColor = Self.loadColor(key: Keys.musicNotesCustomColor)
            ?? Self.normalizedSRGBColor(Color(nsColor: .systemPink))
        customMusicNotificationNames =
            UserDefaults.standard.string(forKey: Keys.customMusicNotificationNames) ?? ""

        webhookEnabled = UserDefaults.standard.bool(forKey: Keys.webhookEnabled)
        let storedPort = UserDefaults.standard.integer(forKey: Keys.webhookPort)
        if storedPort > 0, storedPort <= Int(UInt16.max) {
            webhookPort = UInt16(storedPort)
        } else {
            webhookPort = Self.defaultWebhookPort
        }

        publicWebhookURLString = Self.normalizedPublicWebhookURL(
            UserDefaults.standard.string(forKey: Keys.publicWebhookURL) ?? ""
        )

        let dismissRaw = UserDefaults.standard.string(forKey: Keys.webhookDismissMode)
            ?? WebhookDismissMode.onClick.rawValue
        webhookDismissMode = WebhookDismissMode(rawValue: dismissRaw) ?? .onClick

        if UserDefaults.standard.object(forKey: Keys.webhookAutoDismissSeconds) != nil {
            webhookAutoDismissSeconds = Self.clampWebhookAutoDismissSeconds(
                UserDefaults.standard.integer(forKey: Keys.webhookAutoDismissSeconds)
            )
        } else {
            webhookAutoDismissSeconds = Self.defaultWebhookAutoDismissSeconds
        }

        if AppProcessRole.isMain {
            switch KeychainStore.readString(forAccount: Keys.webhookSecretAccount) {
            case .found(let existing) where !existing.isEmpty:
                webhookSecret = existing
            case .found, .notFound:
                webhookSecret = Self.makeSecret()
                try? KeychainStore.setString(webhookSecret, forAccount: Keys.webhookSecretAccount)
            case .failure:
                // Never overwrite a Keychain secret on transient read failure.
                webhookSecret = ""
            }
        } else {
            // Main process seeds `webhookSecret` in the initial `.preferences` frame.
            webhookSecret = ""
        }
    }

    func resolvedMusicNotesColor(for record: AiboLibraryRecord) -> Color {
        switch musicNotesColorMode {
        case .aiboAccent:
            AiboAppearance.dominantColor(for: record)
        case .custom:
            musicNotesCustomColor
        }
    }

    func regenerateWebhookSecret() {
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendCommand(.regenerateWebhookSecret)
            return
        }
        webhookSecret = Self.makeSecret()
        try? KeychainStore.setString(webhookSecret, forAccount: Keys.webhookSecretAccount)
        AiboRuntime.shared.syncWebhookServer()
        notifyPeerPreferencesChanged()
    }

    private func notifyPanelContentChanged() {
        if AppProcessRole.isMain {
            AiboPanelController.shared.refreshContent()
        }
        notifyPeerPreferencesChanged()
    }

    func notifyPeerPreferencesChanged() {
        guard !isApplyingRemoteSync else { return }
        if AppProcessRole.isSettings {
            SettingsProcessClient.shared.sendPreferences(syncPreferencesWire())
        } else {
            SettingsProcessHost.shared.notifyPreferencesChanged()
        }
    }

    /// Custom agent-capsule fill, or `nil` for the default black/white look.
    func agentCapsuleColor(for agent: AgentKind) -> Color? {
        switch agent {
        case .cursor: cursorCapsuleColor
        case .codex: codexCapsuleColor
        case .deepseek: deepseekCapsuleColor
        case .antigravity: antigravityCapsuleColor
        }
    }

    func setAgentCapsuleColor(_ color: Color?, for agent: AgentKind) {
        switch agent {
        case .cursor: cursorCapsuleColor = color
        case .codex: codexCapsuleColor = color
        case .deepseek: deepseekCapsuleColor = color
        case .antigravity: antigravityCapsuleColor = color
        }
    }

    func planProgressShaderEnabled(for agent: AgentKind) -> Bool {
        guard agent.supportsPlanProgress else { return false }
        switch agent {
        case .codex: return codexPlanProgressShaderEnabled
        case .deepseek: return deepseekPlanProgressShaderEnabled
        case .cursor, .antigravity: return false
        }
    }

    func setPlanProgressShaderEnabled(_ enabled: Bool, for agent: AgentKind) {
        switch agent {
        case .codex: codexPlanProgressShaderEnabled = enabled
        case .deepseek: deepseekPlanProgressShaderEnabled = enabled
        case .cursor, .antigravity: break
        }
    }

    func planProgressShaderPrimary(for agent: AgentKind) -> Color? {
        switch agent {
        case .codex: codexPlanProgressShaderPrimary
        case .deepseek: deepseekPlanProgressShaderPrimary
        case .cursor, .antigravity: nil
        }
    }

    func resolvedPlanProgressShaderPrimary(for agent: AgentKind) -> Color {
        planProgressShaderPrimary(for: agent) ?? Self.defaultPlanProgressShaderPrimary
    }

    func setPlanProgressShaderPrimary(_ color: Color?, for agent: AgentKind) {
        switch agent {
        case .codex: codexPlanProgressShaderPrimary = color
        case .deepseek: deepseekPlanProgressShaderPrimary = color
        case .cursor, .antigravity: break
        }
    }

    /// Per-agent bubble glass. Webhook / warning bubbles keep `bubbleGlassStyle`.
    func agentBubbleGlassStyle(for agent: AgentKind) -> BubbleGlassStyle {
        switch agent {
        case .cursor: cursorBubbleGlassStyle
        case .codex: codexBubbleGlassStyle
        case .deepseek: deepseekBubbleGlassStyle
        case .antigravity: antigravityBubbleGlassStyle
        }
    }

    func setAgentBubbleGlassStyle(_ style: BubbleGlassStyle, for agent: AgentKind) {
        switch agent {
        case .cursor: cursorBubbleGlassStyle = style
        case .codex: codexBubbleGlassStyle = style
        case .deepseek: deepseekBubbleGlassStyle = style
        case .antigravity: antigravityBubbleGlassStyle = style
        }
    }

    func agentBubbleGlassTint(for agent: AgentKind) -> Color? {
        switch agent {
        case .cursor: cursorBubbleGlassTint
        case .codex: codexBubbleGlassTint
        case .deepseek: deepseekBubbleGlassTint
        case .antigravity: antigravityBubbleGlassTint
        }
    }

    func setAgentBubbleGlassTint(_ color: Color?, for agent: AgentKind) {
        switch agent {
        case .cursor: cursorBubbleGlassTint = color
        case .codex: codexBubbleGlassTint = color
        case .deepseek: deepseekBubbleGlassTint = color
        case .antigravity: antigravityBubbleGlassTint = color
        }
    }

    /// Agent bubbles use that agent’s glass; webhook / warning use the global style.
    func bubbleGlassStyle(for agent: AgentKind?) -> BubbleGlassStyle {
        guard let agent else { return bubbleGlassStyle }
        return agentBubbleGlassStyle(for: agent)
    }

    func bubbleGlassTint(for agent: AgentKind?) -> Color? {
        guard let agent else { return bubbleGlassTint }
        return agentBubbleGlassTint(for: agent)
    }

    /// Persist aibo center as fractions of that display's visible frame (resolution-independent).
    func saveAiboCenterRelativePosition(xPercent: Double, yPercent: Double, screenUUID: String?) {
        let x = min(max(xPercent, 0), 1)
        let y = min(max(yPercent, 0), 1)
        let uuid = screenUUID.flatMap { $0.isEmpty ? nil : $0 }
        guard savedAiboCenterXPercent != x
            || savedAiboCenterYPercent != y
            || savedAiboPositionScreenUUID != uuid
        else { return }
        savedAiboCenterXPercent = x
        savedAiboCenterYPercent = y
        savedAiboPositionScreenUUID = uuid
        UserDefaults.standard.set(x, forKey: Keys.aiboPositionXPercent)
        UserDefaults.standard.set(y, forKey: Keys.aiboPositionYPercent)
        if let uuid {
            UserDefaults.standard.set(uuid, forKey: Keys.aiboPositionScreenUUID)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.aiboPositionScreenUUID)
        }
        notifyPeerPreferencesChanged()
    }

    func clearSavedAiboPosition() {
        guard savedAiboCenterXPercent != nil
            || savedAiboCenterYPercent != nil
            || savedAiboPositionScreenUUID != nil
        else { return }
        savedAiboCenterXPercent = nil
        savedAiboCenterYPercent = nil
        savedAiboPositionScreenUUID = nil
        UserDefaults.standard.removeObject(forKey: Keys.aiboPositionXPercent)
        UserDefaults.standard.removeObject(forKey: Keys.aiboPositionYPercent)
        UserDefaults.standard.removeObject(forKey: Keys.aiboPositionScreenUUID)
        notifyPeerPreferencesChanged()
    }

    /// Content height saved by the old Settings scene. Frame autosave takes
    /// over after the first open of the `NSWindow`; this only seeds that open.
    static func legacySettingsContentHeight() -> CGFloat {
        guard UserDefaults.standard.object(forKey: Keys.settingsWindowHeight) != nil else {
            return defaultSettingsWindowHeight
        }
        let value = CGFloat(UserDefaults.standard.double(forKey: Keys.settingsWindowHeight))
        let screenCap = NSScreen.main.map { screen in
            // Leave room for the title bar; content taller than the display
            // only allocates backing store the user cannot see.
            max(screen.visibleFrame.height - 80, settingsWindowMinHeight)
        } ?? defaultSettingsWindowHeight
        return min(max(value, settingsWindowMinHeight), screenCap)
    }

    /// Copies pre-rename `settings.pet*` keys (and `petAccent`) into the aibo names once.
    private static func migrateLegacyPetKeys() {
        let defaults = UserDefaults.standard
        let pairs = [
            ("settings.petScalePercent", Keys.aiboScalePercent),
            ("settings.restoreLastPetPosition", Keys.restoreLastAiboPosition),
            ("settings.petPositionXPercent", Keys.aiboPositionXPercent),
            ("settings.petPositionYPercent", Keys.aiboPositionYPercent),
        ]
        for (old, new) in pairs {
            guard defaults.object(forKey: new) == nil,
                  let value = defaults.object(forKey: old)
            else { continue }
            defaults.set(value, forKey: new)
            defaults.removeObject(forKey: old)
        }
        if defaults.string(forKey: Keys.musicNotesColorMode) == "petAccent" {
            defaults.set(MusicNotesColorMode.aiboAccent.rawValue, forKey: Keys.musicNotesColorMode)
        }
    }

    private static func applyAppearance(_ mode: AppThemeMode) {
        guard let app = NSApp else { return }
        app.appearance = mode.nsAppearance
    }

    /// Per-app `AppleLanguages` before any `String(localized:)`. Must not touch `NSApp`.
    static func applyStoredLanguageAtLaunch() {
        let raw = UserDefaults.standard.string(forKey: Keys.languageMode)
            ?? AppLanguageMode.system.rawValue
        applyLanguage(AppLanguageMode(rawValue: raw) ?? .system)
    }

    /// Per-app `AppleLanguages`. Removing the key restores system-following.
    private static func applyLanguage(_ mode: AppLanguageMode) {
        if let languages = mode.appleLanguages {
            UserDefaults.standard.set(languages, forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
    }

    /// `String(localized:)` reads the main bundle’s language at process start.
    static func relaunchApplication() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL,
            configuration: configuration
        ) { _, error in
            Task { @MainActor in
                guard error == nil else { return }
                NSApp.terminate(nil)
            }
        }
    }

    nonisolated static func snapAiboScalePercentToPixelSteps(
        _ value: Double,
        steps: [Double] = []
    ) -> Double {
        let resolved = steps.isEmpty ? pixelOptimizationScalePercents : steps
        return resolved.min { lhs, rhs in
            let left = abs(lhs - value)
            let right = abs(rhs - value)
            if left != right { return left < right }
            return lhs > rhs
        } ?? defaultAiboScalePercent
    }

    private static func clampWebhookAutoDismissSeconds(_ value: Int) -> Int {
        min(max(value, webhookAutoDismissSecondsRange.lowerBound), webhookAutoDismissSecondsRange.upperBound)
    }

    private static func clampKeystrokeLingerSeconds(_ value: Int) -> Int {
        min(max(value, keystrokeLingerSecondsRange.lowerBound), keystrokeLingerSecondsRange.upperBound)
    }

    private static func clampKeystrokeMaxCount(_ value: Int) -> Int {
        min(max(value, keystrokeMaxCountRange.lowerBound), keystrokeMaxCountRange.upperBound)
    }

    private static func normalizedPublicWebhookURL(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func makeSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func migrateAgentGlass(
        styleKey: String,
        tintKey: String,
        globalStyle: BubbleGlassStyle,
        globalTint: Color?
    ) -> (style: BubbleGlassStyle, tint: Color?) {
        let hasStyle = UserDefaults.standard.object(forKey: styleKey) != nil
        let hasTint = UserDefaults.standard.object(forKey: tintKey) != nil
        if hasStyle || hasTint {
            return (
                loadGlassStyle(key: styleKey, fallback: globalStyle),
                loadColor(key: tintKey)
            )
        }
        UserDefaults.standard.set(globalStyle.rawValue, forKey: styleKey)
        persistColor(globalTint, key: tintKey)
        return (globalStyle, globalTint)
    }

    private static func loadGlassStyle(key: String, fallback: BubbleGlassStyle) -> BubbleGlassStyle {
        guard let raw = UserDefaults.standard.string(forKey: key),
              let style = BubbleGlassStyle(rawValue: raw)
        else { return fallback }
        return style
    }

    private static func persistColor(_ color: Color?, key: String) {
        guard let color else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
        let components: [Double] = [
            rgb.redComponent,
            rgb.greenComponent,
            rgb.blueComponent,
            rgb.alphaComponent,
        ]
        UserDefaults.standard.set(components, forKey: key)
    }

    private static func loadColor(key: String) -> Color? {
        guard let numbers = UserDefaults.standard.array(forKey: key) as? [NSNumber],
              numbers.count == 4
        else { return nil }
        return Color(
            .sRGB,
            red: numbers[0].doubleValue,
            green: numbers[1].doubleValue,
            blue: numbers[2].doubleValue,
            opacity: numbers[3].doubleValue
        )
    }
}
