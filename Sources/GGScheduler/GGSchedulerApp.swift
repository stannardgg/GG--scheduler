import SwiftUI
import AppKit
import GGSchedulerCore

@main
struct GGSchedulerApp: App {
    @State private var store: ScheduleStore
    @State private var agent: ScheduleAgent

    init() {
        let s = ScheduleStore()
        _store = State(initialValue: s)
        _agent = State(initialValue: ScheduleAgent(store: s))
    }

    var body: some Scene {
        WindowGroup("GG日程", id: "main") {
            ContentView(store: store, agent: agent)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowToolbarStyle(.unified)

        MenuBarExtra {
            MenuBarView(store: store)
        } label: {
            if let next = store.nextUpcomingItem() {
                Label("\(next.item.title) \(next.startTime)", systemImage: "calendar")
            } else {
                Label("GG日程", systemImage: "calendar")
            }
        }
        .menuBarExtraStyle(.window)
    }
}
