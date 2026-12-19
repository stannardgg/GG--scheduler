import Foundation
import Observation

// MARK: - Color Token

public enum ScheduleColor: String, Codable, CaseIterable, Sendable, Identifiable {
    case blue
    case indigo
    case teal
    case green
    case orange
    case pink
    case purple
    case red

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blue: return "海蓝"
        case .indigo: return "靛青"
        case .teal: return "松石"
        case .green: return "翠绿"
        case .orange: return "暖橙"
        case .pink: return "樱粉"
        case .purple: return "丁香"
        case .red: return "绯红"
        }
    }
}

// MARK: - TimeSlot

public struct TimeSlot: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: Int { index }
    public var index: Int
    public var startTime: String // "HH:mm"
    public var endTime: String   // "HH:mm"

    public init(index: Int, startTime: String, endTime: String) {
        self.index = index
        self.startTime = startTime
        self.endTime = endTime
    }

    public var startMinutes: Int {
        Self.parseMinutes(startTime) ?? 0
    }

    public var endMinutes: Int {
        Self.parseMinutes(endTime) ?? 0
    }

    public static func parseMinutes(_ hhmm: String) -> Int? {
        let parts = hhmm.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]),
              let m = Int(parts[1]),
              (0...23).contains(h),
              (0...59).contains(m) else {
            return nil
        }
        return h * 60 + m
    }

    public static let defaultSlots: [TimeSlot] = [
        TimeSlot(index: 1, startTime: "08:00", endTime: "08:45"),
        TimeSlot(index: 2, startTime: "08:55", endTime: "09:40"),
        TimeSlot(index: 3, startTime: "10:00", endTime: "10:45"),
        TimeSlot(index: 4, startTime: "10:55", endTime: "11:40"),
        TimeSlot(index: 5, startTime: "14:00", endTime: "14:45"),
        TimeSlot(index: 6, startTime: "14:55", endTime: "15:40"),
        TimeSlot(index: 7, startTime: "16:00", endTime: "16:45"),
        TimeSlot(index: 8, startTime: "16:55", endTime: "17:40"),
        TimeSlot(index: 9, startTime: "19:00", endTime: "19:45"),
        TimeSlot(index: 10, startTime: "19:55", endTime: "20:40"),
        TimeSlot(index: 11, startTime: "20:50", endTime: "21:35"),
        TimeSlot(index: 12, startTime: "21:45", endTime: "22:30")
    ]
}

// MARK: - WeekRule

public enum WeekRule: Codable, Equatable, Hashable, Sendable {
    case all
    case odd
    case even
    case custom([Int])

    public func matches(week: Int) -> Bool {
        switch self {
        case .all:
            return true
        case .odd:
            return week % 2 == 1
        case .even:
            return week % 2 == 0
        case .custom(let weeks):
            return weeks.contains(week)
        }
    }

    public var displayText: String {
        switch self {
        case .all:
            return "每周"
        case .odd:
            return "单周"
        case .even:
            return "双周"
        case .custom(let weeks):
            let sorted = Array(Set(weeks)).sorted()
            if sorted.isEmpty { return "未指定周" }
            if sorted.count == 1 { return "第 \(sorted[0]) 周" }
            if let first = sorted.first, let last = sorted.last,
               sorted == Array(first...last) {
                return "第 \(first)-\(last) 周"
            }
            return "第 " + sorted.map(String.init).joined(separator: ",") + " 周"
        }
    }
}

// MARK: - ScheduleItem

