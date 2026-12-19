import SwiftUI
import AppKit
import GGSchedulerCore

struct TimetableGridView: View {
    @Bindable var store: ScheduleStore
    let searchText: String
    let onSelectItem: (ScheduleItem) -> Void
    let onQuickAdd: (Int, Int) -> Void

    private let timeColumnWidth: CGFloat = 68
    private let rowHeight: CGFloat = 64
    private let headerHeight: CGFloat = 52
    private static let gridCoordinateSpace = "GG日程TimetableGridSpace"

    private enum DragMode: Equatable {
        case move
        case resizeTop
        case resizeBottom
    }

    private struct ActiveDragState {
        let item: ScheduleItem
        let mode: DragMode
        var translation: CGSize
        var target: DragSlotTarget
    }

    private struct CardColumnLayout {
        let column: Int
        let totalColumns: Int
    }

    @State private var activeDrag: ActiveDragState?

    private var weekItems: [ScheduleItem] {
        let base = store.items(forWeek: store.selectedWeek)
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.location.localizedCaseInsensitiveContains(q) ||
            $0.notes.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            dayHeaderRow
            Divider()
            ScrollView([.vertical]) {
                GeometryReader { geo in
                    let dayWidth = max(90, (geo.size.width - timeColumnWidth) / 7)
                    let totalSlots = max(1, store.timeSlots.count)
                    let totalHeight = CGFloat(totalSlots) * rowHeight
                    let layouts = computeColumnLayouts(for: weekItems)

                    ZStack(alignment: .topLeading) {
                        // Background grid & clickable empty cells
                        VStack(spacing: 0) {
                            ForEach(store.timeSlots) { slot in
                                HStack(spacing: 0) {
                                    timeSlotLabel(slot)
                                        .frame(width: timeColumnWidth, height: rowHeight)
                                    ForEach(1...7, id: \.self) { weekday in
                                        emptyCell(weekday: weekday, slot: slot.index)
                                            .frame(width: dayWidth, height: rowHeight)
                                    }
                                }
                            }
                        }

                        // Drop target preview while dragging or resizing
                        if let drag = activeDrag {
                            dropPreviewView(drag: drag, dayWidth: dayWidth)
                                .zIndex(50)
                        }

                        // Schedule cards
                        ForEach(weekItems) { item in
                            let isBeingDragged = activeDrag?.item.id == item.id
                            let dragMode = isBeingDragged ? activeDrag?.mode : nil
                            let layout = layouts[item.id] ?? CardColumnLayout(column: 0, totalColumns: 1)

                            let effectiveStartSlot: Int = {
                                if isBeingDragged, let drag = activeDrag, drag.mode != .move {
                                    return drag.target.startSlot
                                }
                                return item.startSlot
                            }()
                            let effectiveEndSlot: Int = {
                                if isBeingDragged, let drag = activeDrag, drag.mode != .move {
                                    return drag.target.endSlot
                                }
                                return item.endSlot
                            }()
                            let effectiveSpan = max(1, effectiveEndSlot - effectiveStartSlot + 1)

                            let colWidth = (dayWidth - 6) / CGFloat(layout.totalColumns)
                            let baseX = timeColumnWidth + CGFloat(item.weekday - 1) * dayWidth + 3 + CGFloat(layout.column) * colWidth
                            let baseY = CGFloat(effectiveStartSlot - 1) * rowHeight + 3
                            let cardWidth = max(36, (isBeingDragged && dragMode == .move ? (dayWidth - 6) : colWidth) - (layout.totalColumns > 1 && !(isBeingDragged && dragMode == .move) ? 2 : 0))
                            let cardHeight = max(36, CGFloat(effectiveSpan) * rowHeight - 6)

                            let offsetX = baseX + (isBeingDragged && dragMode == .move ? (activeDrag?.translation.width ?? 0) : 0)
                            let offsetY = baseY + (isBeingDragged && dragMode == .move ? (activeDrag?.translation.height ?? 0) : 0)

                            let liveBadge: String? = {
                                guard isBeingDragged, let drag = activeDrag else { return nil }
                                let t = drag.target
                                let slotText = t.startSlot == t.endSlot ? "第\(t.startSlot)节" : "第\(t.startSlot)-\(t.endSlot)节"
                                let timeText = store.timeRangeText(startSlot: t.startSlot, endSlot: t.endSlot)
                                return "\(ScheduleItem.weekdayName(for: t.weekday)) \(slotText) · \(timeText)"
                            }()

                            ScheduleCardView(
                                item: item,
                                timeRange: isBeingDragged && dragMode != .move
                                    ? store.timeRangeText(startSlot: effectiveStartSlot, endSlot: effectiveEndSlot)
                                    : store.timeRangeText(for: item),
                                effectiveSlotSpan: effectiveSpan,
                                isDragging: isBeingDragged,
                                dragBadgeText: liveBadge,
                                coordinateSpaceName: Self.gridCoordinateSpace,
                                onTap: { onSelectItem(item) },
                                onDelete: { _ = store.deleteItem(id: item.id) },
                                onMoveChanged: { translation in
                                    let target = TimetableDragCalculator.movedTarget(
                                        weekday: item.weekday,
                                        startSlot: item.startSlot,
                                        slotSpan: item.slotSpan,
                                        deltaX: Double(translation.width),
                                        deltaY: Double(translation.height),
                                        dayWidth: Double(dayWidth),
                                        rowHeight: Double(rowHeight),
                                        totalSlots: totalSlots
                                    )
                                    activeDrag = ActiveDragState(
                                        item: item,
                                        mode: .move,
                                        translation: translation,
                                        target: target
                                    )
                                },
                                onMoveEnded: { translation in
                                    let target = TimetableDragCalculator.movedTarget(
                                        weekday: item.weekday,
                                        startSlot: item.startSlot,
                                        slotSpan: item.slotSpan,
                                        deltaX: Double(translation.width),
                                        deltaY: Double(translation.height),
                                        dayWidth: Double(dayWidth),
                                        rowHeight: Double(rowHeight),
                                        totalSlots: totalSlots
                                    )
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                        _ = store.moveItem(
                                            id: item.id,
                                            toWeekday: target.weekday,
                                            startSlot: target.startSlot,
                                            endSlot: target.endSlot
                                        )
                                        activeDrag = nil
                                    }
                                },
                                onResizeChanged: { isTop, translation in
                                    let target = TimetableDragCalculator.resizedTarget(
                                        weekday: item.weekday,
                                        startSlot: item.startSlot,
                                        endSlot: item.endSlot,
                                        isTopEdge: isTop,
                                        deltaY: Double(translation.height),
                                        rowHeight: Double(rowHeight),
                                        totalSlots: totalSlots
                                    )
                                    activeDrag = ActiveDragState(
                                        item: item,
                                        mode: isTop ? .resizeTop : .resizeBottom,
                                        translation: translation,
                                        target: target
                                    )
                                },
                                onResizeEnded: { isTop, translation in
                                    let target = TimetableDragCalculator.resizedTarget(
                                        weekday: item.weekday,
                                        startSlot: item.startSlot,
                                        endSlot: item.endSlot,
                                        isTopEdge: isTop,
                                        deltaY: Double(translation.height),
                                        rowHeight: Double(rowHeight),
                                        totalSlots: totalSlots
                                    )
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                        _ = store.moveItem(
                                            id: item.id,
                                            toWeekday: target.weekday,
                                            startSlot: target.startSlot,
                                            endSlot: target.endSlot
                                        )
                                        activeDrag = nil
                                    }
                                }
                            )
                            .frame(width: cardWidth, height: cardHeight)
                            .offset(x: offsetX, y: offsetY)
                            .zIndex(isBeingDragged ? 100 : 10)
                        }

                        // Current time red line
                        if store.selectedWeek == store.currentWeek,
                           let lineY = currentTimeOffsetY() {
                            let todayWeekday = Calendar.iso8601Monday.mondayBasedWeekday(for: Date())
                            let x = timeColumnWidth + CGFloat(todayWeekday - 1) * dayWidth
                            HStack(spacing: 0) {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 7, height: 7)
                                Rectangle()
                                    .fill(Color.red)
                                    .frame(width: max(0, dayWidth - 7), height: 1.5)
                            }
                            .offset(x: x, y: lineY - 3.5)
                            .allowsHitTesting(false)
                            .zIndex(40)
                        }
                    }
                    .coordinateSpace(name: Self.gridCoordinateSpace)
                    .frame(width: geo.size.width, height: totalHeight, alignment: .topLeading)
                }
                .frame(height: CGFloat(store.timeSlots.count) * rowHeight)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func dropPreviewView(drag: ActiveDragState, dayWidth: CGFloat) -> some View {
        let target = drag.target
        let x = timeColumnWidth + CGFloat(target.weekday - 1) * dayWidth + 3
        let y = CGFloat(target.startSlot - 1) * rowHeight + 3
        let w = max(40, dayWidth - 6)
        let h = max(36, CGFloat(target.slotSpan) * rowHeight - 6)

        let candidate = ScheduleItem(
            id: drag.item.id,
            title: drag.item.title,
            location: drag.item.location,
            notes: drag.item.notes,
            color: drag.item.color,
            weekday: target.weekday,
            startSlot: target.startSlot,
            endSlot: target.endSlot,
            weekRule: drag.item.weekRule
        )
        let conflicts = store.conflicts(for: candidate, excludingID: drag.item.id)
        let hasConflict = !conflicts.isEmpty
        let accent = hasConflict ? Color.orange : drag.item.color.swiftUIColor
        let slotText = target.startSlot == target.endSlot
            ? "第\(target.startSlot)节"
            : "第\(target.startSlot)-\(target.endSlot)节"
        let timeText = store.timeRangeText(startSlot: target.startSlot, endSlot: target.endSlot)

        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(accent.opacity(hasConflict ? 0.16 : 0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(accent.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            )
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(ScheduleItem.weekdayName(for: target.weekday)) \(slotText)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(timeText)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let firstConflict = conflicts.first {
                        Label("与「\(firstConflict.title)」重叠", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
            }
            .frame(width: w, height: h)
            .offset(x: x, y: y)
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.1), value: target)
    }

    private func computeColumnLayouts(for items: [ScheduleItem]) -> [UUID: CardColumnLayout] {
        var result: [UUID: CardColumnLayout] = [:]
        let groupedByDay = Dictionary(grouping: items, by: \.weekday)

        for (_, dayItems) in groupedByDay {
            let sorted = dayItems.sorted {
                if $0.startSlot != $1.startSlot { return $0.startSlot < $1.startSlot }
                if $0.endSlot != $1.endSlot { return $0.endSlot < $1.endSlot }
                return $0.id.uuidString < $1.id.uuidString
            }

            // Partition into overlapping clusters
            var clusters: [[ScheduleItem]] = []
            for item in sorted {
                if var lastCluster = clusters.last,
                   let clusterMaxEnd = lastCluster.map(\.endSlot).max(),
                   item.startSlot <= clusterMaxEnd {
                    lastCluster.append(item)
                    clusters[clusters.count - 1] = lastCluster
                } else {
                    clusters.append([item])
                }
            }

            for cluster in clusters {
                var columnEndSlots: [Int] = []
                var assigned: [(UUID, Int)] = []

                for item in cluster {
                    if let col = columnEndSlots.firstIndex(where: { $0 < item.startSlot }) {
                        columnEndSlots[col] = item.endSlot
                        assigned.append((item.id, col))
                    } else {
                        columnEndSlots.append(item.endSlot)
                        assigned.append((item.id, columnEndSlots.count - 1))
                    }
                }

                let total = max(1, columnEndSlots.count)
                for (id, col) in assigned {
                    result[id] = CardColumnLayout(column: col, totalColumns: total)
                }
            }
        }

        return result
    }

    private var dayHeaderRow: some View {
        let cal = Calendar.iso8601Monday
        let today = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        let activeTargetWeekday = activeDrag?.target.weekday

        return HStack(spacing: 0) {
            VStack(spacing: 2) {
                Text("第\(store.selectedWeek)周")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: timeColumnWidth, height: headerHeight)

            ForEach(1...7, id: \.self) { weekday in
                let date = store.term.date(forWeek: store.selectedWeek, weekday: weekday, calendar: cal)
                let isToday = cal.isDate(date, inSameDayAs: today)
                let isDragTargetDay = activeTargetWeekday == weekday

                VStack(spacing: 3) {
                    Text(ScheduleItem.weekdayName(for: weekday))
                        .font(.system(size: 13, weight: (isToday || isDragTargetDay) ? .bold : .medium))
                        .foregroundStyle(isDragTargetDay ? Color.accentColor : (isToday ? Color.accentColor : Color.primary))
                    Text(formatter.string(from: date))
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(isToday ? Color.accentColor : Color.clear)
                        )
                        .foregroundStyle(isToday ? Color.white : Color.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: headerHeight)
                .background(
                    isDragTargetDay
                        ? Color.accentColor.opacity(0.12)
                        : (isToday ? Color.accentColor.opacity(0.06) : Color.clear)
                )
            }
        }
        .background(.bar)
    }

    private func timeSlotLabel(_ slot: TimeSlot) -> some View {
        let isHighlighted = activeDrag.map {
            slot.index >= $0.target.startSlot && slot.index <= $0.target.endSlot
        } ?? false

        return VStack(spacing: 2) {
            Text("\(slot.index)")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(isHighlighted ? Color.accentColor : .primary)
            Text(slot.startTime)
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(isHighlighted ? Color.accentColor : .secondary)
            Text(slot.endTime)
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isHighlighted ? Color.accentColor.opacity(0.08) : Color.clear)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.5)
        }
        .overlay(alignment: .trailing) {
            Divider().opacity(0.6)
        }
    }

    private func emptyCell(weekday: Int, slot: Int) -> some View {
        let cal = Calendar.iso8601Monday
        let date = store.term.date(forWeek: store.selectedWeek, weekday: weekday, calendar: cal)
        let isToday = cal.isDateInToday(date)

        return Rectangle()
            .fill(isToday ? Color.accentColor.opacity(0.03) : Color.clear)
            .contentShape(Rectangle())
            .onTapGesture {
                onQuickAdd(weekday, slot)
            }
            .overlay(alignment: .bottom) {
                Divider().opacity(0.35)
            }
            .overlay(alignment: .trailing) {
                Divider().opacity(0.35)
            }
    }

    private func currentTimeOffsetY() -> CGFloat? {
        guard !store.timeSlots.isEmpty else { return nil }
        let comps = Calendar.iso8601Monday.dateComponents([.hour, .minute], from: Date())
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)

        for (idx, slot) in store.timeSlots.enumerated() {
            if nowMin >= slot.startMinutes && nowMin <= slot.endMinutes {
                let progress = CGFloat(nowMin - slot.startMinutes) / CGFloat(max(1, slot.endMinutes - slot.startMinutes))
                return (CGFloat(idx) + progress) * rowHeight
            }
            if idx + 1 < store.timeSlots.count {
                let next = store.timeSlots[idx + 1]
                if nowMin > slot.endMinutes && nowMin < next.startMinutes {
                    return CGFloat(idx + 1) * rowHeight
                }
            }
        }
        return nil
    }
}

