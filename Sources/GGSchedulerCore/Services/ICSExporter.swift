import Foundation

public enum ICSExporter {
    public static func export(term: TermConfig, timeSlots: [TimeSlot], items: [ScheduleItem]) -> String {
        var lines: [String] = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//GG日程//Timetable//CN",
            "CALSCALE:GREGORIAN",
            "METHOD:PUBLISH",
            "X-WR-CALNAME:\(escape(term.name))"
        ]

        let cal = Calendar.iso8601Monday
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        formatter.timeZone = .current

        let stampFormatter = DateFormatter()
        stampFormatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        stampFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        let dtStamp = stampFormatter.string(from: Date())

        for item in items {
            guard let startSlot = timeSlots.first(where: { $0.index == item.startSlot }),
                  let endSlot = timeSlots.first(where: { $0.index == item.endSlot }) else {
                continue
            }

            for week in 1...term.totalWeeks where item.weekRule.matches(week: week) {
                let dayDate = term.date(forWeek: week, weekday: item.weekday, calendar: cal)
                guard let startDate = cal.date(byAdding: .minute, value: startSlot.startMinutes, to: dayDate),
                      let endDate = cal.date(byAdding: .minute, value: endSlot.endMinutes, to: dayDate) else {
                    continue
                }
                lines.append("BEGIN:VEVENT")
                lines.append("UID:\(item.id.uuidString)-W\(week)@ggscheduler")
                lines.append("DTSTAMP:\(dtStamp)")
                lines.append("DTSTART:\(formatter.string(from: startDate))")
                lines.append("DTEND:\(formatter.string(from: endDate))")
                lines.append("SUMMARY:\(escape(item.title))")
                if !item.location.isEmpty {
                    lines.append("LOCATION:\(escape(item.location))")
                }
                if !item.notes.isEmpty {
                    lines.append("DESCRIPTION:\(escape(item.notes))")
                }
                lines.append("END:VEVENT")
            }
        }

        lines.append("END:VCALENDAR")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}
