import Testing
@testable import AiboCore

@Test func statusCopyExampleBubblePhrasesMatchLiveCopy() {
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .cursor, hookEventName: "sessionStart")
            == "session started"
    )
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .cursor, hookEventName: "beforeSubmitPrompt")
            == "is thinking"
    )
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .cursor, hookEventName: "preToolUse")
            == "is using Shell"
    )
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .cursor, hookEventName: "afterAgentResponse")
            == "is responding"
    )
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .cursor, hookEventName: "stop")
            == "finished · was interrupted · failed"
    )
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .cursor, hookEventName: "sessionEnd")
            == "clears session"
    )

    #expect(
        StatusCopy.exampleBubblePhrase(agent: .codex, hookEventName: "PreToolUse")
            == "is using Bash"
    )
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .codex, hookEventName: "PermissionRequest")
            == "request permission"
    )
    #expect(
        StatusCopy.statusPhrase(for: .waiting) == "is reviewing"
    )
    #expect(StatusCopy.requestPermissionPhrase == "request permission")
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .deepseek, hookEventName: "PermissionRequest")
            == "is reviewing · got stuck?"
    )
    #expect(StatusCopy.needsYourApprovalPhrase == "got stuck?")
    #expect(StatusCopy.stuckPhrase == "got stuck?")
    #expect(StatusCopy.planningPhrase == "is planning")
    #expect(StatusCopy.statusPhrase(for: .usingTool("ask_user_question")) == "is asking")
    #expect(StatusCopy.statusPhrase(for: .usingTool("Ask_User_Question")) == "is asking")
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .codex, hookEventName: "Stop") == "finished"
    )
    #expect(
        StatusCopy.exampleBubblePhrase(agent: .deepseek, hookEventName: "UserPromptSubmit")
            == "is thinking"
    )
}

@Test func statusCopyHookSettingDescriptionsExplainTheEvent() {
    #expect(
        StatusCopy.hookSettingDescription(agent: .cursor, hookEventName: "sessionStart")
            == "Start a new conversation"
    )
    #expect(
        StatusCopy.hookSettingDescription(agent: .cursor, hookEventName: "sessionEnd")
            == "Conversation ended"
    )
    #expect(
        StatusCopy.hookSettingDescription(agent: .cursor, hookEventName: "stop")
            == "Turn ended"
    )
    #expect(
        StatusCopy.hookSettingDescription(agent: .cursor, hookEventName: "preToolUse")
            == "About to use a tool (e.g. is using Shell)"
    )
    #expect(
        StatusCopy.hookSettingDescription(agent: .codex, hookEventName: "PermissionRequest")
            == "Waiting on a permission prompt (e.g. request permission)"
    )
    #expect(
        StatusCopy.hookSettingDescription(agent: .deepseek, hookEventName: "PermissionRequest")
            == "Waiting for approval or auto-review (e.g. is reviewing, then got stuck?)"
    )
    #expect(
        StatusCopy.hookSettingDescription(agent: .deepseek, hookEventName: "UserPromptSubmit")
            == "Submitted prompt and started thinking (e.g. is planning in plan mode)"
    )
}

@Test func statusCopyCapsuleNameShortensDeepSeekHarness() {
    // The capsule is width-constrained: the full name only belongs in Settings.
    #expect(StatusCopy.capsuleName(.deepseek) == "DSH")
    #expect(StatusCopy.displayName(.deepseek) == "DeepSeek Harness")
    #expect(StatusCopy.displayName(.cursor) == "Grok Build")
    #expect(StatusCopy.capsuleName(.cursor) == "Grok Build")
    #expect(StatusCopy.capsuleName(.codex) == "Codex")
}
