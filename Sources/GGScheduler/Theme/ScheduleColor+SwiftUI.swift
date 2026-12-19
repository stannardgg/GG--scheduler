import SwiftUI
import GGSchedulerCore

extension ScheduleColor {
    var swiftUIColor: Color {
        switch self {
        case .blue: return .blue
        case .indigo: return .indigo
        case .teal: return .teal
        case .green: return .green
        case .orange: return .orange
        case .pink: return .pink
        case .purple: return .purple
        case .red: return .red
        }
    }

    var cardBackground: Color {
        swiftUIColor.opacity(0.16)
    }

    var cardBorder: Color {
        swiftUIColor.opacity(0.45)
    }
}
