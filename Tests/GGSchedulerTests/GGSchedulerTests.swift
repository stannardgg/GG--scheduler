import Foundation
import Testing
@testable import GGSchedulerCore

@Suite("GGSchedulerCore & ScheduleAgent Tests")
struct GGSchedulerTests {
    @MainActor
    private func makeCleanStore() -> ScheduleStore {
        let store = ScheduleStore(storageURL: nil, seedIfEmpty: false)
        store.items = ScheduleStore.sampleItems()
        return store
    }

    @Test("Agent natural language ADD creates schedule with location & week rule")
    @MainActor
    func testAgentAdd() async {
        let store = makeCleanStore()
        let agent = ScheduleAgent(store: store, settings: AgentSettings(mode: .localNLU))
        let initialCount = store.items.count

        let reply = await agent.send("每周三第3-4节在教A201加一节高等数学")
        #expect(store.items.count == initialCount + 1)

        let added = store.items.last
        #expect(added?.title == "高等数学")
        #expect(added?.weekday == 3)
        #expect(added?.startSlot == 3)
        #expect(added?.endSlot == 4)
        #expect(added?.location == "教A201")
        #expect(added?.weekRule == .all)
        #expect(reply.actions.first?.kind == .added)
    }

    @Test("Agent natural language QUERY finds items by weekday and keyword")
    @MainActor
    func testAgentQuery() async {
        let store = makeCleanStore()
        let agent = ScheduleAgent(store: store, settings: AgentSettings(mode: .localNLU))

        let reply1 = await agent.send("周一有什么课？")
        #expect(reply1.text.contains("深度学习原理"))

        let reply2 = await agent.send("查一下羽毛球")
        #expect(reply2.text.contains("羽毛球锻炼"))
    }

    @Test("Agent natural language UPDATE moves schedule and changes location")
    @MainActor
    func testAgentUpdate() async {
        let store = makeCleanStore()
        let agent = ScheduleAgent(store: store, settings: AgentSettings(mode: .localNLU))

        let reply = await agent.send("把深度学习原理改到周四第1-2节")
        let moved = store.items.first(where: { $0.title == "深度学习原理" })
        #expect(moved?.weekday == 4)
        #expect(moved?.startSlot == 1)
        #expect(moved?.endSlot == 2)
        #expect(reply.actions.first?.kind == .updated)

        let locReply = await agent.send("把深度学习原理的地点改成图灵楼408")
        let reloc = store.items.first(where: { $0.title == "深度学习原理" })
        #expect(reloc?.location == "图灵楼408")
        #expect(locReply.actions.first?.kind == .updated)
    }

    @Test("Agent natural language DELETE and UNDO")
    @MainActor
    func testAgentDeleteAndUndo() async {
        let store = makeCleanStore()
        let agent = ScheduleAgent(store: store, settings: AgentSettings(mode: .localNLU))

        let delReply = await agent.send("删除羽毛球锻炼")
        #expect(store.items.contains(where: { $0.title == "羽毛球锻炼" }) == false)
        #expect(delReply.actions.first?.kind == .deleted)

        let undoReply = await agent.send("撤销刚才的操作")
        #expect(store.items.contains(where: { $0.title == "羽毛球锻炼" }) == true)
        #expect(undoReply.actions.first?.kind == .undone)
    }

    @Test("ICS export produces valid VCALENDAR with VEVENT entries")
    @MainActor
    func testICSExport() {
        let store = makeCleanStore()
        let ics = ICSExporter.export(term: store.term, timeSlots: store.timeSlots, items: store.items)
        #expect(ics.contains("BEGIN:VCALENDAR"))
        #expect(ics.contains("BEGIN:VEVENT"))
        #expect(ics.contains("SUMMARY:深度学习原理"))
        #expect(ics.contains("END:VCALENDAR"))
    }

