import Foundation

// MARK: - Conversation Turn

/// Represents one completed user-assistant exchange stored in short-term memory.
public struct ConversationTurn: Codable, Equatable, Sendable {
    public let userMessage: String
    public let assistantMessage: String
    public let actionSummaries: [String]
    public let timestamp: Date

    public init(
        userMessage: String,
        assistantMessage: String,
        actionSummaries: [String] = [],
        timestamp: Date = Date()
    ) {
        self.userMessage = userMessage
        self.assistantMessage = assistantMessage
        self.actionSummaries = actionSummaries
        self.timestamp = timestamp
    }

    /// Formatted assistant content sent back to the LLM so it remembers concrete tool mutations.
    public var assistantContextContent: String {
        guard !actionSummaries.isEmpty else {
            return assistantMessage
        }
        let actionLine = "[已执行操作: " + actionSummaries.joined(separator: "；") + "]"
        if assistantMessage.isEmpty {
            return actionLine
        }
        return "\(assistantMessage)\n\(actionLine)"
    }

    /// Approximate character length used for context budget trimming.
    public var characterCount: Int {
        userMessage.count + assistantContextContent.count
    }
}

// MARK: - Short-Term Conversation Memory

/// Sliding-window short-term contextual memory for LLM multi-turn conversations.
public struct ConversationMemory: Equatable, Sendable {
    public static let defaultMaxTurns: Int = 10
    public static let defaultMaxCharacters: Int = 12_000

    public private(set) var turns: [ConversationTurn] = []
    public private(set) var maxTurns: Int
    public private(set) var maxCharacters: Int

    public init(
        maxTurns: Int = ConversationMemory.defaultMaxTurns,
        maxCharacters: Int = ConversationMemory.defaultMaxCharacters
    ) {
        self.maxTurns = max(0, maxTurns)
        self.maxCharacters = max(0, maxCharacters)
    }

    /// Number of turns currently stored in short-term memory.
    public var turnCount: Int {
        turns.count
    }

    public var isEmpty: Bool {
        turns.isEmpty
    }

    /// Records a completed user-assistant exchange and trims older turns if needed.
    public mutating func record(
        userMessage: String,
        assistantMessage: String,
        actionSummaries: [String] = [],
        timestamp: Date = Date()
    ) {
        let trimmedUser = userMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAssistant = assistantMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, (!trimmedAssistant.isEmpty || !actionSummaries.isEmpty) else {
            return
        }

        let turn = ConversationTurn(
            userMessage: trimmedUser,
            assistantMessage: trimmedAssistant,
            actionSummaries: actionSummaries,
            timestamp: timestamp
        )
        turns.append(turn)
        trimToLimits()
    }

    /// Updates memory limits and trims existing turns immediately.
    public mutating func updateLimits(maxTurns: Int, maxCharacters: Int? = nil) {
        self.maxTurns = max(0, maxTurns)
        if let maxCharacters {
            self.maxCharacters = max(0, maxCharacters)
        }
        trimToLimits()
    }

    /// Clears all short-term memory turns.
    public mutating func clear() {
        turns.removeAll()
    }

    /// Builds OpenAI-compatible chat history messages (`user` / `assistant` pairs)
    /// within the configured turn window and character budget, preserving chronological order.
    public func buildContextMessages() -> [[String: Any]] {
        guard maxTurns > 0, maxCharacters > 0, !turns.isEmpty else {
            return []
        }

        var selected: [ConversationTurn] = []
        var usedCharacters = 0

        for turn in turns.reversed() {
            guard selected.count < maxTurns else { break }
            let turnChars = turn.characterCount
            // Always keep at least the latest turn if it fits or truncate if oversized?
            // If adding this turn exceeds budget and we already have at least one turn, stop.
            if usedCharacters + turnChars > maxCharacters {
                if selected.isEmpty {
                    let truncated = truncateTurn(turn, budget: maxCharacters)
                    selected.append(truncated)
                }
                break
            }
            selected.append(turn)
            usedCharacters += turnChars
        }

        selected.reverse()

        var messages: [[String: Any]] = []
        messages.reserveCapacity(selected.count * 2)
        for turn in selected {
            messages.append(["role": "user", "content": turn.userMessage])
            messages.append(["role": "assistant", "content": turn.assistantContextContent])
        }
        return messages
    }

    private mutating func trimToLimits() {
        if maxTurns == 0 {
            turns.removeAll()
            return
        }
        if turns.count > maxTurns {
            turns.removeFirst(turns.count - maxTurns)
        }
    }

    private func truncateTurn(_ turn: ConversationTurn, budget: Int) -> ConversationTurn {
        let halfBudget = max(1, budget / 2)
        let clippedUser = turn.userMessage.count > halfBudget
            ? String(turn.userMessage.prefix(halfBudget)) + "…"
            : turn.userMessage
        let remaining = max(1, budget - clippedUser.count)
        let assistantFull = turn.assistantContextContent
        let clippedAssistant = assistantFull.count > remaining
            ? String(assistantFull.prefix(remaining)) + "…"
            : assistantFull
        return ConversationTurn(
            userMessage: clippedUser,
            assistantMessage: clippedAssistant,
            actionSummaries: [],
            timestamp: turn.timestamp
        )
    }
}
