import SwiftUI
import GGSchedulerCore

struct MenuBarView: View {
    @Bindable var store: ScheduleStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("今日日程 · 第\(store.currentWeek)周")
                    .font(.headline)
                Spacer()
                Text(ScheduleItem.weekdayName(for: Calendar.iso8601Monday.mondayBasedWeekday(for: Date())))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let next = store.nextUpcomingItem() {
                VStack(alignment: .leading, spacing: 4) {
                    Text(next.isOngoing ? "正在进行" : "下一项")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(next.item.title)
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 6) {
                        Text("\(next.startTime)-\(next.endTime)")
                            .font(.caption.monospacedDigit())
                        if !next.item.location.isEmpty {
                            Text("· \(next.item.location)")
                                .font(.caption)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(next.item.color.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Text("今天没有更多日程安排")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }

            let todayItems = store.items(on: Date())
            if !todayItems.isEmpty {
                Divider()
                ForEach(todayItems) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.color.swiftUIColor)
                            .frame(width: 7, height: 7)
                        Text(item.title)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        Text(store.timeRangeText(for: item))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            HStack {
                Button("打开主窗口") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("退出") {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(12)
        .frame(width: 280)
    }
}
