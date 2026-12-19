import EventKit
import Foundation
import UIKit

enum CalendarSyncError: LocalizedError {
    case accessDenied
    case noCalendarSource
    case noCourses

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "未获得日历权限，请在「设置 > 轻课 > 日历」中允许访问。"
        case .noCalendarSource:
            return "没有可用的日历源，请检查 iCloud 或系统日历账户。"
        case .noCourses:
            return "当前没有可同步的课程，请先导入或添加课程。"
        }
    }
}

struct CalendarSyncSummary {
    let syncedEventCount: Int
    let calendarTitle: String
}

@MainActor
enum CalendarSyncManager {
    static let calendarTitle = "轻课课表"

    static func sync(
        courses: [Course],
        events: [ScheduleEvent] = [],
        settings: ScheduleSettings,
        reminderMinutes: Int
    ) async throws -> CalendarSyncSummary {
        guard !courses.isEmpty || !events.isEmpty else { throw CalendarSyncError.noCourses }

        let store = EKEventStore()
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw CalendarSyncError.accessDenied }

        let calendar = try obtainCalendar(in: store)
        let range = syncRange(settings: settings, events: events)

        let oldEvents = Self.events(in: calendar, range: range, store: store)
        for event in oldEvents {
            try store.remove(event, span: .thisEvent, commit: false)
        }

        var count = 0
        for course in courses {
            let startTime = settings.sectionTime(for: course.startSection)?.start ?? "08:00"
            let endTime = settings.sectionTime(for: course.endSection)?.end ?? "09:40"
            let dayIndex = course.dayOfWeek - 1
            guard dayIndex >= 0, dayIndex < 7 else { continue }

            for week in course.weeks {
                let weekDates = settings.datesForWeek(week)
                guard dayIndex < weekDates.count else { continue }
                let day = weekDates[dayIndex]
                let startDate = makeDate(day: day, time: startTime, fallback: (8, 0))
                let endDate = makeDate(day: day, time: endTime, fallback: (9, 40))

                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                event.title = course.name
                event.location = course.location
                event.notes = makeNotes(for: course)
                event.startDate = startDate
                event.endDate = endDate > startDate ? endDate : startDate.addingTimeInterval(90 * 60)
                if reminderMinutes > 0 {
                    event.addAlarm(EKAlarm(relativeOffset: -Double(reminderMinutes * 60)))
                }
                try store.save(event, span: .thisEvent, commit: false)
                count += 1
            }
        }

        for item in events {
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = "[\(item.kind.rawValue)] \(item.title)"
            event.isAllDay = item.isAllDay
            event.startDate = item.startDate
            event.endDate = item.endDate > item.startDate
                ? item.endDate
                : item.startDate.addingTimeInterval(60 * 60)
            event.location = item.location
            event.notes = item.note
            if !item.isAllDay && reminderMinutes > 0 {
                event.addAlarm(EKAlarm(relativeOffset: -Double(reminderMinutes * 60)))
            }
            try store.save(event, span: .thisEvent, commit: false)
            count += 1
        }

        try store.commit()
        return CalendarSyncSummary(syncedEventCount: count, calendarTitle: calendarTitle)
    }

    static func clearSyncedEvents(settings: ScheduleSettings) async throws -> Int {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw CalendarSyncError.accessDenied }

        guard let calendar = store.calendars(for: .event).first(where: { $0.title == calendarTitle }) else {
            return 0
        }
        let range = semesterRange(settings)
        let oldEvents = Self.events(in: calendar, range: range, store: store)
        guard !oldEvents.isEmpty else { return 0 }

        for event in oldEvents {
            try store.remove(event, span: .thisEvent, commit: false)
        }
        try store.commit()
        return oldEvents.count
    }

    // MARK: - Helpers

    private static func obtainCalendar(in store: EKEventStore) throws -> EKCalendar {
        if let existing = store.calendars(for: .event).first(where: { $0.title == calendarTitle }) {
            return existing
        }
        let sources = store.sources
        let source = sources.first(where: { $0.sourceType == .calDAV && $0.title == "iCloud" })
            ?? sources.first(where: { $0.sourceType == .calDAV })
            ?? store.defaultCalendarForNewEvents?.source
            ?? sources.first(where: { $0.sourceType == .local })
        guard let chosenSource = source else { throw CalendarSyncError.noCalendarSource }

        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = calendarTitle
        calendar.source = chosenSource
        calendar.cgColor = UIColor.systemBlue.cgColor
        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    private static func syncRange(
        settings: ScheduleSettings,
        events: [ScheduleEvent]
    ) -> (start: Date, end: Date) {
        let base = semesterRange(settings)
        guard !events.isEmpty else { return base }
        let calendar = Calendar.current
        var lower = base.start
        var upper = base.end
        for item in events {
            if let dayBefore = calendar.date(byAdding: .day, value: -1, to: item.startDate) {
                lower = min(lower, dayBefore)
            }
            if let dayAfter = calendar.date(byAdding: .day, value: 1, to: item.endDate) {
                upper = max(upper, dayAfter)
            }
        }
        return (lower, upper)
    }

    private static func semesterRange(_ settings: ScheduleSettings) -> (start: Date, end: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let semesterStart = calendar.startOfDay(for: settings.semesterStartDate)
        let lower = calendar.date(byAdding: .day, value: -7, to: semesterStart)
            ?? semesterStart.addingTimeInterval(-7 * 86400)
        let totalDays = max(1, settings.totalWeeks) * 7 + 30
        let upper = calendar.date(byAdding: .day, value: totalDays, to: semesterStart)
            ?? semesterStart.addingTimeInterval(Double(totalDays) * 86400)
        return (lower, upper)
    }

    private static func events(
        in calendar: EKCalendar,
        range: (start: Date, end: Date),
        store: EKEventStore
    ) -> [EKEvent] {
        let predicate = store.predicateForEvents(
            withStart: range.start,
            end: range.end,
            calendars: [calendar]
        )
        return store.events(matching: predicate)
    }

    private static func makeDate(day: Date, time: String, fallback: (hour: Int, minute: Int)) -> Date {
        let parts = time.split(separator: ":")
        let hour = (parts.count >= 2 ? Int(parts[0]) : nil) ?? fallback.hour
        let minute = (parts.count >= 2 ? Int(parts[1]) : nil) ?? fallback.minute
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let clampedHour = min(max(hour, 0), 23)
        let clampedMinute = min(max(minute, 0), 59)
        return calendar.date(
            bySettingHour: clampedHour,
            minute: clampedMinute,
            second: 0,
            of: day
        ) ?? day
    }

    private static func makeNotes(for course: Course) -> String {
        var lines = [course.sectionRangeDescription]
        let teacher = course.teacher.trimmingCharacters(in: .whitespacesAndNewlines)
        if !teacher.isEmpty {
            lines.append("教师：\(teacher)")
        }
        let note = course.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            lines.append("备注：\(note)")
        }
        return lines.joined(separator: "\n")
    }
}
