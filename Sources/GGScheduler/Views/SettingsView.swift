import SwiftUI
import GGSchedulerCore

struct SettingsView: View {
    @Bindable var store: ScheduleStore
    @Bindable var agent: ScheduleAgent
    @Environment(\.dismiss) private var dismiss

    @State private var termName: String
    @State private var termStartDate: Date
    @State private var totalWeeks: Int
    @State private var editableSlots: [TimeSlot]

    @State private var agentMode: AgentMode
    @State private var baseURL: String
    @State private var apiKey: String
    @State private var model: String
    @State private var shortTermMemoryTurns: Int

    init(store: ScheduleStore, agent: ScheduleAgent) {
        self.store = store
        self.agent = agent
        _termName = State(initialValue: store.term.name)
        _termStartDate = State(initialValue: store.term.startDate)
        _totalWeeks = State(initialValue: store.term.totalWeeks)
        _editableSlots = State(initialValue: store.timeSlots)
        _agentMode = State(initialValue: agent.settings.mode)
        _baseURL = State(initialValue: agent.settings.baseURL)
        _apiKey = State(initialValue: agent.settings.apiKey)
        _model = State(initialValue: agent.settings.model)
        _shortTermMemoryTurns = State(initialValue: agent.settings.shortTermMemoryTurns)
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                agentTab
                    .tabItem {
                        Label("AI Agent", systemImage: "sparkles")
                    }

                termTab
                    .tabItem {
                        Label("学期与节次", systemImage: "calendar.badge.clock")
                    }
            }
            .padding()

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存设置") {
                    saveAll()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 540, height: 470)
    }

    private var agentTab: some View {
        Form {
            Section("运行模式") {
                Picker("解析引擎", selection: $agentMode) {
                    ForEach(AgentMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
            }

            if agentMode == .openAICompatible {
                Section("OpenAI 兼容接口（支持 Tool Calling）") {
                    HStack {
                        Text("快捷预设")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("DeepSeek") {
                            baseURL = "https://api.deepseek.com/v1"
                            model = "deepseek-chat"
                        }
                        .controlSize(.small)
                        Button("OpenAI") {
                            baseURL = "https://api.openai.com/v1"
                            model = "gpt-4o-mini"
                        }
                        .controlSize(.small)
                        Button("Ollama 本地") {
                            baseURL = "http://localhost:11434/v1"
                            model = "qwen2.5:7b"
                            apiKey = "ollama"
                        }
                        .controlSize(.small)
                    }

                    TextField("Base URL", text: $baseURL)
                    TextField("Model", text: $model)
                    SecureField("API Key（Ollama 可随意填写）", text: $apiKey)
                }

                Section("对话记忆") {
                    Stepper(
                        shortTermMemoryTurns == 0
                            ? "短期上下文记忆：已关闭"
                            : "短期上下文记忆：最近 \(shortTermMemoryTurns) 轮",
                        value: $shortTermMemoryTurns,
                        in: 0...30
                    )
                    Text("在多轮对话中自动携带最近若干轮上下文及操作记录，支持连续追问与代词指代；设为 0 可关闭记忆，点击对话栏清空按钮可立即重置记忆。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("说明") {
                    Text("本地智能解析引擎完全离线运行，无需配置 API Key，支持中文自然语言的日程增、删、改、查及撤销。切换到大模型模式后可支持更复杂的多轮意图推理。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var termTab: some View {
        Form {
            Section("学期设置") {
                TextField("学期名称", text: $termName)
                DatePicker("第 1 周开始日期（自动对齐周一）", selection: $termStartDate, displayedComponents: .date)
                Stepper("总周数：\(totalWeeks) 周", value: $totalWeeks, in: 1...30)
            }

            Section("节次时间表（共 \(editableSlots.count) 节）") {
                ForEach($editableSlots) { $slot in
                    HStack {
                        Text("第 \(slot.index) 节")
                            .frame(width: 56, alignment: .leading)
                            .font(.callout.monospacedDigit())
                        TextField("开始", text: $slot.startTime)
                            .frame(width: 72)
                        Text("–")
                        TextField("结束", text: $slot.endTime)
                            .frame(width: 72)
                        Spacer()
                    }
                }
                HStack {
                    Button("恢复默认 12 节") {
                        editableSlots = TimeSlot.defaultSlots
                    }
                    .controlSize(.small)
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
    }

    private func saveAll() {
        let newTerm = TermConfig(
            name: termName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "当前学期" : termName,
            startDate: termStartDate,
            totalWeeks: totalWeeks
        )
        store.updateTerm(newTerm)
        store.updateTimeSlots(editableSlots)

        let newAgentSettings = AgentSettings(
            mode: agentMode,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            shortTermMemoryTurns: shortTermMemoryTurns
        )
        agent.updateSettings(newAgentSettings)
    }
}
