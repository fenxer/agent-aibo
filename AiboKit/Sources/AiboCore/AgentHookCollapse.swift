import Foundation

/// Minimal projection of a status bubble used by ``AgentHookCollapse``.
public struct AgentHookCollapseEntry: Equatable, Sendable {
    public var id: String
    public var agent: AgentKind?
    public var lastEventAt: Date
    public var isInspecting: Bool
    public var isAwaitingApproval: Bool
    public var isDismissible: Bool

    public init(
        id: String,
        agent: AgentKind?,
        lastEventAt: Date,
        isInspecting: Bool = false,
        isAwaitingApproval: Bool = false,
        isDismissible: Bool = false
    ) {
        self.id = id
        self.agent = agent
        self.lastEventAt = lastEventAt
        self.isInspecting = isInspecting
        self.isAwaitingApproval = isAwaitingApproval
        self.isDismissible = isDismissible
    }
}

/// Output slot in the newest-first bubble list after applying agent hook folding.
public enum AgentHookDisplaySlot: Equatable, Sendable {
    /// Non-agent bubble, an agent with a single active hook, or any bubble when folding is off.
    case single(index: Int)
    /// Front bubble for an agent with multiple active hooks. `memberIndices` holds every
    /// hook in that group, ordered with `primaryIndex` first.
    case collapsed(agent: AgentKind, primaryIndex: Int, memberIndices: [Int])
    /// Compact list bubble popped out immediately before its owning `.collapsed` slot.
    case details(agent: AgentKind, memberIndices: [Int])
}

/// Pure grouping and prioritization for folding multiple active hooks from the same agent.
public enum AgentHookCollapse {
    public static func group(
        _ entries: [AgentHookCollapseEntry],
        isEnabled: Bool,
        expandedAgent: AgentKind? = nil
    ) -> [AgentHookDisplaySlot] {
        guard isEnabled, entries.count > 1 else {
            return entries.indices.map { .single(index: $0) }
        }

        var indicesByAgent: [AgentKind: [Int]] = [:]
        for (index, entry) in entries.enumerated() {
            guard let agent = entry.agent else { continue }
            indicesByAgent[agent, default: []].append(index)
        }

        var topLevel: [(sortDate: Date, tieBreak: Int, slot: AgentHookDisplaySlot)] = []
        topLevel.reserveCapacity(entries.count)

        var handledAgents: Set<AgentKind> = []
        for (index, entry) in entries.enumerated() {
            guard let agent = entry.agent,
                  let members = indicesByAgent[agent],
                  members.count > 1
            else {
                topLevel.append((entry.lastEventAt, index, .single(index: index)))
                continue
            }
            guard handledAgents.insert(agent).inserted else { continue }

            let sortedMembers = members.sorted { lhs, rhs in
                comparePriority(entries[lhs], lhsIndex: lhs, entries[rhs], rhsIndex: rhs)
            }
            let latestDate = members.map { entries[$0].lastEventAt }.max() ?? entry.lastEventAt
            let firstIndex = members.min() ?? index
            topLevel.append((
                latestDate,
                firstIndex,
                .collapsed(agent: agent, primaryIndex: sortedMembers[0], memberIndices: sortedMembers)
            ))
        }

        topLevel.sort { lhs, rhs in
            if lhs.sortDate != rhs.sortDate {
                return lhs.sortDate > rhs.sortDate
            }
            return lhs.tieBreak < rhs.tieBreak
        }

        var result: [AgentHookDisplaySlot] = []
        result.reserveCapacity(topLevel.count + 1)
        for item in topLevel {
            if case let .collapsed(agent, _, memberIndices) = item.slot,
               expandedAgent == agent
            {
                result.append(.details(agent: agent, memberIndices: memberIndices))
            }
            result.append(item.slot)
        }
        return result
    }

    /// Higher priority bubbles stay surfaced in front when a group is folded.
    /// Open inspect card > attention/approval CTA > dismissible error > newest event.
    private static func comparePriority(
        _ lhs: AgentHookCollapseEntry,
        lhsIndex: Int,
        _ rhs: AgentHookCollapseEntry,
        rhsIndex: Int
    ) -> Bool {
        let lp = priorityRank(for: lhs)
        let rp = priorityRank(for: rhs)
        if lp != rp { return lp > rp }
        if lhs.lastEventAt != rhs.lastEventAt { return lhs.lastEventAt > rhs.lastEventAt }
        return lhsIndex < rhsIndex
    }

    private static func priorityRank(for entry: AgentHookCollapseEntry) -> Int {
        if entry.isInspecting { return 3 }
        if entry.isAwaitingApproval { return 2 }
        if entry.isDismissible { return 1 }
        return 0
    }
}
