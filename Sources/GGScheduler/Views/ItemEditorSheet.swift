import SwiftUI
import GGSchedulerCore

struct ItemEditorSheet: View {
    @Bindable var store: ScheduleStore
    let existingItem: ScheduleItem?
    let initialWeekday: Int
    let initialStartSlot: Int
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var location: String
    @State private var notes: String
    @State private var weekday: Int
    @State private var startSlot: Int
    @State private var endSlot: Int
    @State private var color: ScheduleColor
    @State private var ruleKind: RuleKind
    @State private var customWeeksText: String

    enum RuleKind: String, CaseIterable, Identifiable {
        case all = "每周"
        case odd = "单周"
        case even = "双周"
        case custom = "指定周"
        var id: String { rawValue }
    }

    init(
        store: ScheduleStore,
        existingItem: ScheduleItem? = nil,
        initialWeekday: Int = 1,
        initialStartSlot: Int = 1
    ) {
        self.store = store
        self.existingItem = existingItem
        self.initialWeekday = initialWeekday
        self.initialStartSlot = initialStartSlot

        if let item = existingItem {
            _title = State(initialValue: item.title)
            _location = State(initialValue: item.location)
            _notes = State(initialValue: item.notes)
            _weekday = State(initialValue: item.weekday)
            _startSlot = State(initialValue: item.startSlot)
            _endSlot = State(initialValue: item.endSlot)
            _color = State(initialValue: item.color)
            switch item.weekRule {
            case .all:
                _ruleKind = State(initialValue: .all)
                _customWeeksText = State(initialValue: "1-\(store.term.totalWeeks)")
            case .odd:
                _ruleKind = State(initialValue: .odd)
                _customWeeksText = State(initialValue: "1-\(store.term.totalWeeks)")
            case .even:
                _ruleKind = State(initialValue: .even)
                _customWeeksText = State(initialValue: "1-\(store.term.totalWeeks)")
            case .custom(let weeks):
                _ruleKind = State(initialValue: .custom)
                _customWeeksText = State(initialValue: weeks.sorted().map(String.init).joined(separator: ","))
            }
        } else {
            let maxSlot = max(1, store.timeSlots.count)
            let end = min(maxSlot, initialStartSlot + 1)
            _title = State(initialValue: "")
            _location = State(initialValue: "")
            _notes = State(initialValue: "")
            _weekday = State(initialValue: initialWeekday)
            _startSlot = State(initialValue: initialStartSlot)
            _endSlot = State(initialValue: end)
            _color = State(initialValue: ScheduleColor.allCases[store.items.count % ScheduleColor.allCases.count])
            _ruleKind = State(initialValue: .all)
            _customWeeksText = State(initialValue: "\(store.selectedWeek)")
        }
    }

    private var resolvedWeekRule: WeekRule {
        switch ruleKind {
        case .all: return .all
        case .odd: return .odd
        case .even: return .even
        case .custom:
            var weeks: [Int] = []
            for token in customWeeksText.split(separator: ",") {
                let t = token.trimmingCharacters(in: .whitespaces)
                if t.contains("-") {
                    let parts = t.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    if parts.count == 2, parts[0] <= parts[1] {
                        weeks.append(contentsOf: parts[0]...parts[1])
                    }
                } else if let n = Int(t) {
                    weeks.append(n)
                }
            }
            return .custom(weeks.isEmpty ? [store.selectedWeek] : Array(Set(weeks)).sorted())
        }
    }

    private var candidateItem: ScheduleItem {
        ScheduleItem(
            id: existingItem?.id ?? UUID(),
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            color: color,
            weekday: weekday,
            startSlot: startSlot,
            endSlot: max(startSlot, endSlot),
            weekRule: resolvedWeekRule
        )
    }

    var body: some View {
        let conflicts = store.conflicts(for: candidateItem, excludingID: existingItem?.id)

        VStack(spacing: 0) {
            HStack {
                Text(existingItem == nil ? "新建日程" : "编辑日程")
                    .font(.headline)
                Spacer()
                if let existing = existingItem {
                    Button(role: .destructive) {
                        _ = store.deleteItem(id: existing.id)
                        dismiss()
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding()

            Divider()

            Form {
                Section("基本信息") {
                    TextField("标题（如：高等数学、课题组例会）", text: $title)
                    TextField("地点（如：教 A-201）", text: $location)
                    TextField("备注", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("时间与周次") {
                    Picker("星期", selection: $weekday) {
                        ForEach(1...7, id: \.self) { day in
                            Text(ScheduleItem.weekdayName(for: day)).tag(day)
                        }
                    }

                    HStack {
                        Picker("开始节次", selection: $startSlot) {
                            ForEach(store.timeSlots) { slot in
                                Text("第 \(slot.index) 节 (\(slot.startTime))").tag(slot.index)
                            }
                        }
                        .onChange(of: startSlot) { _, newValue in
                            if endSlot < newValue { endSlot = newValue }
                        }

                        Picker("结束节次", selection: $endSlot) {
                            ForEach(store.timeSlots.filter { $0.index >= startSlot }) { slot in
                                Text("第 \(slot.index) 节 (\(slot.endTime))").tag(slot.index)
                            }
                        }
                    }

                    Picker("周次规则", selection: $ruleKind) {
                        ForEach(RuleKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    if ruleKind == .custom {
                        TextField("指定周次（例如：1-8,10,12）", text: $customWeeksText)
                    }
                }

                Section("色块颜色") {
                    HStack(spacing: 10) {
                        ForEach(ScheduleColor.allCases) { c in
                            Circle()
                                .fill(c.swiftUIColor)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    if c == color {
                                        Image(systemName: "checkmark")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { color = c }
                                .help(c.displayName)
                        }
                    }
                    .padding(.vertical, 2)
                }

                if !conflicts.isEmpty {
                    Section {
                        Label(
                            "时间冲突：与 \(conflicts.map { "\($0.title)(\($0.slotRangeText))" }.joined(separator: "、")) 重叠",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.orange)
                        .font(.callout)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    if existingItem != nil {
                        store.updateItem(candidateItem)
                    } else {
                        store.addItem(candidateItem)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .frame(width: 460, height: 520)
    }
}