    @Test("Drag calculator computes snapped target and clamps to grid bounds")
    func testDragCalculatorMoveAndResize() {
        // Move right 2 days and down 3 slots (2-slot span)
        let moved = TimetableDragCalculator.movedTarget(
            weekday: 1,
            startSlot: 1,
            slotSpan: 2,
            deltaX: 205,
            deltaY: 190,
            dayWidth: 100,
            rowHeight: 64,
            totalSlots: 12
        )
        #expect(moved == DragSlotTarget(weekday: 3, startSlot: 4, endSlot: 5))

        // Clamp near bottom-right boundary while preserving 2-slot span
        let clamped = TimetableDragCalculator.movedTarget(
            weekday: 6,
            startSlot: 10,
            slotSpan: 2,
            deltaX: 500,
            deltaY: 500,
            dayWidth: 100,
            rowHeight: 64,
            totalSlots: 12
        )
        #expect(clamped == DragSlotTarget(weekday: 7, startSlot: 11, endSlot: 12))

        // Resize bottom edge downward by 2 slots
        let resizedBottom = TimetableDragCalculator.resizedTarget(
            weekday: 2,
            startSlot: 3,
            endSlot: 4,
            isTopEdge: false,
            deltaY: 130,
            rowHeight: 64,
            totalSlots: 12
        )
        #expect(resizedBottom == DragSlotTarget(weekday: 2, startSlot: 3, endSlot: 6))

        // Resize top edge upward by 1 slot and clamp not to pass endSlot
        let resizedTop = TimetableDragCalculator.resizedTarget(
            weekday: 2,
            startSlot: 3,
            endSlot: 4,
            isTopEdge: true,
            deltaY: -64,
            rowHeight: 64,
            totalSlots: 12
        )
        #expect(resizedTop == DragSlotTarget(weekday: 2, startSlot: 2, endSlot: 4))

        let resizedTopClamped = TimetableDragCalculator.resizedTarget(
            weekday: 2,
            startSlot: 3,
            endSlot: 4,
            isTopEdge: true,
            deltaY: 300,
            rowHeight: 64,
            totalSlots: 12
        )
        #expect(resizedTopClamped == DragSlotTarget(weekday: 2, startSlot: 4, endSlot: 4))
    }

    @Test("Store moveItem updates schedule, ignores no-op, and supports undo")
    @MainActor
    func testStoreMoveItemAndUndo() {
        let store = makeCleanStore()
        let item = store.items[0] // 深度学习原理: weekday 1, slots 1-2

        // No-op move should not push undo snapshot
        let unchanged = store.moveItem(id: item.id, toWeekday: item.weekday, startSlot: item.startSlot, endSlot: item.endSlot)
        #expect(unchanged == false)
        #expect(store.canUndo == false)

        // Actual move updates weekday and slots
        let changed = store.moveItem(id: item.id, toWeekday: 4, startSlot: 7, endSlot: 9)
        #expect(changed == true)
        #expect(store.canUndo == true)
        let updated = store.items.first(where: { $0.id == item.id })
        #expect(updated?.weekday == 4)
        #expect(updated?.startSlot == 7)
        #expect(updated?.endSlot == 9)

        // Undo restores original position
        #expect(store.undo() == true)
        let restored = store.items.first(where: { $0.id == item.id })
        #expect(restored?.weekday == item.weekday)
        #expect(restored?.startSlot == item.startSlot)
        #expect(restored?.endSlot == item.endSlot)
    }

