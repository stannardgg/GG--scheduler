import SwiftUI
import GGSchedulerCore

struct AgentPanelView: View {
    @Bindable var agent: ScheduleAgent
    @Bindable var store: ScheduleStore
    let onOpenSettings: () -> Void

    @State private var inputText: String = ""
    @FocusState private var isInputFocused: Bool

    private let quickPrompts: [String] = [
        "今天有什么课？",
        "下一节课是什么？",
        "每周三第3-4节在教A201加一节高等数学",
        "把高等数学改到周四第1-2节",
        "删除高等数学"
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("日程 Agent")
                        .font(.headline)
                    Text(headerSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .help("配置 Agent 模型")

                Button {
                    agent.clearHistory()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("清空对话与短期记忆")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            // Messages list
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(agent.messages) { msg in
                            messageBubble(msg)
                                .id(msg.id)
                        }
                        if agent.isProcessing {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在理解并操作日程…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: agent.messages.count) { _, _ in
                    if let lastID = agent.messages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()

            // Quick prompts
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(quickPrompts, id: \.self) { prompt in
                        Button {
                            sendMessage(prompt)
                        } label: {
                            Text(prompt)
                                .font(.caption2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            Divider()

            // Input bar
            HStack(spacing: 8) {
                TextField("用自然语言增删改查日程…", text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .focused($isInputFocused)
                    .onSubmit {
                        sendMessage(inputText)
                    }

                Button {
                    sendMessage(inputText)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(
                            inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || agent.isProcessing
                                ? Color.secondary.opacity(0.4)
                                : Color.accentColor
                        )
                }
                .buttonStyle(.plain)
                .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || agent.isProcessing)
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private func messageBubble(_ msg: AgentMessage) -> some View {
        VStack(alignment: msg.role == .user ? .trailing : .leading, spacing: 5) {
            Text(LocalizedStringKey(msg.text))
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(msg.role == .user ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                )
                .foregroundStyle(msg.role == .user ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, alignment: msg.role == .user ? .trailing : .leading)

            if !msg.actions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(msg.actions) { action in
                        HStack(spacing: 5) {
                            Image(systemName: iconName(for: action.kind))
                                .font(.caption2)
                                .foregroundStyle(badgeColor(for: action.kind))
                            Text(action.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(badgeColor(for: action.kind).opacity(0.1))
                        .clipShape(Capsule())
                    }
                }
            }

            if msg.canUndo && store.canUndo {
                Button {
                    _ = store.undo()
                } label: {
                    Label("撤销此操作", systemImage: "arrow.uturn.backward")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
    }

    private func iconName(for kind: AgentActionKind) -> String {
        switch kind {
        case .added: return "plus.circle.fill"
        case .updated: return "pencil.circle.fill"
        case .deleted: return "minus.circle.fill"
        case .query: return "magnifyingglass.circle.fill"
        case .undone: return "arrow.uturn.backward.circle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func badgeColor(for kind: AgentActionKind) -> Color {
        switch kind {
        case .added: return .green
        case .updated: return .blue
        case .deleted: return .red
        case .query: return .purple
        case .undone: return .orange
        case .info: return .secondary
        }
    }

    private var headerSubtitle: String {
        if agent.settings.mode == .localNLU {
            return "本地智能解析 · 离线可用"
        }
        if agent.memoryCapacity == 0 {
            return "LLM: \(agent.settings.model) · 记忆已关闭"
        }
        return "LLM: \(agent.settings.model) · 记忆 \(agent.memoryTurnCount)/\(agent.memoryCapacity) 轮"
    }

    private func sendMessage(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !agent.isProcessing else { return }
        inputText = ""
        Task {
            await agent.send(trimmed)
        }
    }
}
