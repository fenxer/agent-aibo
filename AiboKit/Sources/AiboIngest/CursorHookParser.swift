import AiboCore
import Foundation

public struct ParsedHookLine: Sendable, Equatable {
    public var session: SessionKey
    public var transition: StateTransition
    public var eventName: String
    /// Last path component of workspace root / cwd when present in the payload.
    public var projectName: String? = nil
    /// Model id / label when the hook payload includes one.
    public var modelName: String? = nil
    /// True for Cursor Task/subagent sessions (dashed “Subagent” capsule).
    public var isSubagent: Bool = false
    /// Codex plan mode / `update_plan` — bubble uses “is planning” for `.thinking`.
    public var prefersPlanningCopy: Bool = false
    /// Compact DEBUG ingest-log detail (e.g. Codex `update_plan` steps). Not shown in bubbles.
    public var ingestDetail: String? = nil
    /// Codex `update_plan` checklist progress for the agent capsule. Sticky in session meta.
    public var planProgress: AgentPlanProgress? = nil
    /// Codex `PermissionRequest` `tool_name` for bubble copy. Nil for other agents/events.
    public var waitingToolName: String? = nil
}

public enum CursorHookParser {
    public static func parse(jsonLine: String) throws -> ParsedHookLine? {
        guard let data = jsonLine.data(using: .utf8) else { return nil }
        let object = try JSONSerialization.jsonObject(with: data)
        guard let payload = object as? [String: Any] else { return nil }

        let eventName = (payload["hook_event_name"] as? String)
            ?? (payload["hookEventName"] as? String)
        guard let eventName, !eventName.isEmpty else { return nil }

        if eventName == "subagentStart" {
            return parseSubagentStart(payload: payload, eventName: eventName)
        }
        if eventName == "subagentStop" {
            return parseSubagentStop(payload: payload, eventName: eventName)
        }

        guard let conversationID = payload["conversation_id"] as? String,
              !conversationID.isEmpty
        else {
            return nil
        }

        let toolName = payload["tool_name"] as? String
        let stopStatus = payload["status"] as? String
        guard let transition = CursorEventMapper.transition(
            eventName: eventName,
            toolName: toolName,
            stopStatus: stopStatus
        ) else {
            return nil
        }

        return ParsedHookLine(
            session: SessionKey(agent: .cursor, conversationID: conversationID),
            transition: transition,
            eventName: eventName,
            projectName: HookPayloadFields.projectName(from: payload),
            modelName: cursorModelName(from: payload),
            isSubagent: HookPayloadFields.isSubagentTranscript(payload["transcript_path"] as? String)
        )
    }

    /// `subagentStart` keys the new session by `subagent_id` (not the parent conversation).
    private static func parseSubagentStart(
        payload: [String: Any],
        eventName: String
    ) -> ParsedHookLine? {
        guard let subagentID = payload["subagent_id"] as? String,
              !subagentID.isEmpty
        else {
            return nil
        }
        guard let transition = CursorEventMapper.transition(eventName: eventName) else {
            return nil
        }
        let preferred = (payload["subagent_model"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedHookLine(
            session: SessionKey(agent: .cursor, conversationID: subagentID),
            transition: transition,
            eventName: eventName,
            projectName: HookPayloadFields.projectName(from: payload),
            modelName: cursorModelName(from: payload, preferred: preferred),
            isSubagent: true
        )
    }

    private static func parseSubagentStop(
        payload: [String: Any],
        eventName: String
    ) -> ParsedHookLine? {
        guard let subagentID = Self.subagentSessionID(from: payload) else { return nil }
        let stopStatus = payload["status"] as? String
        guard let transition = CursorEventMapper.transition(
            eventName: eventName,
            stopStatus: stopStatus
        ) else {
            return nil
        }
        return ParsedHookLine(
            session: SessionKey(agent: .cursor, conversationID: subagentID),
            transition: transition,
            eventName: eventName,
            projectName: HookPayloadFields.projectName(from: payload),
            modelName: cursorModelName(from: payload),
            isSubagent: true
        )
    }

    /// Grok Build's agent host writes the literal `headless` when it has no model slug.
    /// That is not a model name, so the bubble leaves the line blank.
    private static func cursorModelName(
        from payload: [String: Any],
        preferred: String? = nil
    ) -> String? {
        let candidates = [preferred, HookPayloadFields.modelName(from: payload)]
        for candidate in candidates {
            guard let candidate else { continue }
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.caseInsensitiveCompare("headless") == .orderedSame {
                continue
            }
            return trimmed
        }
        return nil
    }

    /// Prefer `…/subagents/<id>.jsonl`, then common-schema `conversation_id`.
    private static func subagentSessionID(from payload: [String: Any]) -> String? {
        if let path = payload["agent_transcript_path"] as? String,
           let id = HookPayloadFields.subagentID(fromTranscriptPath: path)
        {
            return id
        }
        if let path = payload["transcript_path"] as? String,
           let id = HookPayloadFields.subagentID(fromTranscriptPath: path)
        {
            return id
        }
        if let conversationID = payload["conversation_id"] as? String,
           !conversationID.isEmpty
        {
            return conversationID
        }
        return nil
    }
}
