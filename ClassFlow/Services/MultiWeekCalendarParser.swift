import Foundation

/// Parser for multi-week horizontal calendar timetables (e.g., 3 weeks × 7 days per block,
/// cells encoded with `week-sectionPairs` anchor lines such as `1-010203` or `12-06070809101112`).
enum MultiWeekCalendarParser {
    private struct OccurrenceKey: Hashable {
        let week: Int
        let dayOfWeek: Int
        let startSection: Int
        let endSection: Int
        let name: String
        let teacher: String
        let location: String
    }

    private struct GroupKey: Hashable {
        let name: String
        let teacher: String
        let location: String
        let dayOfWeek: Int
        let startSection: Int
        let endSection: Int
    }

    private struct RawOccurrence {
        let week: Int
        let dayOfWeek: Int
        let startSection: Int
        let endSection: Int
        let name: String
        let teacher: String
        let location: String
        let note: String
    }

    static func parse(sheet: SpreadsheetSheet) -> ScheduleImportResult? {
        let rows = sheet.rows
        guard !rows.isEmpty else { return nil }

        // Detect whether this sheet matches the multi-week horizontal calendar layout:
        // either a row containing >= 2 "第N周" markers or >= 3 cells containing `week-0102...` anchor lines.
        let hasMultiWeekRow = rows.contains { row in
            row.reduce(0) { $0 + (extractWeekNumber(from: $1) != nil ? 1 : 0) } >= 2
        }
        let anchorCellCount = countAnchorCells(in: rows, stopAt: 3)
        guard hasMultiWeekRow || anchorCellCount >= 3 else { return nil }

        var seenOccurrences = Set<OccurrenceKey>()
        var occurrences: [RawOccurrence] = []
        var colToDay: [Int: Int] = [:]
        var colToWeek: [Int: Int] = [:]
        var maxDetectedWeek = 0

        let (startYear, detectedSemesterName) = extractSemesterMetadata(from: rows)
        var detectedStartDate: Date?

        for r in 0..<rows.count {
            let row = rows[r]

            // 1. Check for "第N周" header row
            let weekMarkers = extractWeekRowMarkers(row)
            if weekMarkers.count >= 2 {
                colToWeek = expandWeekColumns(markers: weekMarkers, totalCols: row.count)
                for (_, w) in weekMarkers {
                    if w > maxDetectedWeek { maxDetectedWeek = w }
                }

                // Try extracting first-week Monday date from the row right below "第1周"
                if detectedStartDate == nil,
                   let firstWeekCol = weekMarkers.first(where: { $0.1 == 1 })?.0,
                   r + 1 < rows.count,
                   firstWeekCol < rows[r + 1].count {
                    detectedStartDate = parseMonthDayDate(
                        rows[r + 1][firstWeekCol],
                        academicStartYear: startYear
                    )
                }
                continue
            }

            // 2. Check for weekday header row ("星期 | 一 | 二 | 三 | 四 | 五 | 六 | 日 | ...")
            let weekdayMap = extractWeekdayRow(row)
            if weekdayMap.count >= 5 {
                colToDay = weekdayMap
                continue
            }

            // 3. Parse data cells under active weekday columns
            guard !colToDay.isEmpty else { continue }
            for (col, dayOfWeek) in colToDay {
                guard col < row.count else { continue }
                let rawCell = row[col]
                guard !rawCell.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                let fallbackWeek = colToWeek[col]
                let parsed = parseCell(rawCell, dayOfWeek: dayOfWeek, fallbackWeek: fallbackWeek)
                for item in parsed {
                    if item.week > maxDetectedWeek { maxDetectedWeek = item.week }
                    let key = OccurrenceKey(
                        week: item.week,
                        dayOfWeek: item.dayOfWeek,
                        startSection: item.startSection,
                        endSection: item.endSection,
                        name: item.name,
                        teacher: item.teacher,
                        location: item.location
                    )
                    if seenOccurrences.insert(key).inserted {
                        occurrences.append(item)
                    }
                }
            }
        }

        guard !occurrences.isEmpty else { return nil }

        // Group identical recurring slots (same name, teacher, location, day, sections) across weeks
        var grouped: [GroupKey: [(week: Int, note: String)]] = [:]
        var orderedKeys: [GroupKey] = []

        for occ in occurrences {
            let gKey = GroupKey(
                name: occ.name,
                teacher: occ.teacher,
                location: occ.location,
                dayOfWeek: occ.dayOfWeek,
                startSection: occ.startSection,
                endSection: occ.endSection
            )
            if grouped[gKey] == nil {
                orderedKeys.append(gKey)
                grouped[gKey] = []
            }
            grouped[gKey]?.append((occ.week, occ.note))
        }

        let courses: [Course] = orderedKeys.compactMap { key in
            guard let entries = grouped[key], !entries.isEmpty else { return nil }
            let sortedEntries = entries.sorted { $0.week < $1.week }
            let weeks = Array(Set(sortedEntries.map(\.week))).sorted()
            let combinedNote = buildCombinedNote(from: sortedEntries)
            let colorKey = baseSubjectName(from: key.name)
            return Course(
                name: key.name,
                teacher: key.teacher,
                location: key.location,
                dayOfWeek: key.dayOfWeek,
                startSection: key.startSection,
                endSection: key.endSection,
                weeks: weeks,
                colorIndex: Course.defaultColorIndex(for: colorKey),
                note: combinedNote
            )
        }.sorted { lhs, rhs in
            if lhs.dayOfWeek != rhs.dayOfWeek { return lhs.dayOfWeek < rhs.dayOfWeek }
            if lhs.startSection != rhs.startSection { return lhs.startSection < rhs.startSection }
            return (lhs.weeks.first ?? 0) < (rhs.weeks.first ?? 0)
        }

        let totalWeeks = maxDetectedWeek > 0 ? maxDetectedWeek : nil
        return ScheduleImportResult(
            courses: courses,
            detectedFormat: sheet.format,
            parseMode: "多周日历课表",
            warnings: [],
            detectedSemesterStartDate: detectedStartDate,
            detectedTotalWeeks: totalWeeks,
            detectedSemesterName: detectedSemesterName
        )
    }

