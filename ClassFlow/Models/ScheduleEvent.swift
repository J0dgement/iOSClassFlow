import SwiftUI

enum ScheduleEventKind: String, CaseIterable, Identifiable, Codable {
    case exam = "考试"
    case deadline = "作业"
    case activity = "日程"
    case other = "其他"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .exam:
            return "doc.text.magnifyingglass"
        case .deadline:
            return "checklist"
        case .activity:
            return "calendar.badge.clock"
        case .other:
            return "bookmark"
        }
    }

    var tintColor: Color {
        switch self {
        case .exam:
            return .red
        case .deadline:
            return .orange
        case .activity:
            return .blue
        case .other:
            return .purple
        }
    }
}

struct ScheduleEvent: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var kind: ScheduleEventKind = .exam
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool = false
    var location: String = ""
    var note: String = ""

    func daysUntil(from reference: Date = Date()) -> Int {
        let calendar = Calendar.current
        let fromDay = calendar.startOfDay(for: reference)
        let toDay = calendar.startOfDay(for: startDate)
        return calendar.dateComponents([.day], from: fromDay, to: toDay).day ?? 0
    }
}
