import Foundation
import Observation

// MARK: - Agent Configuration

public enum AgentMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case localNLU = "local"
    case openAICompatible = "openai"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .localNLU: return "本地智能解析（离线免 Key）"
        case .openAICompatible: return "大模型 Agent（OpenAI / DeepSeek / Ollama）"
        }
    }
}

public struct AgentSettings: Codable, Equatable, Sendable {
    public var mode: AgentMode
    public var baseURL: String
    public var apiKey: String
    public var model: String
    /// 短期上下文记忆保留的对话轮数（0 表示关闭短期记忆）
    public var shortTermMemoryTurns: Int

    public init(
        mode: AgentMode = .localNLU,
        baseURL: String = "https://api.deepseek.com/v1",
        apiKey: String = "",
        model: String = "deepseek-chat",
        shortTermMemoryTurns: Int = ConversationMemory.defaultMaxTurns
    ) {
        self.mode = mode
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.shortTermMemoryTurns = max(0, min(30, shortTermMemoryTurns))
    }

    private enum CodingKeys: String, CodingKey {
        case mode, baseURL, apiKey, model, shortTermMemoryTurns
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try container.decodeIfPresent(AgentMode.self, forKey: .mode) ?? .localNLU
        self.baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.deepseek.com/v1"
        self.apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? "deepseek-chat"
        let turns = try container.decodeIfPresent(Int.self, forKey: .shortTermMemoryTurns) ?? ConversationMemory.defaultMaxTurns
        self.shortTermMemoryTurns = max(0, min(30, turns))
    }

    private static let defaultsKey = "AlphaPre.AgentSettings.v1" // 保持历史键名以兼容既有用户设置