    // MARK: - Cell Parsing

    private static func parseCell(_ rawCell: String, dayOfWeek: Int, fallbackWeek: Int?) -> [RawOccurrence] {
        let normalized = rawCell
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n").map {
            $0.trimmingCharacters(in: CharacterSet.whitespaces)
        }

        // Trim only leading/trailing completely empty lines of the cell, keeping internal empty lines (empty location!)
        while let first = lines.first, first.isEmpty { lines.removeFirst() }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        guard !lines.isEmpty else { return [] }

        // Locate all `week-sectionPairs` anchor lines
        var anchors: [(index: Int, week: Int, startSection: Int, endSection: Int)] = []
        for (idx, line) in lines.enumerated() {
            if let parsed = parseWeekSectionAnchor(line) {
                anchors.append((idx, parsed.week, parsed.startSection, parsed.endSection))
            }
        }
        guard !anchors.isEmpty else { return [] }

        var results: [RawOccurrence] = []
        for i in 0..<anchors.count {
            let anchor = anchors[i]
            let nextCourseStart: Int
            if i + 1 < anchors.count {
                nextCourseStart = max(anchor.index + 1, anchors[i + 1].index - 2)
            } else {
                nextCourseStart = lines.count
            }

            let name = anchor.index >= 2 ? lines[anchor.index - 2] : (anchor.index >= 1 ? lines[anchor.index - 1] : "")
            let teacher = anchor.index >= 2 ? lines[anchor.index - 1] : ""
            guard !name.isEmpty else { continue }

            let location: String
            if anchor.index + 1 < nextCourseStart {
                location = lines[anchor.index + 1]
            } else {
                location = ""
            }

            var noteLines: [String] = []
            if anchor.index + 2 < nextCourseStart {
                for j in (anchor.index + 2)..<nextCourseStart {
                    if !lines[j].isEmpty {
                        noteLines.append(lines[j])
                    }
                }
            }

            let resolvedWeek = anchor.week > 0 ? anchor.week : (fallbackWeek ?? 1)
            results.append(RawOccurrence(
                week: resolvedWeek,
                dayOfWeek: dayOfWeek,
                startSection: anchor.startSection,
                endSection: anchor.endSection,
                name: name,
                teacher: teacher,
                location: location,
                note: noteLines.joined(separator: "\n")
            ))
        }