public struct ScheduleItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var location: String
    public var notes: String
    public var color: ScheduleColor
    /// 1 = 周一 ... 7 = 周日
    public var weekday: Int
    public var startSlot: Int
    public var endSlot: Int
    public var weekRule: WeekRule

    public init(
        id: UUID = UUID(),
        title: String,
        location: String = "",
        notes: String = "",
        color: ScheduleColor = .blue,
        weekday: Int,
        startSlot: Int,
        endSlot: Int,
        weekRule: WeekRule = .all
    ) {
        self.id = id
        self.title = title
        self.location = location
        self.notes = notes
        self.color = color
        self.weekday = max(1, min(7, weekday))
        self.startSlot = min(startSlot, endSlot)
        self.endSlot = max(startSlot, endSlot)
        self.weekRule = weekRule
    }

    public var slotSpan: Int {
        max(1, endSlot - startSlot + 1)
    }

    public var weekdayName: String {
        Self.weekdayName(for: weekday)
    }

    public static func weekdayName(for weekday: Int) -> String {
        switch weekday {
        case 1: return "周一"
        case 2: return "周二"
        case 3: return "周三"
        case 4: return "周四"
        case 5: return "周五"
        case 6: return "周六"
        case 7: return "周日"
        default: return "周一"
        }
    }

    public var slotRangeText: String {
        startSlot == endSlot ? "第\(startSlot)节" : "第\(startSlot)-\(endSlot)节"
    }

    public func overlaps(with other: ScheduleItem, totalWeeks: Int = 20) -> Bool {
        guard weekday == other.weekday else { return false }
        let slotOverlap = !(endSlot < other.startSlot || startSlot > other.endSlot)
        guard slotOverlap else { return false }
        for w in 1...max(1, totalWeeks) {
            if weekRule.matches(week: w) && other.weekRule.matches(week: w) {
                return true
            }
        }
        return false
    }
}

// MARK: - TermConfig

public struct TermConfig: Codable, Equatable, Sendable {
    public var name: String
    /// Monday of week 1
    public var startDate: Date
    public var totalWeeks: Int

    public init(name: String, startDate: Date, totalWeeks: Int = 20) {
        self.name = name
        self.startDate = Self.mondayOfWeek(containing: startDate)
        self.totalWeeks = max(1, totalWeeks)
    }