    @Test("ConversationMemory enforces sliding turn window, character budget, and clear")
    func testConversationMemoryWindowAndBudget() {
        var memory = ConversationMemory(maxTurns: 2, maxCharacters: 1000)
        memory.record(userMessage: "第一轮问题", assistantMessage: "第一轮回答")
        memory.record(userMessage: "第二轮问题", assistantMessage: "第二轮回答", actionSummaries: ["查询到 2 项日程"])
        memory.record(userMessage: "第三轮问题", assistantMessage: "第三轮回答")

        // Only the latest 2 turns should remain
        #expect(memory.turnCount == 2)
        let context = memory.buildContextMessages()
        #expect(context.count == 4)
        #expect(context[0]["role"] as? String == "user")
        #expect(context[0]["content"] as? String == "第二轮问题")
        #expect(context[1]["role"] as? String == "assistant")
        #expect((context[1]["content"] as? String)?.contains("第二轮回答") == true)
        #expect((context[1]["content"] as? String)?.contains("[已执行操作: 查询到 2 项日程]") == true)
        #expect(context[2]["content"] as? String == "第三轮问题")
        #expect(context[3]["content"] as? String == "第三轮回答")

        // Character budget should keep only the newest turn when tight
        memory.updateLimits(maxTurns: 5, maxCharacters: 15)
        let tightContext = memory.buildContextMessages()
        #expect(tightContext.count == 2)
        #expect(tightContext[0]["content"] as? String == "第三轮问题")
        #expect(tightContext[1]["content"] as? String == "第三轮回答")

        // Clearing memory removes all turns
        memory.clear()
        #expect(memory.turnCount == 0)
        #expect(memory.buildContextMessages().isEmpty)
    }

    @Test("ScheduleAgent LLM sends short-term context across turns, trims window, and resets on clear")
    @MainActor
    func testLLMAgentShortTermMemoryMultiTurnAndClear() async throws {
        final class RequestRecorder: @unchecked Sendable {
            private let lock = NSLock()
            var capturedPayloads: [[[String: Any]]] = []
            var responses: [[String: Any]] = []

            func handle(_ request: URLRequest) throws -> (Data, URLResponse) {
                let body = request.httpBody ?? Data()
                let json = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
                let msgs = (json["messages"] as? [[String: Any]]) ?? []

                let responsePayload: [String: Any]
                lock.lock()
                capturedPayloads.append(msgs)
                responsePayload = responses.isEmpty
                    ? ["choices": [["message": ["role": "assistant", "content": "好的。"]]]]
                    : responses.removeFirst()
                lock.unlock()

                let data = try JSONSerialization.data(withJSONObject: responsePayload)
                let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (data, http)
            }
        }

        let recorder = RequestRecorder()
        recorder.responses = [
            ["choices": [["message": ["role": "assistant", "content": "周一第1-2节有深度学习原理。"]]]],
            ["choices": [["message": ["role": "assistant", "content": "周二第3-4节有算法设计与分析。"]]]],
            ["choices": [["message": ["role": "assistant", "content": "周三第5-6节有课题组每周例会。"]]]],
            ["choices": [["message": ["role": "assistant", "content": "周四第5-7节有嵌入式系统实验。"]]]],
            ["choices": [["message": ["role": "assistant", "content": "已重新开始对话。"]]]]
        ]

        let store = makeCleanStore()
        let settings = AgentSettings(
            mode: .openAICompatible,
            baseURL: "https://example.invalid/v1",
            apiKey: "test-key",
            model: "test-model",
            shortTermMemoryTurns: 2
        )
        let agent = ScheduleAgent(store: store, settings: settings) { request in
            try recorder.handle(request)
        }

        // Turn 1: only system + current user (no welcome greeting)
        _ = await agent.send("周一有什么课？")
        #expect(agent.memoryTurnCount == 1)
        #expect(recorder.capturedPayloads[0].count == 2)
        #expect(recorder.capturedPayloads[0][0]["role"] as? String == "system")
        #expect(recorder.capturedPayloads[0][1]["content"] as? String == "周一有什么课？")

        // Turn 2: system + Turn 1 (user + assistant) + Turn 2 user
        _ = await agent.send("那周二呢？")
        #expect(agent.memoryTurnCount == 2)
        #expect(recorder.capturedPayloads[1].count == 4)
        #expect(recorder.capturedPayloads[1][1]["content"] as? String == "周一有什么课？")
        #expect(recorder.capturedPayloads[1][2]["content"] as? String == "周一第1-2节有深度学习原理。")
        #expect(recorder.capturedPayloads[1][3]["content"] as? String == "那周二呢？")

        // Turn 3: system + Turn 1 + Turn 2 + Turn 3 user
        _ = await agent.send("周三呢？")
        #expect(agent.memoryTurnCount == 2) // trimmed to window=2
        #expect(recorder.capturedPayloads[2].count == 6)

        // Turn 4: window=2 means Turn 1 was evicted, so only Turn 2 & Turn 3 remain
        _ = await agent.send("周四呢？")
        #expect(recorder.capturedPayloads[3].count == 6)
        #expect(recorder.capturedPayloads[3][1]["content"] as? String == "那周二呢？")
        #expect(recorder.capturedPayloads[3][3]["content"] as? String == "周三呢？")
        #expect(recorder.capturedPayloads[3][5]["content"] as? String == "周四呢？")

        // Clear history resets short-term memory
        agent.clearHistory()
        #expect(agent.memoryTurnCount == 0)

        _ = await agent.send("重新问一下，今天有什么课？")
        #expect(recorder.capturedPayloads[4].count == 2)
        #expect(recorder.capturedPayloads[4][1]["content"] as? String == "重新问一下，今天有什么课？")
        #expect(agent.memoryTurnCount == 1)
    }