        return results
    }

    /// Parses strings like `1-010203`, `2-10`, `12-06070809101112`.
    private static func parseWeekSectionAnchor(_ line: String) -> (week: Int, startSection: Int, endSection: Int)? {
        let parts = line.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        guard let week = Int(parts[0]), week >= 1, week <= 30 else { return nil }

        let secStr = String(parts[1])
        guard secStr.count >= 2, secStr.count % 2 == 0, secStr.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }

        var sections: [Int] = []
        let chars = Array(secStr)
        var idx = 0
        while idx + 1 < chars.count {
            let pair = String(chars[idx...(idx + 1)])
            guard let num = Int(pair), num >= 1, num <= 16 else { return nil }
            sections.append(num)
            idx += 2
        }
        guard let first = sections.min(), let last = sections.max() else { return nil }
        return (week, first, last)
    }

    // MARK: - Header & Metadata Helpers

    private static func countAnchorCells(in rows: [[String]], stopAt limit: Int) -> Int {
        var count = 0
        for row in rows {
            for cell in row {
                let lines = cell.replacingOccurrences(of: "\r\n", with: "\n")
                    .components(separatedBy: "\n")
                if lines.contains(where: { parseWeekSectionAnchor($0.trimmingCharacters(in: .whitespaces)) != nil }) {
                    count += 1
                    if count >= limit { return count }
                }
            }
        }
        return count
    }

    private static func extractWeekNumber(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("第"), trimmed.hasSuffix("周") else { return nil }
        let inner = trimmed.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        guard let num = Int(inner), num >= 1, num <= 30 else { return nil }
        return num
    }

    private static func extractWeekRowMarkers(_ row: [String]) -> [(Int, Int)] {
        var markers: [(Int, Int)] = []
        for (col, cell) in row.enumerated() {
            if let week = extractWeekNumber(from: cell) {
                markers.append((col, week))
            }
        }
        return markers
    }

    private static func expandWeekColumns(markers: [(Int, Int)], totalCols: Int) -> [Int: Int] {
        var map: [Int: Int] = [:]
        for i in 0..<markers.count {
            let startCol = markers[i].0
            let week = markers[i].1
            let endCol = (i + 1 < markers.count) ? markers[i + 1].0 : min(totalCols, startCol + 7)
            if startCol < endCol {
                for c in startCol..<endCol {
                    map[c] = week
                }
            }
        }
        return map
    }

    private static func extractWeekdayRow(_ row: [String]) -> [Int: Int] {
        var map: [Int: Int] = [:]
        for (col, cell) in row.enumerated() {
            let t = cell.trimmingCharacters(in: .whitespacesAndNewlines)
            switch t {
            case "一", "周一", "星期一": map[col] = 1
            case "二", "周二", "星期二": map[col] = 2
            case "三", "周三", "星期三": map[col] = 3
            case "四", "周四", "星期四": map[col] = 4
            case "五", "周五", "星期五": map[col] = 5
            case "六", "周六", "星期六": map[col] = 6
            case "日", "天", "周日", "星期日", "星期天": map[col] = 7
            default: break
            }
        }
        return map
    }

    private static func extractSemesterMetadata(from rows: [[String]]) -> (startYear: Int?, semesterName: String?) {
        let pattern = #"(\d{4})\s*[-–—]\s*(\d{4})(?:\s*[-–—]\s*([12]))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (nil, nil) }

        for row in rows.prefix(15) {
            for cell in row {
                let ns = cell as NSString
                guard let match = regex.firstMatch(in: cell, range: NSRange(location: 0, length: ns.length)) else {
                    continue
                }
                let y1Str = ns.substring(with: match.range(at: 1))
                let y2Str = ns.substring(with: match.range(at: 2))
                let termStr = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)) : nil
                if let y1 = Int(y1Str) {
                    let termTitle = termStr == "2" ? "春季学期" : "秋季学期"
                    return (y1, "\(y1Str)-\(y2Str)学年 \(termTitle)")
                }
            }
        }
        return (nil, nil)
    }

    private static func parseMonthDayDate(_ text: String, academicStartYear: Int?) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." })
        guard parts.count == 2 || parts.count == 3 else { return nil }

        let year: Int
        let month: Int
        let day: Int

        if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) {
            year = y
            month = m
            day = d
        } else if parts.count == 2, let m = Int(parts[0]), let d = Int(parts[1]) {
            let baseYear = academicStartYear ?? Calendar.current.component(.year, from: Date())
            year = (m >= 7) ? baseYear : (baseYear + 1)
            month = m
            day = d
        } else {
            return nil
        }

        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        guard let date = cal.date(from: comps) else { return nil }
        return ScheduleSettings.mondayOfWeek(containing: date)
    }

    private static func buildCombinedNote(from entries: [(week: Int, note: String)]) -> String {
        let nonEmpty = entries.filter { !$0.note.isEmpty }
        guard !nonEmpty.isEmpty else { return "" }
        let uniqueNotes = Set(nonEmpty.map(\.note))
        if uniqueNotes.count == 1, let only = nonEmpty.first?.note {
            return only
        }
        return nonEmpty
            .map { "第\($0.week)周：\($0.note)" }
            .joined(separator: "\n")
    }

    private static func baseSubjectName(from fullName: String) -> String {
        if let bracketRange = fullName.range(of: "[") {
            let base = String(fullName[..<bracketRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !base.isEmpty { return base }
        }
        return fullName
    }
}
