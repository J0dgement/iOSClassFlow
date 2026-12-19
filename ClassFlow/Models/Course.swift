import SwiftUI

struct Course: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var teacher: String = ""
    var location: String = ""
    var dayOfWeek: Int
    var startSection: Int
    var endSection: Int
    var weeks: [Int]
    var colorIndex: Int
    var note: String = ""

    init(
        id: UUID = UUID(),
        name: String,
        teacher: String = "",
        location: String = "",
        dayOfWeek: Int,
        startSection: Int,
        endSection: Int,
        weeks: [Int],
        colorIndex: Int,
        note: String = ""
    ) {
        self.id = id
        self.name = name
        self.teacher = teacher
        self.location = location
        self.dayOfWeek = dayOfWeek
        self.startSection = startSection
        self.endSection = max(startSection, endSection)
        self.weeks = Array(Set(weeks)).sorted()
        self.colorIndex = colorIndex
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case teacher
        case location
        case dayOfWeek
        case startSection
        case endSection
        case weeks
        case colorIndex
        case note
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName = try container.decode(String.self, forKey: .name)
        let decodedStart = try container.decode(Int.self, forKey: .startSection)
        let decodedEnd = try container.decode(Int.self, forKey: .endSection)
        let decodedWeeks = try container.decodeIfPresent([Int].self, forKey: .weeks) ?? []
        let decodedColor = try container.decodeIfPresent(Int.self, forKey: .colorIndex)
            ?? Course.defaultColorIndex(for: decodedName)
        let decodedID = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let decodedTeacher = try container.decodeIfPresent(String.self, forKey: .teacher) ?? ""
        let decodedLocation = try container.decodeIfPresent(String.self, forKey: .location) ?? ""
        let decodedDay = try container.decode(Int.self, forKey: .dayOfWeek)
        let decodedNote = try container.decodeIfPresent(String.self, forKey: .note) ?? ""

        self.init(
            id: decodedID,
            name: decodedName,
            teacher: decodedTeacher,
            location: decodedLocation,
            dayOfWeek: decodedDay,
            startSection: decodedStart,
            endSection: decodedEnd,
            weeks: decodedWeeks,
            colorIndex: decodedColor,
            note: decodedNote
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(teacher, forKey: .teacher)
        try container.encode(location, forKey: .location)
        try container.encode(dayOfWeek, forKey: .dayOfWeek)
        try container.encode(startSection, forKey: .startSection)
        try container.encode(endSection, forKey: .endSection)
        try container.encode(weeks, forKey: .weeks)
        try container.encode(colorIndex, forKey: .colorIndex)
        try container.encode(note, forKey: .note)
    }

    var sectionCount: Int {
        max(1, endSection - startSection + 1)
    }

    func isActive(inWeek week: Int) -> Bool {
        weeks.contains(week)
    }

    var weeksDescription: String {
        let normalized = Array(Set(weeks.filter { $0 > 0 })).sorted()
        guard !normalized.isEmpty else { return "未设置" }

        if normalized.count >= 2 {
            var isUniformStepTwo = true
            for index in 1..<normalized.count where normalized[index] - normalized[index - 1] != 2 {
                isUniformStepTwo = false
                break
            }
            if isUniformStepTwo {
                let first = normalized[0]
                let last = normalized[normalized.count - 1]
                let suffix = first % 2 == 1 ? "单" : "双"
                return "\(first)-\(last)周(\(suffix))"
            }
        }

        var segments: [(start: Int, end: Int, step: Int)] = []
        var index = 0
        while index < normalized.count {
            let start = normalized[index]
            if index + 1 < normalized.count && normalized[index + 1] - start == 2 {
                var endIndex = index + 1
                while endIndex + 1 < normalized.count
                    && normalized[endIndex + 1] - normalized[endIndex] == 2 {
                    endIndex += 1
                }
                segments.append((start: start, end: normalized[endIndex], step: 2))
                index = endIndex + 1
            } else {
                var endIndex = index
                while endIndex + 1 < normalized.count
                    && normalized[endIndex + 1] - normalized[endIndex] == 1 {
                    endIndex += 1
                }
                segments.append((start: start, end: normalized[endIndex], step: 1))
                index = endIndex + 1
            }
        }

        let containsAlternating = segments.contains { $0.step == 2 }
        if containsAlternating {
            return segments.map { segment in
                if segment.step == 2 {
                    let suffix = segment.start % 2 == 1 ? "单" : "双"
                    return "\(segment.start)-\(segment.end)周(\(suffix))"
                }
                if segment.start == segment.end {
                    return "\(segment.start)周"
                }
                return "\(segment.start)-\(segment.end)周"
            }.joined(separator: ",")
        }

        let plain = segments.map { segment in
            segment.start == segment.end
                ? "\(segment.start)"
                : "\(segment.start)-\(segment.end)"
        }.joined(separator: ",")
        return plain + "周"
    }

    var dayName: String {
        switch dayOfWeek {
        case 1: return "周一"
        case 2: return "周二"
        case 3: return "周三"
        case 4: return "周四"
        case 5: return "周五"
        case 6: return "周六"
        case 7: return "周日"
        default: return "未知"
        }
    }

    var sectionRangeDescription: String {
        let lower = min(startSection, endSection)
        let upper = max(startSection, endSection)
        if lower == upper {
            return "第\(lower)节"
        }
        return "第\(lower)-\(upper)节"
    }

    static func defaultColorIndex(for name: String) -> Int {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed.isEmpty ? name : trimmed
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return Int(hash % 12)
    }
}

struct CoursePaletteColor {
    let background: Color
    let accent: Color
    let border: Color
}

enum CourseColorPalette {
    static let colors: [CoursePaletteColor] = [
        makeColor(red: 0.15, green: 0.45, blue: 0.90),
        makeColor(red: 0.05, green: 0.55, blue: 0.56),
        makeColor(red: 0.20, green: 0.60, blue: 0.34),
        makeColor(red: 0.90, green: 0.49, blue: 0.12),
        makeColor(red: 0.85, green: 0.27, blue: 0.46),
        makeColor(red: 0.52, green: 0.32, blue: 0.84),
        makeColor(red: 0.30, green: 0.36, blue: 0.82),
        makeColor(red: 0.84, green: 0.27, blue: 0.28),
        makeColor(red: 0.06, green: 0.50, blue: 0.68),
        makeColor(red: 0.62, green: 0.42, blue: 0.26),
        makeColor(red: 0.72, green: 0.54, blue: 0.06),
        makeColor(red: 0.72, green: 0.28, blue: 0.66)
    ]

    static func palette(for index: Int) -> CoursePaletteColor {
        let count = colors.count
        guard count > 0 else {
            return CoursePaletteColor(
                background: Color.clear,
                accent: Color.accentColor,
                border: Color.clear
            )
        }
        let normalized = ((index % count) + count) % count
        return colors[normalized]
    }

    private static func makeColor(red: Double, green: Double, blue: Double) -> CoursePaletteColor {
        let accent = Color(red: red, green: green, blue: blue)
        return CoursePaletteColor(
            background: accent.opacity(0.16),
            accent: accent,
            border: accent.opacity(0.35)
        )
    }
}