    public static func load() -> AgentSettings {
        var data = UserDefaults.standard.data(forKey: defaultsKey)
        // 从旧 Bundle ID（com.alphapre.timetable）的偏好域迁移一次历史设置
        if data == nil,
           let legacy = UserDefaults(suiteName: "com.alphapre.timetable")?.data(forKey: defaultsKey) {
            data = legacy
            UserDefaults.standard.set(legacy, forKey: defaultsKey)
        }
        guard let data,
              let decoded = try? JSONDecoder().decode(AgentSettings.self, from: data) else {
            return AgentSettings()
        }
        return decoded
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - Chat & Action Models

public enum AgentActionKind: String, Sendable {
    case query
    case added
    case updated
    case deleted
    case undone
    case info
}

public struct AgentActionRecord: Identifiable, Sendable {
    public let id = UUID()
    public let kind: AgentActionKind
    public let summary: String

    public init(kind: AgentActionKind, summary: String) {
        self.kind = kind
        self.summary = summary
    }
}

public struct AgentMessage: Identifiable, Sendable {
    public enum Role: Sendable {
        case user
        case assistant
    }

    public let id = UUID()
    public let role: Role
    public let text: String
    public let timestamp: Date
    public let actions: [AgentActionRecord]
    public let canUndo: Bool

    public init(
        role: Role,
        text: String,
        timestamp: Date = Date(),
        actions: [AgentActionRecord] = [],
        canUndo: Bool = false
    ) {
        self.role = role
        self.text = text
        self.timestamp = timestamp
        self.actions = actions
        self.canUndo = canUndo
    }
}

// MARK: - ScheduleAgent

@MainActor
@Observable
public final class ScheduleAgent {
    public typealias LLMTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public var messages: [AgentMessage] = []
    public var isProcessing: Bool = false
    public var settings: AgentSettings
    public private(set) var memory: ConversationMemory

    private let store: ScheduleStore
    private let llmTransport: LLMTransport

    public var memoryTurnCount: Int {
        memory.turnCount
    }

    public var memoryCapacity: Int {
        memory.maxTurns
    }

    public init(
        store: ScheduleStore,
        settings: AgentSettings = .load(),
        llmTransport: @escaping LLMTransport = { request in
            try await URLSession.shared.data(for: request)
        }
    ) {
        self.store = store
        self.settings = settings
        self.memory = ConversationMemory(maxTurns: settings.shortTermMemoryTurns)
        self.llmTransport = llmTransport
        self.messages = [
            AgentMessage(
                role: .assistant,
                text: "你好！我是你的日程助手，可以直接用自然语言帮你**增、删、改、查**课程与日程。\n\n试试对我说：\n• 「今天有什么课？」\n• 「每周三第3-4节在教A201加一节高等数学」\n• 「把深度学习原理改到周四第1-2节」\n• 「删除羽毛球锻炼」"
            )
        ]
    }

    public func updateSettings(_ newSettings: AgentSettings) {
        self.settings = newSettings
        self.memory.updateLimits(maxTurns: newSettings.shortTermMemoryTurns)
        newSettings.save()
    }

    public func clearHistory() {
        memory.clear()
        messages = [
            AgentMessage(
                role: .assistant,
                text: "对话与短期记忆已清空。你可以继续用自然语言管理日程安排。"
            )
        ]
    }

    @discardableResult
    public func send(_ input: String, referenceDate: Date = Date()) async -> AgentMessage {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AgentMessage(role: .assistant, text: "请输入日程指令。")
        }

        messages.append(AgentMessage(role: .user, text: trimmed))
        isProcessing = true
        defer { isProcessing = false }

        let reply: AgentMessage
        let memoryAssistantText: String
        if settings.mode == .openAICompatible,
           !settings.baseURL.trimmingCharacters(in: .whitespaces).isEmpty {
            do {
                reply = try await runLLMAgent(userInput: trimmed, referenceDate: referenceDate)
                memoryAssistantText = reply.text
            } catch {
                // Fallback gracefully to local NLU if network/API fails
                let fallback = runLocalNLU(userInput: trimmed, referenceDate: referenceDate)
                let note = "⚠️ 大模型调用失败（\(error.localizedDescription)），已自动切换为本地解析：\n\n"
                reply = AgentMessage(
                    role: .assistant,
                    text: note + fallback.text,
                    actions: fallback.actions,
                    canUndo: fallback.canUndo
                )
                memoryAssistantText = fallback.text
            }
        } else {
            reply = runLocalNLU(userInput: trimmed, referenceDate: referenceDate)
            memoryAssistantText = reply.text
        }

        messages.append(reply)
        memory.record(
            userMessage: trimmed,
            assistantMessage: memoryAssistantText,
            actionSummaries: reply.actions.map(\.summary),
            timestamp: referenceDate
        )
        return reply
    }

    // MARK: - Local Natural Language Engine (Offline CRUD)

    public func runLocalNLU(userInput: String, referenceDate: Date = Date()) -> AgentMessage {
        let text = normalizeInput(userInput)

        // 1. Undo intent
        if containsAny(text, ["撤销", "撤回", "恢复刚才", "undo"]) {
            if store.undo() {
                return AgentMessage(
                    role: .assistant,
                    text: "已撤销上一步日程变更。",
                    actions: [AgentActionRecord(kind: .undone, summary: "撤销上一次修改")]
                )
            } else {
                return AgentMessage(role: .assistant, text: "目前没有可以撤销的操作。")
            }
        }

        // 2. Determine intent: Delete / Update / Add / Query
        let intent = detectIntent(text)

        switch intent {
        case .delete:
            return handleLocalDelete(text: text, referenceDate: referenceDate)
        case .update:
            return handleLocalUpdate(text: text, referenceDate: referenceDate)
        case .add:
            return handleLocalAdd(text: text, referenceDate: referenceDate)
        case .query:
            return handleLocalQuery(text: text, referenceDate: referenceDate)
        }
    }

    private enum LocalIntent {
        case add, delete, update, query
    }

    private func detectIntent(_ text: String) -> LocalIntent {
        let lower = text.lowercased()
        let deleteKeywords = ["删除", "删掉", "删了", "取消", "移除", "去掉", "不要了", "delete ", "remove "]
        let updateKeywords = ["改到", "改为", "改成", "改名", "修改", "调整", "挪到", "移到", "换到", "换成", "更新", "update ", "move "]
        let addKeywords = ["添加", "新增", "加上", "加一节", "加个", "加节", "安排", "新建", "创建", "增加", "约一个", "排一节", "add ", "create "]
        let queryKeywords = ["有什么", "有哪些", "查一下", "查询", "看看", "列出", "显示", "下一节", "什么时候", "在哪", "几节", "课表", "日程", "安排吗", "有课吗", "?", "？"]

        if containsAny(lower, deleteKeywords) {
            return .delete
        }
        if containsAny(lower, updateKeywords) {
            return .update
        }
        if containsAny(lower, addKeywords) {
            return .add
        }
        if containsAny(lower, queryKeywords) {
            return .query
        }
        // Heuristic: if it has a weekday + slot range and no question words, user likely wants to add
        if parseWeekday(from: text, referenceDate: referenceDateNowFallback()) != nil &&
            parseSlotRange(from: text) != nil {
            return .add
        }
        return .query
    }

    private func referenceDateNowFallback() -> Date { Date() }

    // MARK: Local Query

    private func handleLocalQuery(text: String, referenceDate: Date) -> AgentMessage {
        let cal = Calendar.iso8601Monday

        // "下一节课是什么"
        if containsAny(text, ["下一节", "下节课", "下一个日程", "接下来"]) {
            if let next = store.nextUpcomingItem(from: referenceDate) {
                let status = next.isOngoing ? "正在进行" : "即将开始"
                let loc = next.item.location.isEmpty ? "" : " · 📍\(next.item.location)"
                let msg = "\(status)：**\(next.item.title)**（\(next.item.slotRangeText)，\(next.startTime)-\(next.endTime)\(loc)）"
                return AgentMessage(
                    role: .assistant,
                    text: msg,
                    actions: [AgentActionRecord(kind: .query, summary: "查询下一项日程")]
                )
            } else {
                return AgentMessage(
                    role: .assistant,
                    text: "今天接下来的时间没有更多日程安排了。",
                    actions: [AgentActionRecord(kind: .query, summary: "今日剩余日程为空")]
                )
            }
        }

        // Week filter
        let explicitWeek = parseSingleWeekNumber(from: text)
        let targetWeek = explicitWeek ?? store.selectedWeek

        // Weekday filter (today / tomorrow / 周X)
        let weekdayFilter = parseWeekday(from: text, referenceDate: referenceDate)
        let dayPart = parseDayPart(from: text)

        // All items query
        let wantsAll = containsAny(text, ["全部", "所有", "本周", "整周", "全周"]) && weekdayFilter == nil

        var candidates: [ScheduleItem]
        if let weekday = weekdayFilter {
            // If user asked about "今天/明天/后天", compute exact week for that date
            let queryWeek: Int
            if text.contains("今天") || text.contains("今日") {
                queryWeek = store.term.weekNumber(for: referenceDate, calendar: cal)
            } else if text.contains("明天") || text.contains("明日") {
                let tomorrow = cal.date(byAdding: .day, value: 1, to: referenceDate) ?? referenceDate
                queryWeek = store.term.weekNumber(for: tomorrow, calendar: cal)
            } else if text.contains("后天") {
                let dayAfter = cal.date(byAdding: .day, value: 2, to: referenceDate) ?? referenceDate
                queryWeek = store.term.weekNumber(for: dayAfter, calendar: cal)
            } else {
                queryWeek = targetWeek
            }
            candidates = store.items(forWeek: queryWeek, weekday: weekday)
        } else if wantsAll || explicitWeek != nil {
            candidates = store.items(forWeek: targetWeek)
        } else {
            // Try keyword search across all items
            let keyword = extractQueryKeyword(from: text)
            if !keyword.isEmpty {
                candidates = store.items.filter { item in
                    item.title.localizedCaseInsensitiveContains(keyword) ||
                    item.location.localizedCaseInsensitiveContains(keyword) ||
                    item.notes.localizedCaseInsensitiveContains(keyword)
                }.sorted { ($0.weekday, $0.startSlot) < ($1.weekday, $1.startSlot) }
            } else {
                candidates = store.items(forWeek: targetWeek)
            }
        }

        // Apply dayPart filter (上午 / 下午 / 晚上)
        if let range = dayPart {
            candidates = candidates.filter { $0.startSlot <= range.upperBound && $0.endSlot >= range.lowerBound }
        }

        if candidates.isEmpty {
            return AgentMessage(
                role: .assistant,
                text: "没有找到符合条件的日程安排。",
                actions: [AgentActionRecord(kind: .query, summary: "查询结果：0 项")]
            )
        }

        let lines = candidates.map { item -> String in
            let timeStr = store.timeRangeText(for: item)
            let loc = item.location.isEmpty ? "" : " · 📍\(item.location)"
            let rule = item.weekRule == .all ? "" : " [\(item.weekRule.displayText)]"
            return "• **\(item.title)** — \(item.weekdayName) \(item.slotRangeText)（\(timeStr)）\(loc)\(rule)"
        }

        let header = "共找到 **\(candidates.count)** 项日程："
        return AgentMessage(
            role: .assistant,
            text: header + "\n" + lines.joined(separator: "\n"),
            actions: [AgentActionRecord(kind: .query, summary: "找到 \(candidates.count) 项日程")]
        )
    }

    // MARK: Local Add

    private func handleLocalAdd(text: String, referenceDate: Date) -> AgentMessage {
        let weekday = parseWeekday(from: text, referenceDate: referenceDate)
            ?? Calendar.iso8601Monday.mondayBasedWeekday(for: referenceDate)

        var slotRange = parseSlotRange(from: text)
        if slotRange == nil, let clockRange = parseClockRange(from: text) {
            let startIdx = store.nearestSlotIndex(forMinutes: clockRange.start, isEnd: false)
            let endIdx = max(startIdx, store.nearestSlotIndex(forMinutes: clockRange.end, isEnd: true))
            slotRange = (startIdx, endIdx)
        }
        if slotRange == nil, let part = parseDayPart(from: text) {
            slotRange = (part.lowerBound, min(part.lowerBound + 1, part.upperBound))
        }
        let finalSlots = slotRange ?? (1, 2)

        let weekRule = parseWeekRule(from: text, referenceDate: referenceDate)
        let location = parseLocation(from: text) ?? ""
        let notes = parseNotes(from: text) ?? ""
        let color = parseColor(from: text) ?? pickNextColor()
        let title = extractAddTitle(from: text, location: location, notes: notes)

        guard !title.isEmpty else {
            return AgentMessage(
                role: .assistant,
                text: "我识别到了时间（\(ScheduleItem.weekdayName(for: weekday)) 第\(finalSlots.0)-\(finalSlots.1)节），但没有识别出日程名称。你可以这样说：「每周三第3-4节在教A201加一节高等数学」。"
            )
        }

        let newItem = ScheduleItem(
            title: title,
            location: location,
            notes: notes,
            color: color,
            weekday: weekday,
            startSlot: finalSlots.0,
            endSlot: finalSlots.1,
            weekRule: weekRule
        )

        let conflicts = store.conflicts(for: newItem)
        store.addItem(newItem)

        var reply = "已添加日程：**\(newItem.title)**\n• 时间：\(newItem.weekdayName) \(newItem.slotRangeText)（\(store.timeRangeText(for: newItem))）· \(newItem.weekRule.displayText)"
        if !newItem.location.isEmpty {
            reply += "\n• 地点：\(newItem.location)"
        }
        if !newItem.notes.isEmpty {
            reply += "\n• 备注：\(newItem.notes)"
        }
        if !conflicts.isEmpty {
            let names = conflicts.map { "\($0.title)（\($0.slotRangeText)）" }.joined(separator: "、")
            reply += "\n\n⚠️ 注意：该时段与现有日程冲突：\(names)"
        }

        return AgentMessage(
            role: .assistant,
            text: reply,
            actions: [AgentActionRecord(kind: .added, summary: "新增「\(newItem.title)」\(newItem.weekdayName) \(newItem.slotRangeText)")],
            canUndo: true
        )
    }

    // MARK: Local Update

    private func handleLocalUpdate(text: String, referenceDate: Date) -> AgentMessage {
        // Split around update pivot words so target identification and new values don't collide
        let pivotPatterns = ["改名为", "改名成", "改名", "改到", "改为", "改成", "调整到", "调整为", "挪到", "移到", "换到", "换成", "修改为", "更新为"]
        var targetPart = text
        var changePart = text
        var isRename = false
        let isLocationChange = text.contains("地点") || text.contains("教室") || text.contains("位置")

        for pivot in pivotPatterns {
            if let range = text.range(of: pivot) {
                targetPart = String(text[..<range.lowerBound])
                changePart = String(text[range.upperBound...])
                if pivot.contains("改名") { isRename = true }
                break
            }
        }

        let matches = findMatchingItems(in: targetPart, referenceDate: referenceDate)
        if matches.isEmpty {
            return AgentMessage(
                role: .assistant,
                text: "没有找到需要修改的日程。请确认课程或日程名称，例如：「把深度学习原理改到周四第1-2节」。"
            )
        }
        if matches.count > 1 {
            let list = matches.map { "• \($0.title)（\($0.weekdayName) \($0.slotRangeText)）" }.joined(separator: "\n")
            return AgentMessage(
                role: .assistant,
                text: "找到多个匹配的日程，请补充星期或完整名称以明确要修改哪一项：\n\(list)"
            )
        }

        var updated = matches[0]
        var changes: [String] = []

        if isRename {
            let newName = cleanFragment(changePart)
            if !newName.isEmpty {
                updated.title = newName
                changes.append("名称 → \(newName)")
            }
        } else if isLocationChange {
            let newLoc = parseLocation(from: changePart) ?? cleanFragment(changePart)
            if !newLoc.isEmpty {
                updated.location = newLoc
                changes.append("地点 → \(newLoc)")
            }
        } else {
            if let newWeekday = parseWeekday(from: changePart, referenceDate: referenceDate) {
                updated.weekday = newWeekday
                changes.append("星期 → \(ScheduleItem.weekdayName(for: newWeekday))")
            }
            if let newSlots = parseSlotRange(from: changePart) {
                updated.startSlot = newSlots.0
                updated.endSlot = newSlots.1
                changes.append("节次 → \(updated.slotRangeText)")
            } else if let clockRange = parseClockRange(from: changePart) {
                let s = store.nearestSlotIndex(forMinutes: clockRange.start, isEnd: false)
                let e = max(s, store.nearestSlotIndex(forMinutes: clockRange.end, isEnd: true))
                updated.startSlot = s
                updated.endSlot = e
                changes.append("节次 → \(updated.slotRangeText)")
            }
            if hasExplicitWeekRule(in: changePart) {
                updated.weekRule = parseWeekRule(from: changePart, referenceDate: referenceDate)
                changes.append("周次 → \(updated.weekRule.displayText)")
            }
            if let newLoc = parseLocation(from: changePart), !newLoc.isEmpty {
                updated.location = newLoc
                changes.append("地点 → \(newLoc)")
            }
            if let newColor = parseColor(from: changePart) {
                updated.color = newColor
                changes.append("颜色 → \(newColor.displayName)")
            }
            if let newNotes = parseNotes(from: changePart), !newNotes.isEmpty {
                updated.notes = newNotes
                changes.append("备注 → \(newNotes)")
            }
        }

        guard !changes.isEmpty else {
            return AgentMessage(
                role: .assistant,
                text: "已定位到「\(updated.title)」，但未识别出要修改的内容（支持修改星期、节次、地点、周次、名称或颜色）。"
            )
        }

        let conflicts = store.conflicts(for: updated, excludingID: updated.id)
        store.updateItem(updated)

        var reply = "已更新日程：**\(updated.title)**\n• 变更：\(changes.joined(separator: "，"))\n• 当前安排：\(updated.weekdayName) \(updated.slotRangeText)（\(store.timeRangeText(for: updated))）· \(updated.weekRule.displayText)"
        if !updated.location.isEmpty {
            reply += " · 📍\(updated.location)"
        }
        if !conflicts.isEmpty {
            let names = conflicts.map { $0.title }.joined(separator: "、")
            reply += "\n\n⚠️ 注意：调整后与 \(names) 存在时间冲突。"
        }

        return AgentMessage(
            role: .assistant,
            text: reply,
            actions: [AgentActionRecord(kind: .updated, summary: "修改「\(updated.title)」：\(changes.joined(separator: "，"))")],
            canUndo: true
        )
    }

    // MARK: Local Delete

    private func handleLocalDelete(text: String, referenceDate: Date) -> AgentMessage {
        let matches = findMatchingItems(in: text, referenceDate: referenceDate)
        if matches.isEmpty {
            return AgentMessage(
                role: .assistant,
                text: "没有找到要删除的日程。请提供日程名称或星期节次，例如：「删除羽毛球锻炼」或「取消周三第5-6节的课」。"
            )
        }
        if matches.count > 1 && !containsAny(text, ["全部", "所有", "都删"]) {
            let list = matches.map { "• \($0.title)（\($0.weekdayName) \($0.slotRangeText)）" }.joined(separator: "\n")
            return AgentMessage(
                role: .assistant,
                text: "找到多个匹配的日程，请明确要删除哪一项（或说「全部删除」）：\n\(list)"
            )
        }

        var deletedTitles: [String] = []
        for item in matches {
            if let removed = store.deleteItem(id: item.id) {
                deletedTitles.append("「\(removed.title)」（\(removed.weekdayName) \(removed.slotRangeText)）")
            }
        }

        return AgentMessage(
            role: .assistant,
            text: "已删除日程：\(deletedTitles.joined(separator: "、"))。",
            actions: [AgentActionRecord(kind: .deleted, summary: "删除 \(deletedTitles.joined(separator: "、"))")],
            canUndo: true
        )
    }

    // MARK: - OpenAI-Compatible Tool-Calling Agent

    private func runLLMAgent(userInput: String, referenceDate: Date) async throws -> AgentMessage {
        let base = settings.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let endpoint = URL(string: "\(base)/chat/completions") else {
            throw NSError(domain: "ScheduleAgent", code: 1, userInfo: [NSLocalizedDescriptionKey: "无效的 Base URL"])
        }

        let cal = Calendar.iso8601Monday
        let todayDateStr = TermConfig.formatISODate(referenceDate, calendar: cal)
        let todayWeekday = cal.mondayBasedWeekday(for: referenceDate)
        let currentWeek = store.term.weekNumber(for: referenceDate, calendar: cal)
        let termStartStr = TermConfig.formatISODate(store.term.startDate, calendar: cal)
        let termEndStr = TermConfig.formatISODate(store.term.endDate, calendar: cal)

        let scheduleSummary = store.items.map { item -> String in
            var parts = [
                "id=\(item.id.uuidString)",
                "title=\(item.title)",
                "weekday=\(item.weekday)(\(item.weekdayName))",
                "slots=\(item.startSlot)-\(item.endSlot)",
                "weekRule=\(item.weekRule.displayText)"
            ]
            if case .custom(let weeks) = item.weekRule {
                let unique = Array(Set(weeks)).sorted()
                if unique.count == 1, let singleWeek = unique.first {
                    let exactDate = store.term.date(forWeek: singleWeek, weekday: item.weekday, calendar: cal)
                    parts.append("date=\(TermConfig.formatISODate(exactDate, calendar: cal))")
                }
            }
            if !item.location.isEmpty { parts.append("location=\(item.location)") }
            if !item.notes.isEmpty { parts.append("notes=\(item.notes)") }
            return parts.joined(separator: " | ")
        }.joined(separator: "\n")

        let slotsSummary = store.timeSlots.map { "第\($0.index)节:\($0.startTime)-\($0.endTime)" }.joined(separator: ", ")

        let systemPrompt = """
        你是 GG日程 课程表日程助手。用简洁友好的中文回复用户。
        当前信息：
        - 今天日期：\(todayDateStr)（第 \(currentWeek) 周，\(ScheduleItem.weekdayName(for: todayWeekday))，weekday=\(todayWeekday)）
        - 学期范围：第 1 周（\(termStartStr)）至 第 \(store.term.totalWeeks) 周（\(termEndStr)），共 \(store.term.totalWeeks) 周
        - 节次时间表：\(slotsSummary)
        - 现有全部日程：
        \(scheduleSummary.isEmpty ? "(空)" : scheduleSummary)

        请优先调用工具来完成日程的增删改查。
        日期处理规则（非常重要）：
        - 当用户提到具体日期（如「1.1号」「1月1号」「12月24日」「2027-01-01」「明天」「后天」「下周三」等）时，**必须**在工具参数中传入 `date`（如 `YYYY-MM-DD` 或用户所说的 `M月D日`/`M.D`），由工具精确换算周次和星期；**禁止**自行心算或猜测「第几周星期几」，也不要让用户手动换算。
        - 跨年判断：若用户只说月日（如在 12 月说「1.1号」「1月1日」），请结合当前日期 \(todayDateStr) 与学期范围（\(termStartStr) 至 \(termEndStr)）判断正确年份（例如 12 月时的 1 月 1 日属于次年），并直接传入 `date`。
        - 只有当用户明确表示周期性安排（如「每周三」「单周周四」）时，才使用 `weekday`（1=周一…7=周日）和 `week_rule`（all / odd / even / custom:1,2,3）。
        - 当需要仅删除某一具体日期的周期性日程时，在 `delete_schedule` 中传入 `date`（可同时传 `id` 或 `keyword`）；当需要仅调整某一具体日期的周期性日程到另一日期或时段时，在 `update_schedule` 中传入 `source_date` 与新的 `date`/节次。
        - 回复用户时，若本次操作针对具体日期，请以工具返回的具体日期（如 `2027-01-01`）为主进行说明，简洁直观。
        - 对话历史中包含最近的短期上下文记忆，请结合上下文理解用户的指代（如「它」「刚才那节课」「改到周四」等）与多轮追问。
        """

        let tools: [[String: Any]] = [
            [
                "type": "function",
                "function": [
                    "name": "query_schedules",
                    "description": "按具体日期、周次、星期或关键词查询日程",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "date": ["type": "string", "description": "具体日期，格式 YYYY-MM-DD（可选，传入后自动换算为对应周次与星期）"],
                            "week": ["type": "integer", "description": "第几周（可选）"],
                            "weekday": ["type": "integer", "description": "星期几 1-7（可选）"],
                            "keyword": ["type": "string", "description": "标题/地点/备注关键词（可选）"]
                        ]
                    ]
                ]
            ],
            [
                "type": "function",
                "function": [
                    "name": "add_schedule",
                    "description": "新增一条课程或日程（支持按具体日期添加单日日程，或按星期+周次规则添加周期日程）",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "title": ["type": "string", "description": "课程或日程标题"],
                            "date": ["type": "string", "description": "具体日期，格式 YYYY-MM-DD（可选；用于单日日程，传入后自动换算 weekday 与对应周次）"],
                            "weekday": ["type": "integer", "description": "星期几 1(周一) 到 7(周日)（未传 date 时必填）"],
                            "start_slot": ["type": "integer", "description": "开始节次，如 1"],
                            "end_slot": ["type": "integer", "description": "结束节次，如 2"],
                            "location": ["type": "string", "description": "地点（可选）"],
                            "notes": ["type": "string", "description": "备注（可选）"],
                            "week_rule": ["type": "string", "description": "all / odd / even / custom:1,2,3（传入 date 时默认仅该日期所在周）"]
                        ],
                        "required": ["title", "start_slot", "end_slot"]
                    ]
                ]
            ],
            [
                "type": "function",
                "function": [
                    "name": "update_schedule",
                    "description": "修改已有日程的属性，或将日程（或周期性日程的某一天）调整到指定具体日期",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "id": ["type": "string", "description": "现有日程的 UUID（优先填写；未填时可结合 source_date 与 keyword 定位）"],
                            "source_date": ["type": "string", "description": "原日程所在具体日期 YYYY-MM-DD（可选；用于定位该日日程，或仅调整周期性日程在那一天的单次安排）"],
                            "keyword": ["type": "string", "description": "当未提供 id 时，配合 source_date 按标题/地点关键词定位日程（可选）"],
                            "date": ["type": "string", "description": "目标具体日期 YYYY-MM-DD（可选；传入后自动更新 weekday 与周次为该具体日期）"],
                            "title": ["type": "string"],
                            "weekday": ["type": "integer"],
                            "start_slot": ["type": "integer"],
                            "end_slot": ["type": "integer"],
                            "location": ["type": "string"],
                            "notes": ["type": "string"],
                            "week_rule": ["type": "string", "description": "all / odd / even / custom:1,2,3"]
                        ]
                    ]
                ]
            ],
            [
                "type": "function",
                "function": [
                    "name": "delete_schedule",
                    "description": "删除日程，或取消某一具体日期的日程安排",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "id": ["type": "string", "description": "要删除的日程 UUID（可选；未填时可结合 date 与 keyword 定位）"],
                            "date": ["type": "string", "description": "具体日期 YYYY-MM-DD（可选；若目标为周期性日程，传入 date 仅取消该日期当次安排而不影响其他周次）"],
                            "keyword": ["type": "string", "description": "标题/地点关键词（可选，配合 date 使用）"]
                        ]
                    ]
                ]
            ]
        ]

        var chatMessages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        chatMessages.append(contentsOf: memory.buildContextMessages())
        chatMessages.append(["role": "user", "content": userInput])

        var recordedActions: [AgentActionRecord] = []
        var mutated = false

        for _ in 0..<4 {
            let body: [String: Any] = [
                "model": settings.model,
                "messages": chatMessages,
                "tools": tools,
                "tool_choice": "auto"
            ]

            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !settings.apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
                request.setValue("Bearer \(settings.apiKey.trimmingCharacters(in: .whitespaces))", forHTTPHeaderField: "Authorization")
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.timeoutInterval = 30

            let (data, response) = try await llmTransport(request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let errBody = String(data: data, encoding: .utf8) ?? ""
                throw NSError(domain: "ScheduleAgent", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(errBody.prefix(120))"])
            }

            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let message = first["message"] as? [String: Any] else {
                throw NSError(domain: "ScheduleAgent", code: 2, userInfo: [NSLocalizedDescriptionKey: "模型响应格式异常"])
            }

            if let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                chatMessages.append(message)
                for call in toolCalls {
                    let callID = call["id"] as? String ?? UUID().uuidString
                    let fn = call["function"] as? [String: Any] ?? [:]
                    let name = fn["name"] as? String ?? ""
                    let argsStr = fn["arguments"] as? String ?? "{}"
                    let args = (try? JSONSerialization.jsonObject(with: Data(argsStr.utf8)) as? [String: Any]) ?? [:]

                    let (toolOutput, action, didMutate) = executeTool(name: name, args: args, referenceDate: referenceDate)
                    if let action { recordedActions.append(action) }
                    if didMutate { mutated = true }

                    chatMessages.append([
                        "role": "tool",
                        "tool_call_id": callID,
                        "content": toolOutput
                    ])
                }
                continue
            }

            let content = (message["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "已完成处理。"
            return AgentMessage(role: .assistant, text: content, actions: recordedActions, canUndo: mutated)
        }

        return AgentMessage(role: .assistant, text: "操作已执行。", actions: recordedActions, canUndo: mutated)
    }

    private struct ResolvedToolDate {
        let date: Date
        let formatted: String
        let week: Int
        let weekday: Int

        var label: String {
            "\(formatted)（第\(week)周 \(ScheduleItem.weekdayName(for: weekday))）"
        }
    }

    private enum ToolDateResolution {
        case success(ResolvedToolDate)
        case failure(String)
    }

    private func resolveToolDate(
        _ raw: String,
        referenceDate: Date,
        calendar: Calendar = .iso8601Monday
    ) -> ToolDateResolution {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = TermConfig.parseISODate(trimmed, referenceDate: referenceDate, term: store.term, calendar: calendar) else {
            return .failure("无法识别日期「\(trimmed)」，请使用 YYYY-MM-DD 或 M月D日 格式。")
        }
        let formatted = TermConfig.formatISODate(parsed, calendar: calendar)
        guard let resolved = store.term.resolveDate(parsed, calendar: calendar) else {
            let startStr = TermConfig.formatISODate(store.term.startDate, calendar: calendar)
            let endStr = TermConfig.formatISODate(store.term.endDate, calendar: calendar)
            return .failure("日期 \(formatted) 超出当前学期范围（\(startStr) 至 \(endStr)，共 \(store.term.totalWeeks) 周）。")
        }
        return .success(ResolvedToolDate(date: parsed, formatted: formatted, week: resolved.week, weekday: resolved.weekday))
    }

    private func executeTool(name: String, args: [String: Any], referenceDate: Date) -> (String, AgentActionRecord?, Bool) {
        let cal = Calendar.iso8601Monday

        switch name {
        case "query_schedules":
            let keyword = (args["keyword"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var result: [ScheduleItem]
            var datePrefix: String?

            if let dateStr = (args["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !dateStr.isEmpty {
                switch resolveToolDate(dateStr, referenceDate: referenceDate, calendar: cal) {
                case .failure(let message):
                    return (message, AgentActionRecord(kind: .query, summary: "查询日期日程失败"), false)
                case .success(let resolved):
                    result = store.items(forWeek: resolved.week, weekday: resolved.weekday)
                    datePrefix = resolved.label
                }
            } else {
                let week = args["week"] as? Int
                let weekday = args["weekday"] as? Int
                result = week != nil ? store.items(forWeek: week!, weekday: weekday) : store.items.filter { weekday == nil || $0.weekday == weekday }
            }

            if !keyword.isEmpty {
                result = result.filter {
                    $0.title.localizedCaseInsensitiveContains(keyword) ||
                    $0.location.localizedCaseInsensitiveContains(keyword) ||
                    $0.notes.localizedCaseInsensitiveContains(keyword)
                }
            }

            let summary = result.map { "\($0.title) (\($0.weekdayName) \($0.slotRangeText), \($0.location), \($0.weekRule.displayText), id=\($0.id.uuidString))" }.joined(separator: "; ")
            if let datePrefix {
                let output = summary.isEmpty ? "\(datePrefix) 没有安排日程" : "\(datePrefix) 的日程：\(summary)"
                return (output, AgentActionRecord(kind: .query, summary: "查询 \(datePrefix) 到 \(result.count) 项日程"), false)
            }
            return (summary.isEmpty ? "未找到日程" : summary, AgentActionRecord(kind: .query, summary: "查询到 \(result.count) 项日程"), false)

        case "add_schedule":
            guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let startSlot = args["start_slot"] as? Int,
                  let endSlot = args["end_slot"] as? Int else {
                return ("参数不足：请提供 title、start_slot、end_slot", nil, false)
            }

            let location = args["location"] as? String ?? ""
            let notes = args["notes"] as? String ?? ""
            let explicitRuleStr = (args["week_rule"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            let finalWeekday: Int
            let finalRule: WeekRule
            var dateTag: String?

            if let dateStr = (args["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !dateStr.isEmpty {
                switch resolveToolDate(dateStr, referenceDate: referenceDate, calendar: cal) {
                case .failure(let message):
                    return (message, nil, false)
                case .success(let resolved):
                    finalWeekday = resolved.weekday
                    if let explicitRuleStr, !explicitRuleStr.isEmpty {
                        finalRule = parseToolWeekRule(explicitRuleStr)
                    } else {
                        finalRule = .custom([resolved.week])
                    }
                    dateTag = resolved.formatted
                }
            } else if let weekday = args["weekday"] as? Int {
                finalWeekday = weekday
                finalRule = parseToolWeekRule(explicitRuleStr)
            } else {
                return ("参数不足：请提供具体日期 date（YYYY-MM-DD）或星期 weekday（1-7）", nil, false)
            }

            let item = ScheduleItem(
                title: title,
                location: location,
                notes: notes,
                color: pickNextColor(),
                weekday: finalWeekday,
                startSlot: startSlot,
                endSlot: endSlot,
                weekRule: finalRule
            )
            let conflicts = store.conflicts(for: item)
            store.addItem(item)

            let whenLabel = dateTag.map { "\($0) \(item.weekdayName)" } ?? item.weekdayName
            var output = "已新增 \(item.title)（\(whenLabel) \(item.slotRangeText)，\(item.weekRule.displayText)）, id=\(item.id.uuidString)"
            if !conflicts.isEmpty {
                let conflictNames = conflicts.map { "\($0.title)(\($0.slotRangeText))" }.joined(separator: "、")
                output += "；注意存在时间冲突：\(conflictNames)"
            }
            return (output, AgentActionRecord(kind: .added, summary: "新增「\(item.title)」\(whenLabel) \(item.slotRangeText)"), true)

        case "update_schedule":
            let keyword = (args["keyword"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sourceDateStr = (args["source_date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var resolvedSourceDate: ResolvedToolDate?

            if let sourceDateStr, !sourceDateStr.isEmpty {
                switch resolveToolDate(sourceDateStr, referenceDate: referenceDate, calendar: cal) {
                case .failure(let message):
                    return (message, nil, false)
                case .success(let resolved):
                    resolvedSourceDate = resolved
                }
            }

            var targetItem: ScheduleItem?
            if let idStr = (args["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !idStr.isEmpty {
                guard let uuid = UUID(uuidString: idStr),
                      let found = store.items.first(where: { $0.id == uuid }) else {
                    return ("未找到对应 ID 的日程", nil, false)
                }
                targetItem = found
            } else if let source = resolvedSourceDate {
                var matches = store.items(forWeek: source.week, weekday: source.weekday)
                if !keyword.isEmpty {
                    matches = matches.filter {
                        $0.title.localizedCaseInsensitiveContains(keyword) ||
                        $0.location.localizedCaseInsensitiveContains(keyword) ||
                        $0.notes.localizedCaseInsensitiveContains(keyword)
                    }
                }
                if matches.isEmpty {
                    return ("未找到 \(source.label) 的匹配日程", nil, false)
                }
                if matches.count > 1 {
                    let list = matches.map { "\($0.title) (\($0.slotRangeText), id=\($0.id.uuidString))" }.joined(separator: "; ")
                    return ("\(source.label) 匹配到多个日程，请指定 id：\(list)", nil, false)
                }
                targetItem = matches[0]
            } else {
                return ("参数不足：请提供日程 id，或提供 source_date（配合 keyword）", nil, false)
            }

            guard var existing = targetItem else {
                return ("未找到要修改的日程", nil, false)
            }

            let targetDateStr = (args["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var resolvedTargetDate: ResolvedToolDate?
            if let targetDateStr, !targetDateStr.isEmpty {
                switch resolveToolDate(targetDateStr, referenceDate: referenceDate, calendar: cal) {
                case .failure(let message):
                    return (message, nil, false)
                case .success(let resolved):
                    resolvedTargetDate = resolved
                }
            }

            let activeWeeks = store.term.activeWeeks(for: existing.weekRule)
            let shouldSplitSingleOccurrence: Bool = {
                guard let source = resolvedSourceDate, activeWeeks.count > 1 else { return false }
                return existing.weekday == source.weekday && existing.weekRule.matches(week: source.week)
            }()

            if shouldSplitSingleOccurrence, let source = resolvedSourceDate {
                var moved = ScheduleItem(
                    title: existing.title,
                    location: existing.location,
                    notes: existing.notes,
                    color: existing.color,
                    weekday: resolvedTargetDate?.weekday ?? (args["weekday"] as? Int) ?? existing.weekday,
                    startSlot: (args["start_slot"] as? Int) ?? existing.startSlot,
                    endSlot: (args["end_slot"] as? Int) ?? existing.endSlot,
                    weekRule: resolvedTargetDate.map { .custom([$0.week]) } ?? .custom([source.week])
                )
                if let title = args["title"] as? String, !title.isEmpty { moved.title = title }
                if let loc = args["location"] as? String { moved.location = loc }
                if let notes = args["notes"] as? String { moved.notes = notes }
                if let ruleStr = (args["week_rule"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !ruleStr.isEmpty {
                    moved.weekRule = parseToolWeekRule(ruleStr)
                }

                let conflicts = store.conflicts(for: moved, excludingID: existing.id)
                _ = store.rescheduleSingleOccurrence(id: existing.id, fromWeek: source.week, newItem: moved)

                let destLabel = resolvedTargetDate?.label ?? "\(moved.weekdayName) \(moved.slotRangeText)"
                var output = "已将 \(source.formatted) 的「\(moved.title)」单次调整至 \(destLabel) \(moved.slotRangeText)（其他周次保留）, new_id=\(moved.id.uuidString)"
                if !conflicts.isEmpty {
                    let conflictNames = conflicts.map { $0.title }.joined(separator: "、")
                    output += "；注意存在时间冲突：\(conflictNames)"
                }
                return (output, AgentActionRecord(kind: .updated, summary: "调整 \(source.formatted)「\(moved.title)」至 \(resolvedTargetDate?.formatted ?? moved.weekdayName)"), true)
            }

            if let title = args["title"] as? String, !title.isEmpty { existing.title = title }
            if let resolved = resolvedTargetDate {
                existing.weekday = resolved.weekday
                if let ruleStr = (args["week_rule"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !ruleStr.isEmpty {
                    existing.weekRule = parseToolWeekRule(ruleStr)
                } else {
                    existing.weekRule = .custom([resolved.week])
                }
            } else {
                if let weekday = args["weekday"] as? Int { existing.weekday = weekday }
                if let ruleStr = (args["week_rule"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !ruleStr.isEmpty {
                    existing.weekRule = parseToolWeekRule(ruleStr)
                }
            }
            if let start = args["start_slot"] as? Int { existing.startSlot = start }
            if let end = args["end_slot"] as? Int { existing.endSlot = end }
            if let loc = args["location"] as? String { existing.location = loc }
            if let notes = args["notes"] as? String { existing.notes = notes }

            let conflicts = store.conflicts(for: existing, excludingID: existing.id)
            store.updateItem(existing)

            let destLabel = resolvedTargetDate?.label ?? "\(existing.weekdayName) \(existing.slotRangeText)"
            var output = "已更新 \(existing.title)（\(destLabel) \(existing.slotRangeText)，\(existing.weekRule.displayText)）"
            if !conflicts.isEmpty {
                let conflictNames = conflicts.map { $0.title }.joined(separator: "、")
                output += "；注意存在时间冲突：\(conflictNames)"
            }
            return (output, AgentActionRecord(kind: .updated, summary: "修改「\(existing.title)」"), true)

        case "delete_schedule":
            let keyword = (args["keyword"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let dateStr = (args["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var resolvedDate: ResolvedToolDate?

            if let dateStr, !dateStr.isEmpty {
                switch resolveToolDate(dateStr, referenceDate: referenceDate, calendar: cal) {
                case .failure(let message):
                    return (message, nil, false)
                case .success(let resolved):
                    resolvedDate = resolved
                }
            }

            if let idStr = (args["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !idStr.isEmpty {
                guard let uuid = UUID(uuidString: idStr),
                      var existing = store.items.first(where: { $0.id == uuid }) else {
                    return ("未找到要删除的日程", nil, false)
                }

                if let resolved = resolvedDate {
                    guard existing.weekday == resolved.weekday, existing.weekRule.matches(week: resolved.week) else {
                        return ("日程「\(existing.title)」在 \(resolved.label) 并未安排。", nil, false)
                    }
                    let remaining = store.term.activeWeeks(for: existing.weekRule).filter { $0 != resolved.week }
                    if remaining.isEmpty {
                        _ = store.deleteItem(id: existing.id)
                        return ("已删除 \(resolved.formatted) 的 \(existing.title)", AgentActionRecord(kind: .deleted, summary: "删除 \(resolved.formatted)「\(existing.title)」"), true)
                    } else {
                        existing.weekRule = .custom(remaining)
                        store.updateItem(existing)
                        return ("已取消 \(resolved.label) 的 \(existing.title)（其他周次保留）", AgentActionRecord(kind: .deleted, summary: "取消 \(resolved.formatted)「\(existing.title)」"), true)
                    }
                }

                guard let removed = store.deleteItem(id: uuid) else {
                    return ("未找到要删除的日程", nil, false)
                }
                return ("已删除 \(removed.title)", AgentActionRecord(kind: .deleted, summary: "删除「\(removed.title)」"), true)
            }

            if let resolved = resolvedDate {
                var matches = store.items(forWeek: resolved.week, weekday: resolved.weekday)
                if !keyword.isEmpty {
                    matches = matches.filter {
                        $0.title.localizedCaseInsensitiveContains(keyword) ||
                        $0.location.localizedCaseInsensitiveContains(keyword) ||
                        $0.notes.localizedCaseInsensitiveContains(keyword)
                    }
                }
                if matches.isEmpty {
                    return ("未找到 \(resolved.label) 的匹配日程", nil, false)
                }
                if matches.count > 1 {
                    let list = matches.map { "\($0.title) (\($0.slotRangeText), id=\($0.id.uuidString))" }.joined(separator: "; ")
                    return ("\(resolved.label) 匹配到多个日程，请指定要删除的 id：\(list)", nil, false)
                }

                var target = matches[0]
                let remaining = store.term.activeWeeks(for: target.weekRule).filter { $0 != resolved.week }
                if remaining.isEmpty {
                    _ = store.deleteItem(id: target.id)
                    return ("已删除 \(resolved.formatted) 的 \(target.title)", AgentActionRecord(kind: .deleted, summary: "删除 \(resolved.formatted)「\(target.title)」"), true)
                } else {
                    target.weekRule = .custom(remaining)
                    store.updateItem(target)
                    return ("已取消 \(resolved.label) 的 \(target.title)（其他周次保留）", AgentActionRecord(kind: .deleted, summary: "取消 \(resolved.formatted)「\(target.title)」"), true)
                }
            }

            return ("参数不足：请提供要删除的日程 id 或具体日期 date", nil, false)

        default:
            return ("未知工具 \(name)", nil, false)
        }
    }

    private func parseToolWeekRule(_ raw: String?) -> WeekRule {
        guard let raw = raw?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) else { return .all }
        if raw == "odd" { return .odd }
        if raw == "even" { return .even }
        if raw.hasPrefix("custom:") {
            let nums = raw.dropFirst("custom:".count).split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if !nums.isEmpty { return .custom(nums) }
        }
        return .all
    }

    // MARK: - Parsing Helpers

    private func normalizeInput(_ raw: String) -> String {
        raw.replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "。", with: "")
            .replacingOccurrences(of: "～", with: "-")
            .replacingOccurrences(of: "~", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func containsAny(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { text.contains($0) }
    }

    private func findMatchingItems(in text: String, referenceDate: Date) -> [ScheduleItem] {
        // 1. Direct title match (longest title first)
        let sortedByTitleLen = store.items.sorted { $0.title.count > $1.title.count }
        let titleHits = sortedByTitleLen.filter { item in
            text.localizedCaseInsensitiveContains(item.title)
        }
        if !titleHits.isEmpty {
            return refineMatches(titleHits, with: text, referenceDate: referenceDate)
        }

        // 2. Partial fuzzy keyword match
        let cleaned = extractTargetKeyword(from: text)
        if cleaned.count >= 2 {
            let partialHits = store.items.filter { item in
                item.title.localizedCaseInsensitiveContains(cleaned) ||
                cleaned.localizedCaseInsensitiveContains(item.title)
            }
            if !partialHits.isEmpty {
                return refineMatches(partialHits, with: text, referenceDate: referenceDate)
            }
        }

        // 3. Match by weekday + slot/dayPart
        if let weekday = parseWeekday(from: text, referenceDate: referenceDate) {
            var dayItems = store.items.filter { $0.weekday == weekday }
            if let slots = parseSlotRange(from: text) {
                dayItems = dayItems.filter { !($0.endSlot < slots.0 || $0.startSlot > slots.1) }
            } else if let part = parseDayPart(from: text) {
                dayItems = dayItems.filter { $0.startSlot <= part.upperBound && $0.endSlot >= part.lowerBound }
            }
            return dayItems
        }

        return []
    }

    private func refineMatches(_ items: [ScheduleItem], with text: String, referenceDate: Date) -> [ScheduleItem] {
        var result = items
        if result.count > 1, let weekday = parseWeekday(from: text, referenceDate: referenceDate) {
            let filtered = result.filter { $0.weekday == weekday }
            if !filtered.isEmpty { result = filtered }
        }
        if result.count > 1, let slots = parseSlotRange(from: text) {
            let filtered = result.filter { !($0.endSlot < slots.0 || $0.startSlot > slots.1) }
            if !filtered.isEmpty { result = filtered }
        }
        return result
    }

    private func parseWeekday(from text: String, referenceDate: Date) -> Int? {
        let cal = Calendar.iso8601Monday
        if text.contains("今天") || text.contains("今日") {
            return cal.mondayBasedWeekday(for: referenceDate)
        }
        if text.contains("明天") || text.contains("明日") {
            let d = cal.date(byAdding: .day, value: 1, to: referenceDate) ?? referenceDate
            return cal.mondayBasedWeekday(for: d)
        }
        if text.contains("后天") {
            let d = cal.date(byAdding: .day, value: 2, to: referenceDate) ?? referenceDate
            return cal.mondayBasedWeekday(for: d)
        }

        let map: [(String, Int)] = [
            ("周一", 1), ("星期一", 1), ("礼拜一", 1), ("周1", 1), ("monday", 1),
            ("周二", 2), ("星期二", 2), ("礼拜二", 2), ("周2", 2), ("tuesday", 2),
            ("周三", 3), ("星期三", 3), ("礼拜三", 3), ("周3", 3), ("wednesday", 3),
            ("周四", 4), ("星期四", 4), ("礼拜四", 4), ("周4", 4), ("thursday", 4),
            ("周五", 5), ("星期五", 5), ("礼拜五", 5), ("周5", 5), ("friday", 5),
            ("周六", 6), ("星期六", 6), ("礼拜六", 6), ("周6", 6), ("saturday", 6),
            ("周日", 7), ("周天", 7), ("星期日", 7), ("星期天", 7), ("礼拜日", 7), ("礼拜天", 7), ("sunday", 7)
        ]
        let lower = text.lowercased()
        for (token, day) in map {
            if lower.contains(token) { return day }
        }
        return nil
    }

    private func parseSlotRange(from text: String) -> (Int, Int)? {
        // Range like: 第3-4节, 3-4节, 第1到2节, 第5、6节, 1至2节
        if let m = firstRegexMatch(#"第?\s*(\d{1,2})\s*[-到至、]\s*(\d{1,2})\s*节"#, in: text),
           let s = Int(m[1]), let e = Int(m[2]) {
            return (min(s, e), max(s, e))
        }
        // Single slot: 第5节, 5节
        if let m = firstRegexMatch(#"第?\s*(\d{1,2})\s*节"#, in: text),
           let s = Int(m[1]) {
            return (s, s)
        }
        return nil
    }

    private func parseClockRange(from text: String) -> (start: Int, end: Int)? {
        if let m = firstRegexMatch(#"(\d{1,2}):(\d{2})\s*[-到至]\s*(\d{1,2}):(\d{2})"#, in: text),
           let sh = Int(m[1]), let sm = Int(m[2]), let eh = Int(m[3]), let em = Int(m[4]) {
            return (sh * 60 + sm, eh * 60 + em)
        }
        return nil
    }

    private func parseDayPart(from text: String) -> ClosedRange<Int>? {
        if text.contains("上午") || text.contains("早上") || text.contains("早间") {
            return 1...4
        }
        if text.contains("下午") {
            return 5...8
        }
        if text.contains("晚上") || text.contains("晚间") {
            return 9...12
        }
        return nil
    }

    private func hasExplicitWeekRule(in text: String) -> Bool {
        text.contains("单周") || text.contains("双周") || text.contains("每周") ||
        firstRegexMatch(#"第\s*\d{1,2}(\s*[-到至]\s*\d{1,2})?\s*周"#, in: text) != nil
    }

    private func parseWeekRule(from text: String, referenceDate: Date) -> WeekRule {
        if text.contains("单周") { return .odd }
        if text.contains("双周") { return .even }
        if text.contains("每周") { return .all }
        if let m = firstRegexMatch(#"第\s*(\d{1,2})\s*[-到至]\s*(\d{1,2})\s*周"#, in: text),
           let s = Int(m[1]), let e = Int(m[2]), s <= e {
            return .custom(Array(s...e))
        }
        if let w = parseSingleWeekNumber(from: text) {
            return .custom([w])
        }
        // If user says "明天" or "今天" without "每周", default to all or current week?
        // For "今天/明天/后天" one-off scheduling, bind to that date's week unless "每周" is specified.
        let cal = Calendar.iso8601Monday
        if text.contains("今天") || text.contains("今日") {
            return .custom([store.term.weekNumber(for: referenceDate, calendar: cal)])
        }
        if text.contains("明天") || text.contains("明日") {
            let d = cal.date(byAdding: .day, value: 1, to: referenceDate) ?? referenceDate
            return .custom([store.term.weekNumber(for: d, calendar: cal)])
        }
        if text.contains("后天") {
            let d = cal.date(byAdding: .day, value: 2, to: referenceDate) ?? referenceDate
            return .custom([store.term.weekNumber(for: d, calendar: cal)])
        }
        return .all
    }

    private func parseSingleWeekNumber(from text: String) -> Int? {
        if let m = firstRegexMatch(#"第\s*(\d{1,2})\s*周"#, in: text), let w = Int(m[1]) {
            return w
        }
        return nil
    }

    private func parseLocation(from text: String) -> String? {
        // Pattern: 地点:XXX / 教室:XXX / @XXX
        if let m = firstRegexMatch(#"(?:地点|教室|位置)\s*:?\s*([^\s,，。]+)"#, in: text) {
            return m[1]
        }
        if let m = firstRegexMatch(#"@([^\s,，。]+)"#, in: text) {
            return m[1]
        }
        // Pattern: 在XXX加 / 在XXX上 / 在XXX开 / 在XXX(end or comma)
        if let m = firstRegexMatch(#"在\s*([^\s,，。]+?)(?=(?:添加|新增|加上|加一节|加个|加节|上|开|进行|,|$))"#, in: text) {
            let candidate = m[1].trimmingCharacters(in: .whitespaces)
            if !candidate.isEmpty && candidate.count <= 20 {
                return candidate
            }
        }
        return nil
    }

    private func parseNotes(from text: String) -> String? {
        if let m = firstRegexMatch(#"(?:备注|说明)\s*:?\s*([^,，。]+)"#, in: text) {
            return m[1].trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private func parseColor(from text: String) -> ScheduleColor? {
        if text.contains("蓝") { return .blue }
        if text.contains("靛") { return .indigo }
        if text.contains("青") || text.contains("松石") { return .teal }
        if text.contains("绿") { return .green }
        if text.contains("橙") || text.contains("橘") { return .orange }
        if text.contains("粉") { return .pink }
        if text.contains("紫") { return .purple }
        if text.contains("红") { return .red }
        return nil
    }

    private func pickNextColor() -> ScheduleColor {
        let all = ScheduleColor.allCases
        return all[store.items.count % all.count]
    }

    private func extractAddTitle(from text: String, location: String, notes: String) -> String {
        var s = text
        if !location.isEmpty {
            s = s.replacingOccurrences(of: "地点:\(location)", with: "")
            s = s.replacingOccurrences(of: "地点\(location)", with: "")
            s = s.replacingOccurrences(of: "教室:\(location)", with: "")
            s = s.replacingOccurrences(of: "教室\(location)", with: "")
            s = s.replacingOccurrences(of: "@\(location)", with: "")
            s = s.replacingOccurrences(of: "在\(location)", with: "")
        }
        if !notes.isEmpty {
            s = s.replacingOccurrences(of: "备注:\(notes)", with: "")
            s = s.replacingOccurrences(of: "备注\(notes)", with: "")
        }

        // Remove time/week/slot patterns
        let regexRemovals = [
            #"第?\s*\d{1,2}\s*[-到至、]\s*\d{1,2}\s*节"#,
            #"第?\s*\d{1,2}\s*节"#,
            #"\d{1,2}:\d{2}\s*[-到至]\s*\d{1,2}:\d{2}"#,
            #"第\s*\d{1,2}\s*[-到至]\s*\d{1,2}\s*周"#,
            #"第\s*\d{1,2}\s*周"#,
            #"(?:每|单|双)?(?:星期|礼拜|周)[一二三四五六日天1-7]"#,
            #"(?:每|单|双)周"#,
            #"今天|今日|明天|明日|后天|上午|早上|下午|晚上|晚间"#,
            #"帮我|请|给我|我想|需要|添加|新增|加上|加一节|加个|加节|安排一个|安排一节|安排|新建|创建|增加|排一节|一节|一个|课程|日程"#
        ]
        for pattern in regexRemovals {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return cleanFragment(s)
    }

    private func extractTargetKeyword(from text: String) -> String {
        var s = text
        let regexRemovals = [
            #"第?\s*\d{1,2}\s*[-到至、]\s*\d{1,2}\s*节"#,
            #"第?\s*\d{1,2}\s*节"#,
            #"(?:星期|礼拜|周)[一二三四五六日天1-7]"#,
            #"今天|今日|明天|明日|后天|上午|下午|晚上"#,
            #"帮我|请|把|将|删除|删掉|删了|取消|移除|去掉|修改|调整|挪|移|换|更新|地点|教室|位置|名称|名字|的|课|课程|日程|安排"#
        ]
        for pattern in regexRemovals {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return cleanFragment(s)
    }

    private func extractQueryKeyword(from text: String) -> String {
        var s = text
        let regexRemovals = [
            #"第\s*\d{1,2}\s*周"#,
            #"(?:星期|礼拜|周)[一二三四五六日天1-7]"#,
            #"帮我|请|查一下|查询|看看|列出|显示|搜索|找一下|有什么|有哪些|什么时候|在哪|课程|日程|安排|课表|的|吗|\?|？"#
        ]
        for pattern in regexRemovals {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return cleanFragment(s)
    }

    private func cleanFragment(_ raw: String) -> String {
        let trimChars = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",，。:：;；\"'「」《》()（）的"))
        return raw.trimmingCharacters(in: trimChars)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private func firstRegexMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { idx in
            let r = match.range(at: idx)
            guard r.location != NSNotFound, let swiftRange = Range(r, in: text) else { return "" }
            return String(text[swiftRange])
        }
    }
}
