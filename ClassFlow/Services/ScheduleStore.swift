import Foundation
import SwiftUI

@MainActor
final class ScheduleStore: ObservableObject {
    @Published var courses: [Course] = []
    @Published var events: [ScheduleEvent] = []
    @Published var settings: ScheduleSettings = ScheduleSettings()
    @Published var selectedWeek: Int = 1
    @Published var courseLayerPriority: [UUID: Int] = [:]

    private static let layerPriorityKey = "classflow_course_layer_priority"

    private static var documentsDirectory: URL {
        if let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            return url
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Documents", isDirectory: true)
    }

    private static var coursesURL: URL {
        documentsDirectory.appendingPathComponent("classflow_courses.json")
    }

    private static var eventsURL: URL {
        documentsDirectory.appendingPathComponent("classflow_events.json")
    }

    private static var settingsURL: URL {
        documentsDirectory.appendingPathComponent("classflow_settings.json")
    }

    init() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: Self.settingsURL),
           let savedSettings = try? decoder.decode(ScheduleSettings.self, from: data) {
            settings = savedSettings
        } else {
            settings = ScheduleSettings()
        }

        if let data = try? Data(contentsOf: Self.coursesURL),
           let savedCourses = try? decoder.decode([Course].self, from: data) {
            courses = savedCourses
        } else {
            courses = []
        }

        if let data = try? Data(contentsOf: Self.eventsURL),
           let savedEvents = try? decoder.decode([ScheduleEvent].self, from: data) {
            events = savedEvents
        } else {
            events = []
        }

        selectedWeek = settings.currentWeek()

        if let savedPriority = UserDefaults.standard.dictionary(forKey: Self.layerPriorityKey) as? [String: Int] {
            var restored: [UUID: Int] = [:]
            for (key, value) in savedPriority {
                if let id = UUID(uuidString: key) {
                    restored[id] = value
                }
            }
            courseLayerPriority = restored
        }
    }

    // MARK: - Course Layer Priority

    func layerPriority(for id: UUID) -> Int {
        courseLayerPriority[id] ?? 0
    }

    func bringCourseToFront(_ id: UUID) {
        let maxPriority = courseLayerPriority.values.max() ?? 0
        courseLayerPriority[id] = maxPriority + 1
        let encoded = Dictionary(uniqueKeysWithValues: courseLayerPriority.map { ($0.key.uuidString, $0.value) })
        UserDefaults.standard.set(encoded, forKey: Self.layerPriorityKey)
    }

    // MARK: - Course CRUD

    func addCourse(_ course: Course) {
        courses.append(course)
        saveCourses()
    }

    func updateCourse(_ course: Course) {
        guard let index = courses.firstIndex(where: { $0.id == course.id }) else {
            return
        }
        courses[index] = course
        saveCourses()
    }

    func deleteCourse(_ course: Course) {
        deleteCourse(id: course.id)
    }

    func deleteCourse(id: UUID) {
        courses.removeAll { $0.id == id }
        saveCourses()
    }

    func replaceAll(with newCourses: [Course]) {
        courses = newCourses
        saveCourses()
    }

    func merge(with newCourses: [Course]) {
        guard !newCourses.isEmpty else { return }

        for incoming in newCourses {
            let normalized = Course(
                id: incoming.id,
                name: incoming.name.trimmingCharacters(in: .whitespacesAndNewlines),
                teacher: incoming.teacher.trimmingCharacters(in: .whitespacesAndNewlines),
                location: incoming.location.trimmingCharacters(in: .whitespacesAndNewlines),
                dayOfWeek: incoming.dayOfWeek,
                startSection: max(1, incoming.startSection),
                endSection: max(1, incoming.endSection),
                weeks: incoming.weeks,
                colorIndex: incoming.colorIndex,
                note: incoming.note
            )
            let key = mergeKey(for: normalized)

            if let index = courses.firstIndex(where: { mergeKey(for: $0) == key }) {
                var existing = courses[index]
                existing.weeks = Array(Set(existing.weeks).union(normalized.weeks)).sorted()
                if existing.teacher.isEmpty && !normalized.teacher.isEmpty {
                    existing.teacher = normalized.teacher
                }
                if existing.location.isEmpty && !normalized.location.isEmpty {
                    existing.location = normalized.location
                }
                if existing.note.isEmpty && !normalized.note.isEmpty {
                    existing.note = normalized.note
                }
                courses[index] = existing
            } else {
                courses.append(normalized)
            }
        }
        saveCourses()
    }

    func clearAll() {
        courses.removeAll()
        saveCourses()
    }

    // MARK: - Event CRUD

    func addEvent(_ event: ScheduleEvent) {
        events.append(event)
        saveEvents()
    }

    func updateEvent(_ event: ScheduleEvent) {
        guard let index = events.firstIndex(where: { $0.id == event.id }) else {
            return
        }
        events[index] = event
        saveEvents()
    }

    func deleteEvent(_ event: ScheduleEvent) {
        events.removeAll { $0.id == event.id }
        saveEvents()
    }

    func events(on date: Date) -> [ScheduleEvent] {
        events
            .filter { Calendar.current.isDate($0.startDate, inSameDayAs: date) }
            .sorted { $0.startDate < $1.startDate }
    }

    func upcomingEvents(from date: Date = Date(), limit: Int = 8) -> [ScheduleEvent] {
        guard limit > 0 else { return [] }
        let upcoming = events
            .filter { $0.endDate >= date }
            .sorted { $0.startDate < $1.startDate }
        return Array(upcoming.prefix(limit))
    }

    // MARK: - Navigation & Query

    func jumpToCurrentWeek() {
        selectedWeek = settings.currentWeek()
    }

    func courses(forDay day: Int, week: Int, includeInactive: Bool) -> [Course] {
        let dayCourses = courses.filter { $0.dayOfWeek == day }
        let filtered = includeInactive
            ? dayCourses
            : dayCourses.filter { $0.isActive(inWeek: week) }
        return filtered.sorted { first, second in
            if first.startSection != second.startSection {
                return first.startSection < second.startSection
            }
            if first.endSection != second.endSection {
                return first.endSection < second.endSection
            }
            if first.name != second.name {
                return first.name < second.name
            }
            return first.id.uuidString < second.id.uuidString
        }
    }

    // MARK: - Sample Schedule

    func loadSampleSchedule() {
        let fullWeeks = Array(1...16)
        let oddWeeks = Array(stride(from: 1, through: 15, by: 2))
        let evenWeeks = Array(stride(from: 2, through: 16, by: 2))

        let samples: [Course] = [
            Course(
                name: "高等数学A",
                teacher: "张伟",
                location: "教A101",
                dayOfWeek: 1,
                startSection: 1,
                endSection: 2,
                weeks: fullWeeks,
                colorIndex: Course.defaultColorIndex(for: "高等数学A"),
                note: "函数、极限与连续"
            ),
            Course(
                name: "大学英语",
                teacher: "李娜",
                location: "外语楼203",
                dayOfWeek: 1,
                startSection: 3,
                endSection: 4,
                weeks: fullWeeks,
                colorIndex: Course.defaultColorIndex(for: "大学英语"),
                note: "视听说综合"
            ),
            Course(
                name: "数据结构",
                teacher: "王强",
                location: "计算机楼305",
                dayOfWeek: 2,
                startSection: 1,
                endSection: 2,
                weeks: fullWeeks,
                colorIndex: Course.defaultColorIndex(for: "数据结构"),
                note: "线性表、树与图"
            ),
            Course(
                name: "软件工程",
                teacher: "刘洋",
                location: "计算机楼401",
                dayOfWeek: 2,
                startSection: 5,
                endSection: 7,
                weeks: oddWeeks,
                colorIndex: Course.defaultColorIndex(for: "软件工程"),
                note: "单周连上三节，项目实践"
            ),
            Course(
                name: "计算机网络",
                teacher: "陈静",
                location: "信息楼402",
                dayOfWeek: 3,
                startSection: 3,
                endSection: 4,
                weeks: evenWeeks,
                colorIndex: Course.defaultColorIndex(for: "计算机网络"),
                note: "双周上课，TCP/IP 协议栈"
            ),
            Course(
                name: "操作系统",
                teacher: "周涛",
                location: "计算机楼302",
                dayOfWeek: 3,
                startSection: 9,
                endSection: 10,
                weeks: fullWeeks,
                colorIndex: Course.defaultColorIndex(for: "操作系统"),
                note: "进程、内存与文件系统"
            ),
            Course(
                name: "体育（篮球）",
                teacher: "赵磊",
                location: "东区篮球场",
                dayOfWeek: 4,
                startSection: 7,
                endSection: 8,
                weeks: fullWeeks,
                colorIndex: Course.defaultColorIndex(for: "体育（篮球）"),
                note: "请穿运动鞋"
            ),
            Course(
                name: "毛泽东思想和中国特色社会主义理论体系概论",
                teacher: "孙芳",
                location: "教B201",
                dayOfWeek: 5,
                startSection: 3,
                endSection: 4,
                weeks: fullWeeks,
                colorIndex: Course.defaultColorIndex(for: "毛泽东思想和中国特色社会主义理论体系概论"),
                note: "毛概"
            )
        ]

        courses = samples
        saveCourses()
    }

    // MARK: - Import

    func parseImportFile(at url: URL) throws -> ScheduleImportResult {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try ScheduleParser.parse(url: url)
    }

    // MARK: - Persistence

    func saveSettings() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        Self.ensureDocumentsDirectory()
        try? data.write(to: Self.settingsURL, options: .atomic)
    }

    func updateSettings(_ newSettings: ScheduleSettings) {
        settings = newSettings
        selectedWeek = min(max(selectedWeek, 1), max(1, settings.totalWeeks))
        saveSettings()
    }

    private func saveCourses() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(courses) else { return }
        Self.ensureDocumentsDirectory()
        try? data.write(to: Self.coursesURL, options: .atomic)
    }

    private func saveEvents() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(events) else { return }
        Self.ensureDocumentsDirectory()
        try? data.write(to: Self.eventsURL, options: .atomic)
    }

    private static func ensureDocumentsDirectory() {
        let directory = documentsDirectory
        let manager = FileManager.default
        if !manager.fileExists(atPath: directory.path) {
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    private func mergeKey(for course: Course) -> String {
        let normalizedName = course.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return "\(normalizedName)|\(course.dayOfWeek)|\(course.startSection)|\(course.endSection)"
    }
}