    public static func mondayOfWeek(containing date: Date, calendar: Calendar = .iso8601Monday) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay) // 1=Sun, 2=Mon...
        let daysFromMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: startOfDay) ?? startOfDay
    }

    public func weekNumber(for date: Date, calendar: Calendar = .iso8601Monday) -> Int {
        let start = calendar.startOfDay(for: startDate)
        let target = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: start, to: target).day ?? 0
        if days < 0 { return 1 }
        return min(totalWeeks, max(1, (days / 7) + 1))
    }

    public func date(forWeek week: Int, weekday: Int, calendar: Calendar = .iso8601Monday) -> Date {
        let offsetDays = (week - 1) * 7 + (weekday - 1)
        return calendar.date(byAdding: .day, value: offsetDays, to: startDate) ?? startDate
    }

    /// Sunday of the last week in this term.
    public var endDate: Date {
        date(forWeek: totalWeeks, weekday: 7)
    }

    /// Returns the exact 1-based week number if `date` falls within `1...totalWeeks`, or `nil` if out of range.
    public func exactWeekNumber(for date: Date, calendar: Calendar = .iso8601Monday) -> Int? {
        let start = calendar.startOfDay(for: startDate)
        let target = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: start, to: target).day ?? 0
        guard days >= 0 else { return nil }
        let week = (days / 7) + 1
        guard (1...totalWeeks).contains(week) else { return nil }
        return week
    }

    /// Resolves a calendar date to `(week, weekday)` within this term, returning `nil` if outside term bounds.
    public func resolveDate(_ date: Date, calendar: Calendar = .iso8601Monday) -> (week: Int, weekday: Int)? {
        guard let week = exactWeekNumber(for: date, calendar: calendar) else { return nil }
        let weekday = calendar.mondayBasedWeekday(for: date)
        return (week, weekday)
    }

    /// All 1-based week numbers in `1...totalWeeks` that match `rule`.
    public func activeWeeks(for rule: WeekRule) -> [Int] {
        (1...totalWeeks).filter { rule.matches(week: $0) }
    }

    /// Formats a date as `YYYY-MM-DD`.
    public static func formatISODate(_ date: Date, calendar: Calendar = .iso8601Monday) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 0
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Parses common date strings such as `YYYY-MM-DD`, `YYYY/MM/DD`, `YYYY年M月D日`, or `M月D日`/`M.D号`/`MM-DD`.
    /// For month-day inputs without a year, resolves cross-year dates against `term` (if provided) and `referenceDate`.
    public static func parseISODate(
        _ raw: String,
        referenceDate: Date = Date(),
        term: TermConfig? = nil,
        calendar: Calendar = .iso8601Monday
    ) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fullPattern = #"^(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*[日号]?$"#
        if let regex = try? NSRegularExpression(pattern: fullPattern),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let yRange = Range(match.range(at: 1), in: trimmed),
           let mRange = Range(match.range(at: 2), in: trimmed),
           let dRange = Range(match.range(at: 3), in: trimmed),
           let year = Int(trimmed[yRange]),
           let month = Int(trimmed[mRange]),
           let day = Int(trimmed[dRange]) {
            return validatedDate(year: year, month: month, day: day, calendar: calendar)
        }

        let monthDayPattern = #"^(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*[日号]?$"#
        if let regex = try? NSRegularExpression(pattern: monthDayPattern),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let mRange = Range(match.range(at: 1), in: trimmed),
           let dRange = Range(match.range(at: 2), in: trimmed),
           let month = Int(trimmed[mRange]),
           let day = Int(trimmed[dRange]) {
            let refYear = calendar.component(.year, from: referenceDate)
            let refStart = calendar.startOfDay(for: referenceDate)

            if let term {
                for candidateYear in [refYear, refYear + 1, refYear - 1] {
                    if let candidate = validatedDate(year: candidateYear, month: month, day: day, calendar: calendar),
                       term.exactWeekNumber(for: candidate, calendar: calendar) != nil {
                        return candidate
                    }
                }
            }

            if let sameYear = validatedDate(year: refYear, month: month, day: day, calendar: calendar) {
                let dayDiff = calendar.dateComponents([.day], from: refStart, to: sameYear).day ?? 0
                if dayDiff < -180,
                   let nextYear = validatedDate(year: refYear + 1, month: month, day: day, calendar: calendar) {
                    return nextYear
                }
                return sameYear
            }
            return validatedDate(year: refYear + 1, month: month, day: day, calendar: calendar)
        }

        return nil
    }

    private static func validatedDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        guard let date = calendar.date(from: comps) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }

    public static func defaultTerm(referenceDate: Date = Date()) -> TermConfig {
        let monday = mondayOfWeek(containing: referenceDate)
        return TermConfig(name: "当前学期", startDate: monday, totalWeeks: 20)
    }
}

public extension Calendar {
    static var iso8601Monday: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = .current
        return cal
    }

    /// Returns 1 (Mon) ... 7 (Sun)
    func mondayBasedWeekday(for date: Date) -> Int {
        let w = component(.weekday, from: date) // 1=Sun, 2=Mon...7=Sat
        return ((w + 5) % 7) + 1
    }
}

// MARK: - Persistence Payload

public struct ScheduleSnapshot: Codable, Equatable, Sendable {
    public var term: TermConfig
    public var timeSlots: [TimeSlot]
    public var items: [ScheduleItem]

    public init(term: TermConfig, timeSlots: [TimeSlot], items: [ScheduleItem]) {
        self.term = term
        self.timeSlots = timeSlots
        self.items = items
    }
}

// MARK: - ScheduleStore

@MainActor
@Observable
public final class ScheduleStore {
    public var term: TermConfig
    public var timeSlots: [TimeSlot]
    public var items: [ScheduleItem]
    public var selectedWeek: Int
    public private(set) var undoStack: [ScheduleSnapshot] = []

    private let storageURL: URL?