    @Test("ScheduleAgent records tool actions into short-term memory for follow-up turns")
    @MainActor
    func testLLMAgentToolCallContextPreservedInMemory() async throws {
        final class ToolMockTransport: @unchecked Sendable {
            private let lock = NSLock()
            var callIndex = 0
            var secondTurnMessages: [[String: Any]] = []

            func handle(_ request: URLRequest) throws -> (Data, URLResponse) {
                let body = request.httpBody ?? Data()
                let json = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
                let msgs = (json["messages"] as? [[String: Any]]) ?? []

                lock.lock()
                let current = callIndex
                callIndex += 1
                if current == 2 {
                    secondTurnMessages = msgs
                }
                lock.unlock()

                let payload: [String: Any]
                switch current {
                case 0:
                    // Turn 1 step 1: tool call add_schedule
                    payload = [
                        "choices": [[
                            "message": [
                                "role": "assistant",
                                "content": "",
                                "tool_calls": [[
                                    "id": "call_1",
                                    "type": "function",
                                    "function": [
                                        "name": "add_schedule",
                                        "arguments": "{\"title\":\"线性代数\",\"weekday\":3,\"start_slot\":3,\"end_slot\":4}"
                                    ]
                                ]]
                            ]
                        ]]
                    ]
                case 1:
                    // Turn 1 step 2: final answer
                    payload = [
                        "choices": [[
                            "message": [
                                "role": "assistant",
                                "content": "已为你添加线性代数。"
                            ]
                        ]]
                    ]
                default:
                    // Turn 2: follow-up reply
                    payload = [
                        "choices": [[
                            "message": [
                                "role": "assistant",
                                "content": "好的，已记住刚才添加的线性代数。"
                            ]
                        ]]
                    ]
                }

                let data = try JSONSerialization.data(withJSONObject: payload)
                let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (data, http)
            }
        }

        let transport = ToolMockTransport()
        let store = makeCleanStore()
        let settings = AgentSettings(
            mode: .openAICompatible,
            baseURL: "https://example.invalid/v1",
            apiKey: "test-key",
            model: "test-model",
            shortTermMemoryTurns: 10
        )
        let agent = ScheduleAgent(store: store, settings: settings) { request in
            try transport.handle(request)
        }

        let reply1 = await agent.send("周三第3-4节加一节线性代数")
        #expect(reply1.actions.first?.kind == .added)
        #expect(store.items.contains(where: { $0.title == "线性代数" }))

        _ = await agent.send("刚才那节课帮我记一下地点")
        #expect(transport.secondTurnMessages.count == 4)
        let rememberedAssistant = transport.secondTurnMessages[2]["content"] as? String ?? ""
        #expect(rememberedAssistant.contains("已为你添加线性代数。"))
        #expect(rememberedAssistant.contains("新增「线性代数」"))
    }

