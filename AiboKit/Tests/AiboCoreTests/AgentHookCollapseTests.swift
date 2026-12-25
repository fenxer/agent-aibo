import AiboCore
import Foundation
import Testing

struct AgentHookCollapseTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func entry(
        _ id: String,
        agent: AgentKind?,
        offset: TimeInterval,
        inspecting: Bool = false,
        approval: Bool = false,
        dismissible: Bool = false
    ) -> AgentHookCollapseEntry {
        AgentHookCollapseEntry(
            id: id,
            agent: agent,
            lastEventAt: t0.addingTimeInterval(offset),
            isInspecting: inspecting,
            isAwaitingApproval: approval,
            isDismissible: dismissible
        )
    }

    @Test func disabledReturnsAllSinglesInOriginalOrder() {
        let entries = [
            entry("c1", agent: .cursor, offset: 30),
            entry("c2", agent: .cursor, offset: 20),
            entry("w1", agent: nil, offset: 10),
        ]
        let slots = AgentHookCollapse.group(entries, isEnabled: false, expandedAgent: .cursor)
        #expect(slots == [.single(index: 0), .single(index: 1), .single(index: 2)])
    }

    @Test func singleHookPerAgentIsNotFolded() {
        let entries = [
            entry("c1", agent: .cursor, offset: 30),
            entry("x1", agent: .codex, offset: 20),
            entry("w1", agent: nil, offset: 10),
        ]
        let slots = AgentHookCollapse.group(entries, isEnabled: true, expandedAgent: .cursor)
        #expect(slots == [.single(index: 0), .single(index: 1), .single(index: 2)])
    }

    @Test func multipleHooksForSameAgentCollapseAndSurfaceAttention() {
        let entries = [
            entry("c-new", agent: .cursor, offset: 50),
            entry("w1", agent: nil, offset: 40),
            entry("c-stuck", agent: .cursor, offset: 30, approval: true),
            entry("c-fail", agent: .cursor, offset: 20, dismissible: true),
            entry("c-old", agent: .cursor, offset: 10),
        ]
        let slots = AgentHookCollapse.group(entries, isEnabled: true)
        #expect(slots == [
            .collapsed(agent: .cursor, primaryIndex: 2, memberIndices: [2, 3, 0, 4]),
            .single(index: 1),
        ])
    }

    @Test func inspectingBubbleAlwaysWinsPrimarySlot() {
        let entries = [
            entry("c-stuck", agent: .cursor, offset: 50, approval: true),
            entry("c-inspect", agent: .cursor, offset: 10, inspecting: true),
        ]
        let slots = AgentHookCollapse.group(entries, isEnabled: true)
        #expect(slots == [
            .collapsed(agent: .cursor, primaryIndex: 1, memberIndices: [1, 0]),
        ])
    }

    @Test func expandedAgentInsertsSingleDetailsSlotBeforeCollapsedSlot() {
        let entries = [
            entry("w1", agent: nil, offset: 60),
            entry("c1", agent: .cursor, offset: 50),
            entry("c2", agent: .cursor, offset: 40),
            entry("x1", agent: .codex, offset: 30),
            entry("x2", agent: .codex, offset: 20),
        ]
        let slots = AgentHookCollapse.group(entries, isEnabled: true, expandedAgent: .codex)
        #expect(slots == [
            .single(index: 0),
            .collapsed(agent: .cursor, primaryIndex: 1, memberIndices: [1, 2]),
            .details(agent: .codex, memberIndices: [3, 4]),
            .collapsed(agent: .codex, primaryIndex: 3, memberIndices: [3, 4]),
        ])
    }
}