    public init(storageURL: URL? = ScheduleStore.defaultStorageURL(), seedIfEmpty: Bool = true) {
        self.storageURL = storageURL
        let defaultTerm = TermConfig.defaultTerm()
        self.term = defaultTerm
        self.timeSlots = TimeSlot.defaultSlots
        self.items = []
        self.selectedWeek = defaultTerm.weekNumber(for: Date())

        if let url = storageURL, FileManager.default.fileExists(atPath: url.path) {
            load()
        } else if seedIfEmpty {
            self.items = Self.sampleItems()
            save()
        }
        self.selectedWeek = term.weekNumber(for: Date())
    }

    public static func defaultStorageURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let fm = FileManager.default
        let dir = appSupport.appendingPathComponent("GG日程", isDirectory: true)
        let legacyDir = appSupport.appendingPathComponent("AlphaPre", isDirectory: true)
        if !fm.fileExists(atPath: dir.path), fm.fileExists(atPath: legacyDir.path) {
            try? fm.moveItem(at: legacyDir, to: dir)
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("schedule.json")
    }

    public var currentWeek: Int {
        term.weekNumber(for: Date())
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    public func pushUndoSnapshot() {
        undoStack.append(ScheduleSnapshot(term: term, timeSlots: timeSlots, items: items))
        if undoStack.count > 30 {
            undoStack.removeFirst()
        }
    }

    @discardableResult
    public func undo() -> Bool {
        guard let last = undoStack.popLast() else { return false }
        term = last.term
        timeSlots = last.timeSlots
        items = last.items
        save()
        return true
    }

    // MARK: Queries

    public func items(forWeek week: Int, weekday: Int? = nil) -> [ScheduleItem] {
        items.filter { item in
            guard item.weekRule.matches(week: week) else { return false }
            if let weekday, item.weekday != weekday { return false }
            return true
        }
        .sorted { lhs, rhs in
            if lhs.weekday != rhs.weekday { return lhs.weekday < rhs.weekday }
            return lhs.startSlot < rhs.startSlot
        }
    }

    public func items(on date: Date) -> [ScheduleItem] {
        let week = term.weekNumber(for: date)
        let weekday = Calendar.iso8601Monday.mondayBasedWeekday(for: date)
        return items(forWeek: week, weekday: weekday)
    }

    public func nextUpcomingItem(from now: Date = Date()) -> (item: ScheduleItem, startTime: String, endTime: String, isOngoing: Bool)? {
        let todayItems = items(on: now)
        let cal = Calendar.iso8601Monday
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)

        for item in todayItems {
            guard let startSlot = timeSlots.first(where: { $0.index == item.startSlot }),
                  let endSlot = timeSlots.first(where: { $0.index == item.endSlot }) else {
                continue
            }
            if nowMinutes < endSlot.endMinutes {
                let ongoing = nowMinutes >= startSlot.startMinutes
                return (item, startSlot.startTime, endSlot.endTime, ongoing)
            }
        }
        return nil
    }

    public func conflicts(for candidate: ScheduleItem, excludingID: UUID? = nil) -> [ScheduleItem] {
        items.filter { existing in
            if let excludingID, existing.id == excludingID { return false }
            return existing.overlaps(with: candidate, totalWeeks: term.totalWeeks)
        }
    }

    public func timeRangeText(for item: ScheduleItem) -> String {
        timeRangeText(startSlot: item.startSlot, endSlot: item.endSlot)
    }

    public func timeRangeText(startSlot: Int, endSlot: Int) -> String {
        let start = timeSlots.first(where: { $0.index == startSlot })?.startTime ?? ""
        let end = timeSlots.first(where: { $0.index == endSlot })?.endTime ?? ""
        if start.isEmpty || end.isEmpty {
            return startSlot == endSlot ? "第\(startSlot)节" : "第\(startSlot)-\(endSlot)节"
        }
        return "\(start)-\(end)"
    }

    public func nearestSlotIndex(forMinutes minutes: Int, isEnd: Bool = false) -> Int {
        guard !timeSlots.isEmpty else { return 1 }
        var best = timeSlots[0].index
        var bestDiff = Int.max
        for slot in timeSlots {
            let ref = isEnd ? slot.endMinutes : slot.startMinutes
            let diff = abs(ref - minutes)
            if diff < bestDiff {
                bestDiff = diff
                best = slot.index
            }
        }
        return best
    }

