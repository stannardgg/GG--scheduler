import SwiftUI
import AppKit
import UniformTypeIdentifiers
import GGSchedulerCore

struct EditorContext: Identifiable {
    let id = UUID()
    let item: ScheduleItem?
    let weekday: Int
    let startSlot: Int
}

struct ContentView: View {
    @Bindable var store: ScheduleStore
    @Bindable var agent: ScheduleAgent

    @State private var searchText: String = ""
    @State private var showAgentPanel: Bool = true
    @State private var showSettings: Bool = false
    @State private var editorContext: EditorContext?
    @State private var exportAlertMessage: String?

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 210, ideal: 235, max: 280)
        } detail: {
            TimetableGridView(
                store: store,
                searchText: searchText,
                onSelectItem: { item in
                    editorContext = EditorContext(item: item, weekday: item.weekday, startSlot: item.startSlot)
                },
                onQuickAdd: { weekday, slot in
                    editorContext = EditorContext(item: nil, weekday: weekday, startSlot: slot)
                }
            )
            .inspector(isPresented: $showAgentPanel) {
                AgentPanelView(
                    agent: agent,
                    store: store,
                    onOpenSettings: { showSettings = true }
                )
                .inspectorColumnWidth(min: 280, ideal: 330, max: 420)
            }
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "搜索课程或地点")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                HStack(spacing: 4) {
                    Button {
                        if store.selectedWeek > 1 { store.selectedWeek -= 1 }
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(store.selectedWeek <= 1)
                    .help("上一周")

                    Menu {
                        ForEach(1...store.term.totalWeeks, id: \.self) { w in
                            Button(w == store.currentWeek ? "第 \(w) 周（本周）" : "第 \(w) 周") {
                                store.selectedWeek = w
                            }
                        }
                    } label: {
                        Text("第 \(store.selectedWeek) 周")
                            .font(.callout.weight(.medium).monospacedDigit())
                            .frame(minWidth: 64)
                    }

                    Button {
                        if store.selectedWeek < store.term.totalWeeks { store.selectedWeek += 1 }
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(store.selectedWeek >= store.term.totalWeeks)
                    .help("下一周")

                    if store.selectedWeek != store.currentWeek {
                        Button("回到本周") {
                            store.selectedWeek = store.currentWeek
                        }
                        .controlSize(.small)
                    }
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    _ = store.undo()
                } label: {
                    Label("撤销", systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.canUndo)
                .help("撤销上一步日程变更")

                Button {
                    editorContext = EditorContext(
                        item: nil,
                        weekday: Calendar.iso8601Monday.mondayBasedWeekday(for: Date()),
                        startSlot: 1
                    )
                } label: {
                    Label("新建日程", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
                .help("新建课程或日程 (⌘N)")

                Button {
                    exportICS()
                } label: {
                    Label("导出 ICS", systemImage: "square.and.arrow.up")
                }
                .help("导出为 .ics 日历文件")

                Button {
                    showSettings = true
                } label: {
                    Label("设置", systemImage: "gearshape")
                }
                .help("学期、节次与 Agent 设置")

                Button {
                    withAnimation {
                        showAgentPanel.toggle()
                    }
                } label: {
                    Label("Agent 助手", systemImage: "sparkles")
                }
                .keyboardShortcut("k", modifiers: .command)
                .help("打开/收起自然语言 Agent 助手 (⌘K)")
            }
        }
        .sheet(item: $editorContext) { ctx in
            ItemEditorSheet(
                store: store,
                existingItem: ctx.item,
                initialWeekday: ctx.weekday,
                initialStartSlot: ctx.startSlot
            )
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store, agent: agent)
        }
        .alert("导出完成", isPresented: Binding(
            get: { exportAlertMessage != nil },
            set: { if !$0 { exportAlertMessage = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(exportAlertMessage ?? "")
        }
    }

    private var sidebarView: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.term.name)
                        .font(.headline)
                    Text("共 \(store.term.totalWeeks) 周 · 当前第 \(store.currentWeek) 周")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }

            Section("下一项日程") {
                if let next = store.nextUpcomingItem() {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(next.isOngoing ? "正在进行" : "即将开始")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(next.item.color.swiftUIColor)
                            Spacer()
                            Text(next.item.slotRangeText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(next.item.title)
                            .font(.subheadline.weight(.semibold))
                        Text("\(next.startTime) - \(next.endTime)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if !next.item.location.isEmpty {
                            Label(next.item.location, systemImage: "mappin.and.ellipse")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(next.item.color.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .onTapGesture {
                        editorContext = EditorContext(item: next.item, weekday: next.item.weekday, startSlot: next.item.startSlot)
                    }
                } else {
                    Text("今天没有更多日程")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section("今日安排") {
                let todayItems = store.items(on: Date())
                if todayItems.isEmpty {
                    Text("今日暂无安排")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(todayItems) { item in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(item.color.swiftUIColor)
                                .frame(width: 3, height: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                Text("\(store.timeRangeText(for: item)) \(item.location)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editorContext = EditorContext(item: item, weekday: item.weekday, startSlot: item.startSlot)
                        }
                    }
                }
            }

            Section("全部日程（\(store.items.count)）") {
                ForEach(store.items.sorted { ($0.weekday, $0.startSlot) < ($1.weekday, $1.startSlot) }) { item in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(item.color.swiftUIColor)
                            .frame(width: 7, height: 7)
                        Text(item.title)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text("\(item.weekdayName) \(item.startSlot)-\(item.endSlot)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editorContext = EditorContext(item: item, weekday: item.weekday, startSlot: item.startSlot)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func exportICS() {
        let ics = ICSExporter.export(term: store.term, timeSlots: store.timeSlots, items: store.items)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ics") ?? .plainText]
        panel.nameFieldStringValue = "\(store.term.name).ics"
        panel.title = "导出课程表到日历 (.ics)"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try ics.write(to: url, atomically: true, encoding: .utf8)
                exportAlertMessage = "已成功导出到：\(url.lastPathComponent)\n双击该文件即可导入 macOS 系统日历。"
            } catch {
                exportAlertMessage = "导出失败：\(error.localizedDescription)"
            }
        }
    }
}
