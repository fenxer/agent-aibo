import AiboCore
import Foundation

/// One status bubble in the stacked display.
struct StatusBubbleItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Local agent hooks: project/model header + agent capsule + status phrase.
        case agent
        /// Remote webhook: source + relative time header + status capsule + summary.
        case webhook
        /// Local health alert (e.g. tunnel down): fixed Warning header + red icon capsule.
        case warning
        /// First-launch tour: project/companion header + wrapping body, no capsule.
        case onboarding
        /// Compact scrollable list popped out from a collapsed agent hook group.
        case collapseDetails
    }

    var id: String
    /// Body text beside the capsule (agent status phrase, or webhook summary).
    var text: String
    var lastEventAt: Date
    var kind: Kind = .agent
    /// When true, a click/tap clears the bubble (used for `.failed`).
    var isDismissible: Bool = false
    /// When true, status text cycles trailing `.` / `..` / `...`. Off for terminal states.
    var animatesEllipsis: Bool = true
    /// Local agent `.waiting` (approval), or Cursor `.usingTool` stall hint: CTA row with trailing arrow.
    var isAwaitingApproval: Bool = false
    /// Agent capsule label, or webhook `source` in the header.
    var agentName: String = ""
    /// Template image asset name for the agent capsule icon, if any.
    var iconAssetName: String? = nil
    /// Last path component of the workspace / cwd, when known (agent only).
    var projectName: String? = nil
    /// Active model label, when known (agent only).
    var modelName: String? = nil
    /// Webhook `status` shown in the capsule.
    var statusLabel: String? = nil
    /// Cursor Task/subagent: outline dashed capsule labeled “Subagent”.
    var isSubagent: Bool = false
    /// Agent identity for appearance and source-app activation, including debug previews.
    var agent: AgentKind? = nil
    /// A preview can use an agent's appearance without activating its app on tap.
    var allowsSourceAppActivation: Bool = true
    /// Codex `update_plan` checklist (`current/total` in the agent capsule). Nil hides it.
    var planProgress: AgentPlanProgress? = nil
    /// When true, draw the plasma fill even if this agent has no To-do shader setting
    /// (DEBUG preview keeps whatever Agent Name is typed).
    var forcesPlanProgressShader: Bool = false
    /// Last applied hook stdin line for this session. Agent bubbles only.
    var hookJSON: String? = nil
    /// Right-click flipped to the hook payload face. Same bubble; Close dismisses.
    var isInspecting: Bool = false
    /// Number of additional hooks folded behind this agent bubble (0 when not collapsed).
    var collapsedCount: Int = 0
    /// True when the single detail list bubble for this collapsed agent is currently open.
    var isCollapseDetailsExpanded: Bool = false
    /// Compact member items shown inside a `.collapseDetails` bubble.
    var collapseItems: [StatusBubbleItem] = []

    /// Pixel and hit-target identity. Agent `lastEventAt` and a closed card's
    /// hook payload are omitted so a hook burst can skip republishing.
    func showsSamePresentedFace(as other: StatusBubbleItem) -> Bool {
        guard id == other.id,
              text == other.text,
              kind == other.kind,
              isDismissible == other.isDismissible,
              animatesEllipsis == other.animatesEllipsis,
              isAwaitingApproval == other.isAwaitingApproval,
              agentName == other.agentName,
              iconAssetName == other.iconAssetName,
              projectName == other.projectName,
              modelName == other.modelName,
              statusLabel == other.statusLabel,
              isSubagent == other.isSubagent,
              agent == other.agent,
              allowsSourceAppActivation == other.allowsSourceAppActivation,
              planProgress == other.planProgress,
              forcesPlanProgressShader == other.forcesPlanProgressShader,
              isInspecting == other.isInspecting,
              collapsedCount == other.collapsedCount,
              isCollapseDetailsExpanded == other.isCollapseDetailsExpanded,
              collapseItems.count == other.collapseItems.count
        else { return false }
        if kind != .agent, kind != .collapseDetails, lastEventAt != other.lastEventAt {
            return false
        }
        if isInspecting, hookJSON != other.hookJSON { return false }
        if !collapseItems.isEmpty {
            for (lhs, rhs) in zip(collapseItems, other.collapseItems) {
                if !lhs.showsSamePresentedFace(as: rhs) { return false }
            }
        }
        return true
    }
}