    // MARK: Mutations

    public func addItem(_ item: ScheduleItem) {
        pushUndoSnapshot()
        var normalized = item
        let maxSlot = max(1, timeSlots.count)
        normalized.startSlot = max(1, min(maxSlot, normalized.startSlot))
        normalized.endSlot = max(normalized.startSlot, min(maxSlot, normalized.endSlot))
        items.append(normalized)
        save()
    }

    public func updateItem(_ item: ScheduleItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        pushUndoSnapshot()
        var normalized = item
        let maxSlot = max(1, timeSlots.count)
        normalized.startSlot = max(1, min(maxSlot, normalized.startSlot))
        normalized.endSlot = max(normalized.startSlot, min(maxSlot, normalized.endSlot))
        items[idx] = normalized
        save()
    }

    @discardableResult
    public func moveItem(id: UUID, toWeekday weekday: Int, startSlot: Int, endSlot: Int) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        let maxSlot = max(1, timeSlots.count)
        let clampedWeekday = max(1, min(7, weekday))
        let clampedStart = max(1, min(maxSlot, min(startSlot, endSlot)))
        let clampedEnd = max(clampedStart, min(maxSlot, max(startSlot, endSlot)))

        let current = items[idx]
        guard current.weekday != clampedWeekday ||
              current.startSlot != clampedStart ||
              current.endSlot != clampedEnd else {
            return false
        }

        pushUndoSnapshot()
        var updated = current
        updated.weekday = clampedWeekday
        updated.startSlot = clampedStart
        updated.endSlot = clampedEnd
        items[idx] = updated
        save()
        return true
    }

    @discardableResult
    public func deleteItem(id: UUID) -> ScheduleItem? {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        pushUndoSnapshot()
        let removed = items.remove(at: idx)
        save()
        return removed
    }

    /// Atomically moves a single week's occurrence of a recurring schedule into a new item (supports single-step undo).
    @discardableResult
    public func rescheduleSingleOccurrence(id: UUID, fromWeek: Int, newItem: ScheduleItem) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        let remainingWeeks = term.activeWeeks(for: items[idx].weekRule).filter { $0 != fromWeek }
        pushUndoSnapshot()

        if remainingWeeks.isEmpty {
            items.remove(at: idx)
        } else {
            items[idx].weekRule = .custom(remainingWeeks)
        }

        var normalized = newItem
        let maxSlot = max(1, timeSlots.count)
        normalized.startSlot = max(1, min(maxSlot, normalized.startSlot))
        normalized.endSlot = max(normalized.startSlot, min(maxSlot, normalized.endSlot))
        items.append(normalized)
        save()
        return true
    }

    public func updateTerm(_ newTerm: TermConfig) {
        pushUndoSnapshot()
        term = newTerm
        selectedWeek = min(selectedWeek, term.totalWeeks)
        save()
    }

    public func updateTimeSlots(_ newSlots: [TimeSlot]) {
        pushUndoSnapshot()
        timeSlots = newSlots.enumerated().map { idx, slot in
            TimeSlot(index: idx + 1, startTime: slot.startTime, endTime: slot.endTime)
        }
        save()
    }

    // MARK: Persistence

    public func save() {
        guard let url = storageURL else { return }
        let snapshot = ScheduleSnapshot(term: term, timeSlots: timeSlots, items: items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func load() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let snapshot = try? decoder.decode(ScheduleSnapshot.self, from: data) {
            term = snapshot.term
            timeSlots = snapshot.timeSlots.isEmpty ? TimeSlot.defaultSlots : snapshot.timeSlots
            items = snapshot.items
        }
    }

    // MARK: Sample Data

    public static func sampleItems() -> [ScheduleItem] {
        [
            ScheduleItem(
                title: "深度学习原理",
                location: "图灵楼 302",
                notes: "带笔记本电脑，第 4 周有实验展示",
                color: .indigo,
                weekday: 1,
                startSlot: 1,
                endSlot: 2,
                weekRule: .all
            ),
            ScheduleItem(
                title: "算法设计与分析",
                location: "教 A-204",
                notes: "课后提交 LeetCode 练习",
                color: .blue,
                weekday: 2,
                startSlot: 3,
                endSlot: 4,
                weekRule: .all
            ),
            ScheduleItem(
                title: "课题组每周例会",
                location: "科研楼 510",
                notes: "汇报本周实验进展",
                color: .orange,
                weekday: 3,
                startSlot: 5,
                endSlot: 6,
                weekRule: .all
            ),
            ScheduleItem(
                title: "嵌入式系统实验",
                location: "工程中心 B108",
                notes: "单周上机实验",
                color: .teal,
                weekday: 4,
                startSlot: 5,
                endSlot: 7,
                weekRule: .odd
            ),
            ScheduleItem(
                title: "论文精读研讨",
                location: "图书馆研讨室 2",
                notes: "双周轮流分享",
                color: .purple,
                weekday: 5,
                startSlot: 3,
                endSlot: 4,
                weekRule: .even
            ),
            ScheduleItem(
                title: "羽毛球锻炼",
                location: "体育馆 4 号场",
                notes: "记得带拍子和水",
                color: .green,
                weekday: 5,
                startSlot: 9,
                endSlot: 10,
                weekRule: .all
            )
        ]
    }
}