    @Test("AgentSettings decodes legacy payloads without shortTermMemoryTurns")
    func testAgentSettingsBackwardCompatibilityDecoding() throws {
        let legacyJSON = """
        {
            "mode": "openai",
            "baseURL": "https://api.deepseek.com/v1",
            "apiKey": "sk-legacy",
            "model": "deepseek-chat"
        }
        """
        let decoded = try JSONDecoder().decode(AgentSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.mode == .openAICompatible)
        #expect(decoded.apiKey == "sk-legacy")
        #expect(decoded.shortTermMemoryTurns == ConversationMemory.defaultMaxTurns)
    }

    @Test("TermConfig parses calendar dates and resolves exact week and weekday")
    func testTermDateParsingAndResolution() {
        let cal = Calendar.iso8601Monday
        let ref = TermConfig.parseISODate("2026-12-17", calendar: cal)!
        let start = TermConfig.parseISODate("2026-12-14", calendar: cal)! // Monday
        let term = TermConfig(name: "测试学期", startDate: start, totalWeeks: 10)

        // Various valid formats
        let d1 = TermConfig.parseISODate("2026-12-24", referenceDate: ref, calendar: cal)
        let d2 = TermConfig.parseISODate("2026/12/24", referenceDate: ref, calendar: cal)
        let d3 = TermConfig.parseISODate("2026年12月24日", referenceDate: ref, calendar: cal)
        let d4 = TermConfig.parseISODate("12月24号", referenceDate: ref, calendar: cal)
        #expect(d1 != nil && d1 == d2 && d2 == d3 && d3 == d4)

        // Invalid date rejected
        #expect(TermConfig.parseISODate("2026-02-30", referenceDate: ref, calendar: cal) == nil)

        // Week & weekday resolution
        let resolved = term.resolveDate(d1!, calendar: cal)
        #expect(resolved?.week == 2)
        #expect(resolved?.weekday == 4) // Thursday

        // Out-of-range dates return nil
        let beforeTerm = TermConfig.parseISODate("2026-12-13", referenceDate: ref, calendar: cal)!
        let afterTerm = TermConfig.parseISODate("2027-06-01", referenceDate: ref, calendar: cal)!
        #expect(term.resolveDate(beforeTerm, calendar: cal) == nil)
        #expect(term.resolveDate(afterTerm, calendar: cal) == nil)

        // Cross-year month-day ("1.1号" / "1月1号" in Dec 2026 -> 2027-01-01, Week 3 Friday)
        let jan1Dot = TermConfig.parseISODate("1.1号", referenceDate: ref, term: term, calendar: cal)
        let jan1CN = TermConfig.parseISODate("1月1号", referenceDate: ref, term: term, calendar: cal)
        #expect(jan1Dot != nil && jan1Dot == jan1CN)
        #expect(TermConfig.formatISODate(jan1Dot!, calendar: cal) == "2027-01-01")
        let jan1Resolved = term.resolveDate(jan1Dot!, calendar: cal)
        #expect(jan1Resolved?.week == 3)
        #expect(jan1Resolved?.weekday == 5) // 2027-01-01 is Friday
    }