private struct ScheduleCardView: View {
    let item: ScheduleItem
    let timeRange: String
    let effectiveSlotSpan: Int
    let isDragging: Bool
    let dragBadgeText: String?
    let coordinateSpaceName: String
    let onTap: () -> Void
    let onDelete: () -> Void
    let onMoveChanged: (CGSize) -> Void
    let onMoveEnded: (CGSize) -> Void
    let onResizeChanged: (Bool, CGSize) -> Void
    let onResizeEnded: (Bool, CGSize) -> Void

    @State private var isHovered = false
    @State private var isHoveringTopEdge = false
    @State private var isHoveringBottomEdge = false
    @State private var resizeCursorPushed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 4) {
                Text(item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(item.color.swiftUIColor.mix(with: .primary, by: 0.35))
                    .lineLimit(effectiveSlotSpan >= 2 ? 2 : 1)
                Spacer(minLength: 0)
                if item.weekRule != .all {
                    Text(item.weekRule.displayText)
                        .font(.system(size: 9, weight: .medium))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(item.color.swiftUIColor.opacity(0.2))
                        .clipShape(Capsule())
                }
            }

            if !item.location.isEmpty {
                Label(item.location, systemImage: "mappin.and.ellipse")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if effectiveSlotSpan >= 2 {
                Spacer(minLength: 0)
                Text(timeRange)
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(item.color.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            (isHovered || isDragging) ? item.color.swiftUIColor : item.color.cardBorder,
                            lineWidth: (isHovered || isDragging) ? 1.5 : 1
                        )
                )
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2)
                .fill(item.color.swiftUIColor)
                .frame(width: 3)
                .padding(.vertical, 5)
                .padding(.leading, 2)
        }
        .overlay(alignment: .top) {
            resizeHandle(isTop: true, isEdgeHovered: isHoveringTopEdge)
        }
        .overlay(alignment: .bottom) {
            resizeHandle(isTop: false, isEdgeHovered: isHoveringBottomEdge)
        }
        .overlay(alignment: .topTrailing) {
            if let badge = dragBadgeText {
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(item.color.swiftUIColor))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                    .fixedSize()
                    .offset(x: -4, y: -12)
                    .allowsHitTesting(false)
            }
        }
        .shadow(
            color: .black.opacity(isDragging ? 0.22 : (isHovered ? 0.08 : 0.02)),
            radius: isDragging ? 10 : (isHovered ? 4 : 1),
            y: isDragging ? 5 : 1
        )
        .scaleEffect(isDragging ? 1.03 : (isHovered ? 1.01 : 1.0))
        .opacity(isDragging ? 0.94 : 1.0)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .animation(.easeOut(duration: 0.12), value: isDragging)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onTap)
        .gesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    onMoveChanged(value.translation)
                }
                .onEnded { value in
                    onMoveEnded(value.translation)
                }
        )
        .contextMenu {
            Button("编辑日程", action: onTap)
            Divider()
            Button("删除日程", role: .destructive, action: onDelete)
        }
        .onDisappear {
            if resizeCursorPushed {
                NSCursor.pop()
                resizeCursorPushed = false
            }
        }
    }

    @ViewBuilder
    private func resizeHandle(isTop: Bool, isEdgeHovered: Bool) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(height: 7)
            .overlay {
                if isHovered || isEdgeHovered {
                    Capsule()
                        .fill(item.color.swiftUIColor.opacity(isEdgeHovered ? 0.9 : 0.4))
                        .frame(width: 24, height: 3)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                if isTop {
                    isHoveringTopEdge = hovering
                } else {
                    isHoveringBottomEdge = hovering
                }
                updateResizeCursor()
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(coordinateSpaceName))
                    .onChanged { value in
                        onResizeChanged(isTop, value.translation)
                    }
                    .onEnded { value in
                        onResizeEnded(isTop, value.translation)
                    }
            )
    }

    private func updateResizeCursor() {
        let shouldShowResize = isHoveringTopEdge || isHoveringBottomEdge
        if shouldShowResize && !resizeCursorPushed {
            NSCursor.resizeUpDown.push()
            resizeCursorPushed = true
        } else if !shouldShowResize && resizeCursorPushed {
            NSCursor.pop()
            resizeCursorPushed = false
        }
    }
}