// MARK: - Drag & Resize Slot Calculation

public struct DragSlotTarget: Equatable, Sendable {
    public let weekday: Int
    public let startSlot: Int
    public let endSlot: Int

    public init(weekday: Int, startSlot: Int, endSlot: Int) {
        self.weekday = weekday
        self.startSlot = startSlot
        self.endSlot = endSlot
    }

    public var slotSpan: Int {
        max(1, endSlot - startSlot + 1)
    }
}

public enum TimetableDragCalculator {
    /// Computes the snapped target weekday and slot range when dragging an item by `(deltaX, deltaY)`.
    public static func movedTarget(
        weekday: Int,
        startSlot: Int,
        slotSpan: Int,
        deltaX: Double,
        deltaY: Double,
        dayWidth: Double,
        rowHeight: Double,
        totalSlots: Int
    ) -> DragSlotTarget {
        let safeDayWidth = max(1, dayWidth)
        let safeRowHeight = max(1, rowHeight)
        let safeTotalSlots = max(1, totalSlots)
        let span = max(1, min(safeTotalSlots, slotSpan))

        let colDelta = Int((deltaX / safeDayWidth).rounded())
        let rowDelta = Int((deltaY / safeRowHeight).rounded())

        let targetWeekday = max(1, min(7, weekday + colDelta))
        let maxStart = max(1, safeTotalSlots - span + 1)
        let targetStart = max(1, min(maxStart, startSlot + rowDelta))
        let targetEnd = targetStart + span - 1

        return DragSlotTarget(weekday: targetWeekday, startSlot: targetStart, endSlot: targetEnd)
    }

    /// Computes the snapped target slot range when resizing an item's top or bottom edge by `deltaY`.
    public static func resizedTarget(
        weekday: Int,
        startSlot: Int,
        endSlot: Int,
        isTopEdge: Bool,
        deltaY: Double,
        rowHeight: Double,
        totalSlots: Int
    ) -> DragSlotTarget {
        let safeRowHeight = max(1, rowHeight)
        let safeTotalSlots = max(1, totalSlots)
        let rowDelta = Int((deltaY / safeRowHeight).rounded())

        if isTopEdge {
            let newStart = max(1, min(endSlot, startSlot + rowDelta))
            return DragSlotTarget(weekday: weekday, startSlot: newStart, endSlot: endSlot)
        } else {
            let newEnd = max(startSlot, min(safeTotalSlots, endSlot + rowDelta))
            return DragSlotTarget(weekday: weekday, startSlot: startSlot, endSlot: newEnd)
        }
    }
}