    @Test("ScheduleAgent LLM supports specific-date ADD, QUERY, UPDATE, DELETE and recurring split")
    @MainActor
    func testLLMAgentSpecificDateCRUD() async throws {
        final class ScriptedTransport: @unchecked Sendable {
            private let lock = NSLock()
            var queue: [[String: Any]] = []
            var capturedSystemPrompts: [String] = []
            var capturedToolOutputs: [String] = []

            func handle(_ request: URLRequest) throws -> (Data, URLResponse) {
                let body = request.httpBody ?? Data()
                let json = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
                let msgs = (json["messages"] as? [[String: Any]]) ?? []

                lock.lock()
                if let sys = msgs.first(where: { ($0["role"] as? String) == "system" })?["content"] as? String {
                    capturedSystemPrompts.append(sys)
                }
                for msg in msgs where (msg["role"] as? String) == "tool" {
                    if let content = msg["content"] as? String {
                        capturedToolOutputs.append(content)
                    }
                }
                let payload = queue.isEmpty
                    ? ["choices": [["message": ["role": "assistant", "content": "已完成。"]]]]
                    : queue.removeFirst()
                lock.unlock()

                let data = try JSONSerialization.data(withJSONObject: payload)
                let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (data, http)
            }
        }

        func toolCallResponse(id: String, name: String, arguments: String) -> [String: Any] {
            [
                "choices": [[
                    "message": [
                        "role": "assistant",
                        "content": "",
                        "tool_calls": [[
                            "id": id,
                            "type": "function",
                            "function": ["name": name, "arguments": arguments]
                        ]]
                    ]
                ]]
            ]
        }

        func textResponse(_ text: String) -> [String: Any] {
            ["choices": [["message": ["role": "assistant", "content": text]]]]
        }

        let cal = Calendar.iso8601Monday
        let termStart = TermConfig.parseISODate("2026-12-14", calendar: cal)! // Week 1 Monday
        let refDate = TermConfig.parseISODate("2026-12-17", calendar: cal)!   // Week 1 Thursday

        let store = makeCleanStore()
        store.term = TermConfig(name: "测试学期", startDate: termStart, totalWeeks: 10)

        let transport = ScriptedTransport()
        transport.queue = [
            // 1. ADD on 2026-12-24 (Week 2 Thursday)
            toolCallResponse(id: "c1", name: "add_schedule", arguments: "{\"title\":\"期末答辩\",\"date\":\"2026-12-24\",\"start_slot\":5,\"end_slot\":6,\"location\":\"报告厅\"}"),
            textResponse("已添加 2026-12-24 的期末答辩。"),

            // 2. QUERY on 2026-12-24
            toolCallResponse(id: "c2", name: "query_schedules", arguments: "{\"date\":\"2026-12-24\"}"),
            textResponse("2026-12-24 有期末答辩。"),

            // 3. UPDATE single-day item from 2026-12-24 to 2026-12-26 (Week 2 Saturday) slots 3-4
            toolCallResponse(id: "c3", name: "update_schedule", arguments: "{\"source_date\":\"2026-12-24\",\"keyword\":\"期末答辩\",\"date\":\"2026-12-26\",\"start_slot\":3,\"end_slot\":4}"),
            textResponse("已将期末答辩改到 2026-12-26 第3-4节。"),

            // 4. DELETE single-day item on 2026-12-26
            toolCallResponse(id: "c4", name: "delete_schedule", arguments: "{\"date\":\"2026-12-26\",\"keyword\":\"期末答辩\"}"),
            textResponse("已删除 2026-12-26 的期末答辩。"),

            // 5. DELETE single occurrence of recurring course 深度学习原理 on 2026-12-21 (Week 2 Monday)
            toolCallResponse(id: "c5", name: "delete_schedule", arguments: "{\"date\":\"2026-12-21\",\"keyword\":\"深度学习原理\"}"),
            textResponse("已取消 2026-12-21 的深度学习原理。"),

            // 6. UPDATE single occurrence of recurring course 深度学习原理 on 2026-12-28 (Week 3 Mon) -> 2026-12-29 (Week 3 Tue) slots 7-8
            toolCallResponse(id: "c6", name: "update_schedule", arguments: "{\"source_date\":\"2026-12-28\",\"keyword\":\"深度学习原理\",\"date\":\"2026-12-29\",\"start_slot\":7,\"end_slot\":8}"),
            textResponse("已将 2026-12-28 的深度学习原理单次调整到 2026-12-29 第7-8节。"),

            // 7. QUERY out-of-range date
            toolCallResponse(id: "c7", name: "query_schedules", arguments: "{\"date\":\"2027-08-01\"}"),
            textResponse("该日期超出当前学期范围。")
        ]

        let settings = AgentSettings(
            mode: .openAICompatible,
            baseURL: "https://example.invalid/v1",
            apiKey: "test-key",
            model: "test-model"
        )
        let agent = ScheduleAgent(store: store, settings: settings) { request in
            try transport.handle(request)
        }

        // 1. ADD
        _ = await agent.send("2026-12-24 第5-6节在报告厅加一个期末答辩", referenceDate: refDate)
        #expect(transport.capturedSystemPrompts.first?.contains("今天日期：2026-12-17") == true)
        #expect(transport.capturedSystemPrompts.first?.contains("2026-12-14") == true)
        let added = store.items.first(where: { $0.title == "期末答辩" })
        #expect(added?.weekday == 4)
        #expect(added?.weekRule == .custom([2]))
        #expect(added?.startSlot == 5 && added?.endSlot == 6)

        // 2. QUERY
        _ = await agent.send("2026-12-24 有什么安排？", referenceDate: refDate)
        #expect(transport.capturedToolOutputs.contains(where: { $0.contains("2026-12-24（第2周 周四）") && $0.contains("期末答辩") }))

        // 3. UPDATE
        _ = await agent.send("把 2026-12-24 的期末答辩改到 2026-12-26 第3-4节", referenceDate: refDate)
        let moved = store.items.first(where: { $0.title == "期末答辩" })
        #expect(moved?.weekday == 6)
        #expect(moved?.weekRule == .custom([2]))
        #expect(moved?.startSlot == 3 && moved?.endSlot == 4)

        // 4. DELETE single-day item
        _ = await agent.send("删除 2026-12-26 的期末答辩", referenceDate: refDate)
        #expect(store.items.contains(where: { $0.title == "期末答辩" }) == false)

        // 5. DELETE single date of recurring item (Week 2 Monday)
        _ = await agent.send("取消 2026-12-21 的深度学习原理", referenceDate: refDate)
        let dlAfterCancel = store.items.first(where: { $0.title == "深度学习原理" })
        #expect(dlAfterCancel != nil)
        #expect(dlAfterCancel?.weekRule.matches(week: 1) == true)
        #expect(dlAfterCancel?.weekRule.matches(week: 2) == false)
        #expect(dlAfterCancel?.weekRule.matches(week: 3) == true)

        // 6. UPDATE single date of recurring item (Week 3 Mon -> Week 3 Tue slots 7-8) + atomic undo
        _ = await agent.send("把 2026-12-28 的深度学习原理改到 2026-12-29 第7-8节", referenceDate: refDate)
        let dlItems = store.items.filter { $0.title == "深度学习原理" }
        #expect(dlItems.count == 2)
        let originalRecurring = dlItems.first(where: { $0.weekday == 1 })
        let movedSingle = dlItems.first(where: { $0.weekday == 2 })
        #expect(originalRecurring?.weekRule.matches(week: 3) == false)
        #expect(originalRecurring?.weekRule.matches(week: 4) == true)
        #expect(movedSingle?.weekRule == .custom([3]))
        #expect(movedSingle?.startSlot == 7 && movedSingle?.endSlot == 8)

        // Single undo reverts the split atomically
        #expect(store.undo() == true)
        let dlAfterUndo = store.items.filter { $0.title == "深度学习原理" }
        #expect(dlAfterUndo.count == 1)
        #expect(dlAfterUndo.first?.weekRule.matches(week: 3) == true)

        // 7. Out-of-range date returns descriptive error
        _ = await agent.send("2027-08-01 有什么课？", referenceDate: refDate)
        #expect(transport.capturedToolOutputs.contains(where: { $0.contains("超出当前学期范围") }))
    }
}
