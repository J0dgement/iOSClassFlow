import Foundation

struct SectionTime: Identifiable, Codable, Hashable {
    var id: Int
    var start: String
    var end: String
}

enum SectionTimePreset: String, CaseIterable, Identifiable {
    case standard800
    case standard830

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard800:
            return "标准高校作息（8:00 开始）"
        case .standard830:
            return "早八半作息（8:30 开始）"
        }
    }

    var sectionTimes: [SectionTime] {
        switch self {
        case .standard800:
            return [
                SectionTime(id: 1, start: "08:00", end: "08:45"),
                SectionTime(id: 2, start: "08:55", end: "09:40"),
                SectionTime(id: 3, start: "10:00", end: "10:45"),
                SectionTime(id: 4, start: "10:55", end: "11:40"),
                SectionTime(id: 5, start: "14:00", end: "14:45"),
                SectionTime(id: 6, start: "14:55", end: "15:40"),
                SectionTime(id: 7, start: "16:00", end: "16:45"),
                SectionTime(id: 8, start: "16:55", end: "17:40"),
                SectionTime(id: 9, start: "19:00", end: "19:45"),
                SectionTime(id: 10, start: "19:55", end: "20:40"),
                SectionTime(id: 11, start: "20:50", end: "21:35"),
                SectionTime(id: 12, start: "21:40", end: "22:25")
            ]
        case .standard830:
            return [
                SectionTime(id: 1, start: "08:30", end: "09:15"),
                SectionTime(id: 2, start: "09:25", end: "10:10"),
                SectionTime(id: 3, start: "10:30", end: "11:15"),
                SectionTime(id: 4, start: "11:25", end: "12:10"),
                SectionTime(id: 5, start: "14:10", end: "14:55"),
                SectionTime(id: 6, start: "15:05", end: "15:50"),
                SectionTime(id: 7, start: "16:10", end: "16:55"),
                SectionTime(id: 8, start: "17:05", end: "17:50"),
                SectionTime(id: 9, start: "19:00", end: "19:45"),
                SectionTime(id: 10, start: "19:55", end: "20:40"),
                SectionTime(id: 11, start: "20:50", end: "21:35"),
                SectionTime(id: 12, start: "21:40", end: "22:25")
            ]
        }
    }
}

struct ScheduleSettings: Codable, Equatable {
    var semesterName: String = "2026-2027学年 秋季学期"
    var semesterStartDate: Date = ScheduleSettings.mondayOfWeek(containing: Date())
    var totalWeeks: Int = 20
    var totalSections: Int = 12
    var showWeekend: Bool = true
    var showNonCurrentWeekCourses: Bool = true
    var sectionTimes: [SectionTime] = ScheduleSettings.defaultSectionTimes

    static let defaultSectionTimes: [SectionTime] = Array(SectionTimePreset.standard800.sectionTimes.prefix(12))

    static func mondayOfWeek(containing date: Date) -> Date {
        let calendar = makeCalendar()
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay)
        let daysSinceMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysSinceMonday, to: startOfDay) ?? startOfDay
    }

    func currentWeek(for date: Date = Date()) -> Int {
        let calendar = Self.makeCalendar()
        let start = ScheduleSettings.mondayOfWeek(containing: semesterStartDate)
        let target = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: start, to: target).day ?? 0

        let weekOffset: Int
        if days >= 0 {
            weekOffset = days / 7
        } else {
            weekOffset = -((-days + 6) / 7)
        }
        let week = weekOffset + 1
        let upperBound = max(1, totalWeeks)
        return min(max(week, 1), upperBound)
    }

    func datesForWeek(_ week: Int) -> [Date] {
        let calendar = Self.makeCalendar()
        let base = ScheduleSettings.mondayOfWeek(containing: semesterStartDate)
        let weekOffset = (week - 1) * 7
        var dates: [Date] = []
        dates.reserveCapacity(7)
        for dayOffset in 0..<7 {
            let totalOffset = weekOffset + dayOffset
            if let date = calendar.date(byAdding: .day, value: totalOffset, to: base) {
                dates.append(date)
            } else {
                dates.append(base.addingTimeInterval(Double(totalOffset) * 86400))
            }
        }
        return dates
    }

    func sectionTime(for section: Int) -> SectionTime? {
        sectionTimes.first { $0.id == section }
    }

    mutating func applyPreset(_ preset: SectionTimePreset) {
        sectionTimes = preset.sectionTimes
        if totalSections > sectionTimes.count {
            totalSections = sectionTimes.count
        }
        if totalSections < 1 {
            totalSections = 1
        }
    }

    private static func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        calendar.firstWeekday = 2
        return calendar
    }
}
