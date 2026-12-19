import Foundation

struct ScheduleImportResult {
    let courses: [Course]
    let detectedFormat: SpreadsheetFormat
    let parseMode: String
    let warnings: [String]
    let detectedSemesterStartDate: Date?
    let detectedTotalWeeks: Int?
    let detectedSemesterName: String?

    init(
        courses: [Course],
        detectedFormat: SpreadsheetFormat,
        parseMode: String,
        warnings: [String],
        detectedSemesterStartDate: Date? = nil,
        detectedTotalWeeks: Int? = nil,
        detectedSemesterName: String? = nil
    ) {
        self.courses = courses
        self.detectedFormat = detectedFormat
        self.parseMode = parseMode
        self.warnings = warnings
        self.detectedSemesterStartDate = detectedSemesterStartDate
        self.detectedTotalWeeks = detectedTotalWeeks
        self.detectedSemesterName = detectedSemesterName
    }
}

enum ScheduleParser {
    static func parse(url: URL, maxWeeks: Int = 20) throws -> ScheduleImportResult {
        let sheet = try SpreadsheetReader.read(url: url)
        return parse(sheet: sheet, maxWeeks: maxWeeks)
    }

    static func parse(sheet: SpreadsheetSheet, maxWeeks: Int = 20) -> ScheduleImportResult {
        if let calendarResult = MultiWeekCalendarParser.parse(sheet: sheet) {
            return calendarResult
        }

        let limit = max(1, maxWeeks)
        var warnings: [String] = []

        if let gridCourses = parseGrid(sheet: sheet, maxWeeks: limit, warnings: &warnings) {
            let courses = normalizeCourses(gridCourses, maxWeeks: limit, warnings: &warnings)
            return ScheduleImportResult(
                courses: courses,
                detectedFormat: sheet.format,
                parseMode: "网格课表",
                warnings: warnings
            )
        }

        let listCourses = parseList(sheet: sheet, maxWeeks: limit, warnings: &warnings)
        let courses = normalizeCourses(listCourses, maxWeeks: limit, warnings: &warnings)
        return ScheduleImportResult(
            courses: courses,
            detectedFormat: sheet.format,
            parseMode: "列表课表",
            warnings: warnings
        )
    }

    // MARK: - Weeks Parsing

    static func parseWeeks(from text: String, maxWeeks: Int = 20) -> [Int] {
        let limit = max(1, maxWeeks)
        let normalized = normalizeWeekText(text)
        let compact = normalized.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\t", with: "")
        let hasOdd = compact.contains("单") || compact.lowercased().contains("odd")
        let hasEven = compact.contains("双") || compact.lowercased().contains("even")
        let parity: Int?
        if hasOdd && !hasEven {
            parity = 1
        } else if hasEven && !hasOdd {
            parity = 0
        } else {
            parity = nil
        }
        let wantsAll = compact.contains("全周") || compact.contains("每周") || compact.contains("单双周")

        let chars = Array(normalized)
        var result = Set<Int>()
        var index = 0
        var foundNumber = false

        while index < chars.count {
            if asciiDigitValue(chars[index]) != nil {
                foundNumber = true
                guard let first = consumeNumber(chars, &index) else { break }
                var second: Int?
                var probe = index
                skipSpaces(chars, &probe)
                if probe < chars.count && isRangeSeparator(chars[probe]) {
                    var secondProbe = probe + 1
                    skipSpaces(chars, &secondProbe)
                    if secondProbe < chars.count, asciiDigitValue(chars[secondProbe]) != nil,
                       let value = consumeNumber(chars, &secondProbe) {
                        second = value
                        index = secondProbe
                    }
                }
                let lower = min(first, second ?? first)
                let upper = max(first, second ?? first)
                if lower <= limit && upper >= 1 {
                    let start = max(1, lower)
                    let end = min(limit, upper)
                    if start <= end {
                        for week in start...end {
                            if let parity = parity {
                                if week % 2 == parity {
                                    result.insert(week)
                                }
                            } else {
                                result.insert(week)
                            }
                        }
                    }
                }
            } else {
                index += 1
            }
        }

        if !foundNumber {
            if parity == 1 {
                for week in stride(from: 1, through: limit, by: 2) {
                    result.insert(week)
                }
            } else if parity == 0 {
                for week in stride(from: 2, through: limit, by: 2) {
                    result.insert(week)
                }
            } else if wantsAll {
                for week in 1...limit {
                    result.insert(week)
                }
            }
        }
        return result.sorted()
    }

    // MARK: - Week Text Normalization & Scanning

    private static func normalizeWeekText(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xFF10...0xFF19:
                if let mapped = UnicodeScalar(scalar.value - 0xFF10 + 0x30) {
                    result.unicodeScalars.append(mapped)
                }
            case 0x2013, 0x2014, 0x2212, 0xFF0D:
                result.append("-")
            case 0xFF5E:
                result.append("~")
            case 0x3000:
                result.append(" ")
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func asciiDigitValue(_ character: Character) -> Int? {
        guard let scalar = character.unicodeScalars.first,
              scalar.value >= 0x30, scalar.value <= 0x39 else {
            return nil
        }
        return Int(scalar.value - 0x30)
    }

    private static func consumeNumber(_ chars: [Character], _ index: inout Int) -> Int? {
        guard index >= 0, index < chars.count, let first = asciiDigitValue(chars[index]) else {
            return nil
        }
        var value = first
        index += 1
        while index < chars.count, let digit = asciiDigitValue(chars[index]) {
            if value < 1_000_000 {
                value = value * 10 + digit
            }
            index += 1
        }
        return value
    }

    private static func parseForwardNumber(_ slice: ArraySlice<Character>) -> Int? {
        guard !slice.isEmpty else { return nil }
        var value = 0
        for character in slice {
            guard let digit = asciiDigitValue(character) else { return nil }
            if value < 1_000_000 {
                value = value * 10 + digit
            }
        }
        return value
    }

    private static func skipSpaces(_ chars: [Character], _ index: inout Int) {
        while index < chars.count && (chars[index] == " " || chars[index] == "\t") {
            index += 1
        }
    }

    private static func isRangeSeparator(_ character: Character) -> Bool {
        return character == "-" || character == "~" || character == "至" || character == "到"
    }

    private static func isSectionRangeSeparator(_ character: Character) -> Bool {
        return character == "-" || character == "~" || character == "至"
            || character == "到" || character == "," || character == "，" || character == "、"
    }

    private static func matchingClosingBracket(for opening: Character) -> Character? {
        switch opening {
        case "(": return ")"
        case "（": return "）"
        case "[": return "]"
        case "【": return "】"
        default: return nil
        }
    }

    private static func findWeekExpressions(in chars: [Character], maxWeeks: Int) -> [WeekExpression] {
        var result: [WeekExpression] = []
        var index = 0
        while index < chars.count {
            if let match = matchWeekExpression(in: chars, at: index, maxWeeks: maxWeeks) {
                result.append(match)
                index = max(index + 1, match.end)
            } else {
                index += 1
            }
        }
        return result
    }

    private static func matchWeekExpression(
        in chars: [Character],
        at start: Int,
        maxWeeks: Int
    ) -> WeekExpression? {
        guard start >= 0, start < chars.count else { return nil }

        // Standalone tokens: 单双周 / 单周 / 双周 / 全周 / 每周
        if chars[start] == "单" || chars[start] == "双" || chars[start] == "全" || chars[start] == "每" {
            var tokenLength = 0
            if start + 2 < chars.count,
               chars[start] == "单", chars[start + 1] == "双", chars[start + 2] == "周" {
                tokenLength = 3
            } else if start + 1 < chars.count, chars[start + 1] == "周" {
                tokenLength = 2
            }
            if tokenLength > 0 {
                let phrase = String(chars[start..<(start + tokenLength)])
                let weeks = parseWeeks(from: phrase, maxWeeks: maxWeeks)
                if !weeks.isEmpty {
                    return WeekExpression(
                        start: start,
                        end: start + tokenLength,
                        phrase: phrase,
                        weeks: weeks
                    )
                }
            }
        }

        var cursor = start
        if chars[cursor] == "第" {
            cursor += 1
            skipSpaces(chars, &cursor)
        }
        guard cursor < chars.count, asciiDigitValue(chars[cursor]) != nil else {
            return nil
        }

        var cursorIsAtNumber = true
        var parsedNumber = false
        while cursor < chars.count {
            if cursorIsAtNumber {
                skipSpaces(chars, &cursor)
                guard consumeNumber(chars, &cursor) != nil else { break }
                parsedNumber = true
                cursorIsAtNumber = false
            }

            var rangeProbe = cursor
            skipSpaces(chars, &rangeProbe)
            if rangeProbe < chars.count && isRangeSeparator(chars[rangeProbe]) {
                var secondProbe = rangeProbe + 1
                skipSpaces(chars, &secondProbe)
                if secondProbe < chars.count, asciiDigitValue(chars[secondProbe]) != nil,
                   consumeNumber(chars, &secondProbe) != nil {
                    cursor = secondProbe
                }
            }

            let itemEnd = cursor
            var commaProbe = itemEnd
            skipSpaces(chars, &commaProbe)
            if commaProbe < chars.count
                && (chars[commaProbe] == "," || chars[commaProbe] == "，" || chars[commaProbe] == "、") {
                var nextProbe = commaProbe + 1
                skipSpaces(chars, &nextProbe)
                if nextProbe < chars.count, asciiDigitValue(chars[nextProbe]) != nil {
                    cursor = nextProbe
                    cursorIsAtNumber = true
                    continue
                }
            }
            cursor = itemEnd
            break
        }
        guard parsedNumber else { return nil }

        var probe = cursor
        skipSpaces(chars, &probe)

        if probe < chars.count && chars[probe] == "周" {
            var afterZhou = probe + 1
            var parityProbe = afterZhou
            skipSpaces(chars, &parityProbe)

            if parityProbe < chars.count, let closing = matchingClosingBracket(for: chars[parityProbe]) {
                var inside = parityProbe + 1
                skipSpaces(chars, &inside)
                if inside < chars.count && (chars[inside] == "单" || chars[inside] == "双") {
                    var closingProbe = inside + 1
                    skipSpaces(chars, &closingProbe)
                    if closingProbe < chars.count && chars[closingProbe] == "周" {
                        closingProbe += 1
                        skipSpaces(chars, &closingProbe)
                    }
                    if closingProbe < chars.count && chars[closingProbe] == closing {
                        afterZhou = closingProbe + 1
                    }
                }
            } else if parityProbe < chars.count && (chars[parityProbe] == "单" || chars[parityProbe] == "双") {
                var tokenEnd = parityProbe + 1
                var zhouProbe = tokenEnd
                skipSpaces(chars, &zhouProbe)
                if zhouProbe < chars.count && chars[zhouProbe] == "周" {
                    tokenEnd = zhouProbe + 1
                }
                afterZhou = tokenEnd
            }

            let phrase = String(chars[start..<afterZhou])
            let weeks = parseWeeks(from: phrase, maxWeeks: maxWeeks)
            if !weeks.isEmpty {
                return WeekExpression(start: start, end: afterZhou, phrase: phrase, weeks: weeks)
            }
        } else if probe < chars.count, let closing = matchingClosingBracket(for: chars[probe]) {
            // Ranges such as "2-16(双)" without the 周 character.
            var inside = probe + 1
            skipSpaces(chars, &inside)
            if inside < chars.count && (chars[inside] == "单" || chars[inside] == "双") {
                var closingProbe = inside + 1
                skipSpaces(chars, &closingProbe)
                if closingProbe < chars.count && chars[closingProbe] == closing {
                    let end = closingProbe + 1
                    let phrase = String(chars[start..<end])
                    let weeks = parseWeeks(from: phrase, maxWeeks: maxWeeks)
                    if !weeks.isEmpty {
                        return WeekExpression(start: start, end: end, phrase: phrase, weeks: weeks)
                    }
                }
            }
        }
        return nil
    }

    private static func findSectionExpressions(in chars: [Character]) -> [SectionExpression] {
        var result: [SectionExpression] = []
        guard !chars.isEmpty else { return result }

        for index in 0..<chars.count where chars[index] == "节" {
            var cursor = index - 1
            while cursor >= 0 {
                let c = chars[cursor]
                if c == " " || c == "\t" || c == ")" || c == "]" || c == "）" || c == "】" {
                    cursor -= 1
                } else {
                    break
                }
            }
            let secondEnd = cursor + 1
            while cursor >= 0, asciiDigitValue(chars[cursor]) != nil {
                cursor -= 1
            }
            let secondStart = cursor + 1
            guard secondStart < secondEnd,
                  let second = parseForwardNumber(chars[secondStart..<secondEnd]) else {
                continue
            }

            var before = secondStart - 1
            while before >= 0 && (chars[before] == " " || chars[before] == "\t") {
                before -= 1
            }
            var first: Int?
            var expressionStart = secondStart
            if before >= 0 && isSectionRangeSeparator(chars[before]) {
                var firstCursor = before - 1
                while firstCursor >= 0 && (chars[firstCursor] == " " || chars[firstCursor] == "\t") {
                    firstCursor -= 1
                }
                let firstEnd = firstCursor + 1
                while firstCursor >= 0, asciiDigitValue(chars[firstCursor]) != nil {
                    firstCursor -= 1
                }
                let firstStart = firstCursor + 1
                if firstStart < firstEnd,
                   let value = parseForwardNumber(chars[firstStart..<firstEnd]) {
                    first = value
                    expressionStart = firstStart
                }
            }

            var prefixStart = expressionStart
            var prefixProbe = expressionStart - 1
            while prefixProbe >= 0 && (chars[prefixProbe] == " " || chars[prefixProbe] == "\t") {
                prefixProbe -= 1
            }
            if prefixProbe >= 0 && chars[prefixProbe] == "第" {
                prefixStart = prefixProbe
            }

            let startSection = first ?? second
            let endSection = second
            let lower = max(1, min(startSection, endSection))
            let upper = max(1, max(startSection, endSection))
            if upper > 1_000 {
                continue
            }
            result.append(
                SectionExpression(
                    start: prefixStart,
                    end: index + 1,
                    startSection: lower,
                    endSection: upper
                )
            )
        }
        return result
    }

    // MARK: - Grid Mode

    private static func parseGrid(
        sheet: SpreadsheetSheet,
        maxWeeks: Int,
        warnings: inout [String]
    ) -> [Course]? {
        let rows = sheet.rows
        guard !rows.isEmpty else { return nil }

        var bestHeaderRow = -1
        var bestMapping: [Int: Int] = [:]
        for (rowIndex, row) in rows.enumerated() {
            var mapping: [Int: Int] = [:]
            var usedDays = Set<Int>()
            for (column, raw) in row.enumerated() {
                if let day = detectWeekdayHeader(raw), !usedDays.contains(day) {
                    mapping[column] = day
                    usedDays.insert(day)
                }
            }
            if mapping.count > bestMapping.count {
                bestMapping = mapping
                bestHeaderRow = rowIndex
            }
        }
        guard bestHeaderRow >= 0, bestMapping.count >= 2 else {
            return nil
        }

        let dayColumns = bestMapping.keys.sorted()
        let firstDayColumn = dayColumns.first ?? 0
        let rowCount = rows.count
        let merges = sheet.merges.filter {
            $0.row >= 0 && $0.col >= 0 && $0.rowSpan > 0 && $0.colSpan > 0
        }

        func rawCell(_ row: Int, _ column: Int) -> String {
            guard row >= 0, row < rowCount,
                  column >= 0, column < rows[row].count else {
                return ""
            }
            return rows[row][column]
        }

        func mergeStarting(row: Int, column: Int) -> SpreadsheetCellSpan? {
            return merges.first { $0.row == row && $0.col == column }
        }

        func effectiveCell(_ row: Int, _ column: Int) -> String {
            let direct = rawCell(row, column)
            if !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return direct
            }
            for merge in merges where row >= merge.row
                && row < merge.row + merge.rowSpan
                && column >= merge.col
                && column < merge.col + merge.colSpan {
                let origin = rawCell(merge.row, merge.col)
                if !origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return origin
                }
            }
            return ""
        }

        var rowSections: [Int: (start: Int, end: Int)] = [:]
        var nextSection = 1

        if bestHeaderRow + 1 < rowCount {
            for rowIndex in (bestHeaderRow + 1)..<rowCount {
                let row = rows[rowIndex]
                let rowHasAnything = row.contains {
                    !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }

                var leftValues: [String] = []
                if firstDayColumn > 0 {
                    for column in 0..<firstDayColumn {
                        let value = effectiveCell(rowIndex, column)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !value.isEmpty && !leftValues.contains(value) {
                            leftValues.append(value)
                        }
                    }
                }
                if !rowHasAnything && leftValues.isEmpty {
                    continue
                }
                let leftText = leftValues.joined(separator: " ")

                let explicitRange = parseSectionRange(leftText)
                let blockBase = parseBlockBase(leftText)
                let dayHasContent = dayColumns.contains {
                    !rawCell(rowIndex, $0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }

                if let explicitRange = explicitRange {
                    rowSections[rowIndex] = explicitRange
                    nextSection = max(nextSection, explicitRange.end + 1)
                } else if let blockBase = blockBase {
                    let start = max(nextSection, blockBase)
                    rowSections[rowIndex] = (start: start, end: start)
                    nextSection = start + 1
                } else if dayHasContent || !leftText.isEmpty {
                    let start = max(1, nextSection)
                    rowSections[rowIndex] = (start: start, end: start)
                    nextSection = start + 1
                }
            }
        }

        var parsedCourses: [Course] = []
        let sortedColumns = bestMapping.sorted { $0.key < $1.key }

        if bestHeaderRow + 1 < rowCount {
            for rowIndex in (bestHeaderRow + 1)..<rowCount {
                for (column, day) in sortedColumns {
                    let cellText = rawCell(rowIndex, column)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if cellText.isEmpty {
                        continue
                    }

                    // Skip cells covered by a merge that originates in another cell.
                    let coveredByOtherCell = merges.contains { merge in
                        guard merge.row != rowIndex || merge.col != column else { return false }
                        return rowIndex >= merge.row
                            && rowIndex < merge.row + merge.rowSpan
                            && column >= merge.col
                            && column < merge.col + merge.colSpan
                    }
                    if coveredByOtherCell {
                        continue
                    }

                    let startMerge = mergeStarting(row: rowIndex, column: column)
                    let rowSpan = max(1, startMerge?.rowSpan ?? 1)
                    let lastRow = min(rowCount - 1, rowIndex + rowSpan - 1)
                    let defaultStart = rowSections[rowIndex]?.start ?? max(1, rowIndex - bestHeaderRow)

                    var defaultEnd: Int
                    if lastRow > rowIndex, let lastRange = rowSections[lastRow] {
                        defaultEnd = max(defaultStart, lastRange.end)
                    } else if let ownRange = rowSections[rowIndex] {
                        let width = max(1, ownRange.end - ownRange.start + 1)
                        defaultEnd = defaultStart + rowSpan * width - 1
                    } else {
                        defaultEnd = defaultStart + rowSpan - 1
                    }
                    defaultEnd = max(defaultStart, defaultEnd)

                    let blocks = splitCellIntoBlocks(cellText, maxWeeks: maxWeeks)
                    var producedAny = false

                    for block in blocks {
                        guard let draft = parseCourseBlock(block, maxWeeks: maxWeeks) else {
                            continue
                        }
                        let startSection = max(1, draft.explicitSections?.start ?? defaultStart)
                        let rawEnd = draft.explicitSections?.end ?? defaultEnd
                        let endSection = max(startSection, rawEnd)
                        let weeks = draft.weeks.isEmpty ? Array(1...maxWeeks) : draft.weeks
                        let name = draft.name

                        let course = Course(
                            name: name,
                            teacher: draft.teacher,
                            location: draft.location,
                            dayOfWeek: day,
                            startSection: startSection,
                            endSection: endSection,
                            weeks: weeks,
                            colorIndex: Course.defaultColorIndex(for: name),
                            note: ""
                        )
                        parsedCourses.append(course)
                        producedAny = true
                    }

                    if !producedAny {
                        let snippet = warningSnippet(cellText)
                        warnings.append(
                            "第 \(rowIndex + 1) 行（\(weekdayName(day))）的单元格未能识别课程：\(snippet)"
                        )
                    }
                }
            }
        }

        if parsedCourses.isEmpty {
            warnings.append("检测到星期网格表头，但未能从单元格中解析出课程")
        }
        return parsedCourses
    }

    private static func detectWeekdayHeader(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let compact = normalizeWeekText(trimmed)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
            .replacingOccurrences(of: "\n", with: "")

        let chineseDays: [(Int, [String])] = [
            (1, ["星期一", "周一", "礼拜一"]),
            (2, ["星期二", "周二", "礼拜二"]),
            (3, ["星期三", "周三", "礼拜三"]),
            (4, ["星期四", "周四", "礼拜四"]),
            (5, ["星期五", "周五", "礼拜五"]),
            (6, ["星期六", "周六", "礼拜六"]),
            (7, ["星期日", "星期天", "周日", "周天", "礼拜日", "礼拜天"])
        ]
        for (day, patterns) in chineseDays where patterns.contains(where: { compact.contains($0) }) {
            return day
        }

        let singleChineseDays: [String: Int] = [
            "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "日": 7, "天": 7
        ]
        if let single = singleChineseDays[compact] {
            return single
        }

        let lower = trimmed.lowercased()
        let tokens = lower.split { !$0.isLetter }.map { String($0) }
        for token in tokens {
            switch token {
            case "mon", "monday":
                return 1
            case "tue", "tues", "tuesday":
                return 2
            case "wed", "weds", "wednesday":
                return 3
            case "thu", "thur", "thurs", "thursday":
                return 4
            case "fri", "friday":
                return 5
            case "sat", "saturday":
                return 6
            case "sun", "sunday":
                return 7
            default:
                continue
            }
        }
        return nil
    }

    private static func parseDayValue(_ raw: String) -> Int? {
        let normalized = normalizeWeekText(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        let compact = normalized
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
            .replacingOccurrences(of: "\n", with: "")
        if let number = Int(compact), number >= 1, number <= 7 {
            return number
        }
        if let headerDay = detectWeekdayHeader(normalized) {
            return headerDay
        }
        for prefix in ["星期", "周", "礼拜"] where compact.hasPrefix(prefix) {
            let rest = String(compact.dropFirst(prefix.count))
            if let number = Int(rest), number >= 1, number <= 7 {
                return number
            }
            switch rest {
            case "一": return 1
            case "二": return 2
            case "三": return 3
            case "四": return 4
            case "五": return 5
            case "六": return 6
            case "日", "天": return 7
            default: break
            }
        }
        return nil
    }

    private static func detectDayFromMixedText(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let direct = detectWeekdayHeader(text) {
            return direct
        }
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",，、;；|/"))
        for token in text.components(separatedBy: separators) {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let day = detectWeekdayHeader(trimmed) {
                return day
            }
            let compact = normalizeWeekText(trimmed).replacingOccurrences(of: " ", with: "")
            if let number = Int(compact), number >= 1, number <= 7 {
                return number
            }
        }
        return parseDayValue(text)
    }

    private static func parseBlockBase(_ text: String) -> Int? {
        if text.contains("上午") || text.contains("早上") || text.contains("早间") {
            return 1
        }
        if text.contains("下午") || text.contains("午后") {
            return 5
        }
        if text.contains("晚上") || text.contains("晚间") || text.contains("夜间") || text.contains("傍晚") {
            return 9
        }
        return nil
    }

    private static func parseSectionRange(_ raw: String) -> (start: Int, end: Int)? {
        let normalized = normalizeWeekText(raw)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let chars = Array(normalized)
        if let expression = findSectionExpressions(in: chars).first {
            return (start: expression.startSection, end: expression.endSection)
        }

        let withoutTimes = removeTimeRanges(from: normalized)
        var cleaned = withoutTimes
        for word in ["上午", "下午", "晚上", "晚间", "中午", "早上", "夜间", "傍晚", "大节", "小节", "第", "节"] {
            cleaned = cleaned.replacingOccurrences(of: word, with: " ")
        }
        let allowed = CharacterSet(charactersIn: "0123456789-~,，、至到()[]{}【】（）()（） \t.")
        if cleaned.unicodeScalars.contains(where: { !allowed.contains($0) }) {
            return nil
        }

        let cleanedChars = Array(cleaned)
        var cursor = 0
        while cursor < cleanedChars.count {
            if let first = consumeNumber(cleanedChars, &cursor) {
                var start = first
                var end = first
                var probe = cursor
                skipSpaces(cleanedChars, &probe)
                if probe < cleanedChars.count && isSectionRangeSeparator(cleanedChars[probe]) {
                    var secondProbe = probe + 1
                    skipSpaces(cleanedChars, &secondProbe)
                    if let second = consumeNumber(cleanedChars, &secondProbe) {
                        start = min(first, second)
                        end = max(first, second)
                    }
                }
                let lower = max(1, start)
                let upper = max(lower, end)
                if upper > 1_000 {
                    return nil
                }
                return (start: lower, end: upper)
            }
            cursor += 1
        }
        return nil
    }

    private static func removeTimeRanges(from text: String) -> String {
        let chars = Array(text)
        var result = ""
        var index = 0
        while index < chars.count {
            if let firstEnd = matchClockTimeEnd(chars, at: index) {
                var nextIndex = firstEnd
                var probe = nextIndex
                skipSpaces(chars, &probe)
                if probe < chars.count && isRangeSeparator(chars[probe]) {
                    var secondStart = probe + 1
                    skipSpaces(chars, &secondStart)
                    if let secondEnd = matchClockTimeEnd(chars, at: secondStart) {
                        nextIndex = secondEnd
                    }
                }
                result.append(" ")
                index = nextIndex
                continue
            }
            result.append(chars[index])
            index += 1
        }
        return result
    }

    private static func matchClockTimeEnd(_ chars: [Character], at start: Int) -> Int? {
        guard start >= 0, start < chars.count else { return nil }
        var cursor = start
        var hourDigits = 0
        while cursor < chars.count, asciiDigitValue(chars[cursor]) != nil, hourDigits < 2 {
            cursor += 1
            hourDigits += 1
        }
        guard hourDigits >= 1, hourDigits <= 2 else { return nil }
        guard cursor < chars.count, chars[cursor] == ":" || chars[cursor] == "：" else {
            return nil
        }
        cursor += 1
        var minuteDigits = 0
        while cursor < chars.count, asciiDigitValue(chars[cursor]) != nil, minuteDigits < 3 {
            cursor += 1
            minuteDigits += 1
        }
        guard minuteDigits == 2 else { return nil }
        return cursor
    }

    // MARK: - Cell Splitting

    private static func splitCellIntoBlocks(_ rawText: String, maxWeeks: Int) -> [String] {
        let normalized = normalizeWeekText(rawText)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        let rawLines = normalized.components(separatedBy: "\n")

        var chunks: [[String]] = []
        var currentLines: [String] = []

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || isSeparatorLine(line) {
                if !currentLines.isEmpty {
                    chunks.append(currentLines)
                    currentLines = []
                }
                continue
            }

            var parts = splitInlineSeparators(line)
            if parts.count == 1 {
                parts = splitInlineWeekLine(line, maxWeeks: maxWeeks)
            }
            if parts.count > 1 {
                for (partIndex, part) in parts.enumerated() {
                    if partIndex > 0 && !currentLines.isEmpty {
                        chunks.append(currentLines)
                        currentLines = []
                    }
                    let trimmedPart = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedPart.isEmpty {
                        currentLines.append(trimmedPart)
                    }
                }
            } else {
                currentLines.append(line)
            }
        }
        if !currentLines.isEmpty {
            chunks.append(currentLines)
        }

        var blocks: [String] = []
        for chunk in chunks where !chunk.isEmpty {
            blocks.append(contentsOf: splitChunkByWeekPatterns(chunk, maxWeeks: maxWeeks))
        }
        return blocks.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func isSeparatorLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        let allowed: Set<Character> = ["-", "=", "_", "*", "~", "#", "—", "–"]
        return trimmed.allSatisfy { allowed.contains($0) }
    }

    private static func splitInlineSeparators(_ line: String) -> [String] {
        let chars = Array(line)
        var parts: [String] = []
        var current = ""
        var index = 0
        while index < chars.count {
            let character = chars[index]
            if character == "-" || character == "=" || character == "*" || character == "_" {
                var end = index
                while end < chars.count && chars[end] == character {
                    end += 1
                }
                if end - index >= 3 {
                    parts.append(current)
                    current = ""
                    index = end
                    continue
                }
            }
            current.append(character)
            index += 1
        }
        parts.append(current)
        return parts
    }

    private static func splitInlineWeekLine(_ line: String, maxWeeks: Int) -> [String] {
        let chars = Array(line)
        let expressions = findWeekExpressions(in: chars, maxWeeks: maxWeeks)
        guard expressions.count > 1 else { return [line] }

        var boundaries: [Int] = [0]
        for index in 1..<expressions.count {
            let expression = expressions[index]
            let gapStart = expressions[index - 1].end
            var searchEnd = expression.start
            var candidateStart: Int?

            while searchEnd > gapStart {
                var cursor = searchEnd - 1
                while cursor >= gapStart && (chars[cursor] == " " || chars[cursor] == "\t") {
                    cursor -= 1
                }
                if cursor < gapStart {
                    break
                }
                let tokenEnd = cursor + 1
                while cursor >= gapStart && chars[cursor] != " " && chars[cursor] != "\t" {
                    cursor -= 1
                }
                let tokenStart = cursor + 1
                let token = String(chars[tokenStart..<tokenEnd])
                if isPureSectionOrPunctuationToken(token) {
                    searchEnd = tokenStart
                    continue
                }
                candidateStart = tokenStart
                break
            }

            if let candidateStart = candidateStart,
               candidateStart >= gapStart,
               candidateStart > (boundaries.last ?? 0) {
                boundaries.append(candidateStart)
            }
        }
        guard boundaries.count > 1 else { return [line] }
        boundaries.append(chars.count)

        var parts: [String] = []
        for index in 0..<(boundaries.count - 1) {
            let start = max(0, min(boundaries[index], chars.count))
            let end = max(start, min(boundaries[index + 1], chars.count))
            if start < end {
                let part = String(chars[start..<end])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !part.isEmpty {
                    parts.append(part)
                }
            }
        }
        return parts.isEmpty ? [line] : parts
    }

    private static func isPureSectionOrPunctuationToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let chars = Array(normalizeWeekText(trimmed))
        let sectionExpressions = findSectionExpressions(in: chars)
        let punctuation = CharacterSet(charactersIn: " \t()（）[]【】{}:：,，、;；-—–_/|.")
        if sectionExpressions.isEmpty {
            return trimmed.trimmingCharacters(in: punctuation).isEmpty
        }
        let spans: [(start: Int, end: Int)] = sectionExpressions.map {
            (start: $0.start, end: $0.end)
        }
        let masked = replacingSpans(in: chars, spans: spans)
        return masked.trimmingCharacters(in: punctuation).isEmpty
    }

    private static func splitChunkByWeekPatterns(_ lines: [String], maxWeeks: Int) -> [String] {
        let lineInfos: [WeekLineInfo] = lines.map { line in
            let chars = Array(line)
            return WeekLineInfo(
                text: line,
                expressions: findWeekExpressions(in: chars, maxWeeks: maxWeeks)
            )
        }
        let weekLineIndices = lineInfos.enumerated()
            .filter { !$0.element.expressions.isEmpty }
            .map { $0.offset }

        guard weekLineIndices.count > 1 else {
            return [lines.joined(separator: "\n")]
        }

        var starts: [Int] = []
        for (order, weekLineIndex) in weekLineIndices.enumerated() {
            if order == 0 {
                starts.append(0)
                continue
            }
            let info = lineInfos[weekLineIndex]
            let previousWeekLine = weekLineIndices[order - 1]
            let hasPrefix = lineHasMeaningfulPrefix(info)

            var newStart = weekLineIndex
            if !hasPrefix {
                let candidate = weekLineIndex - 1
                if candidate > previousWeekLine, candidate >= 0 {
                    let candidateLine = lines[candidate]
                    if !looksLikePureDetailLine(candidateLine) {
                        if weekLineIndex + 1 < lines.count {
                            let nextLine = lines[weekLineIndex + 1]
                            if looksLikePureDetailLine(nextLine) {
                                newStart = candidate
                            } else if isShortCJKName(nextLine) {
                                if isShortCJKName(candidateLine) {
                                    let afterNext = weekLineIndex + 2 < lines.count
                                        ? lines[weekLineIndex + 2]
                                        : nil
                                    if let afterNext = afterNext {
                                        if !looksLikePureDetailLine(afterNext) {
                                            newStart = candidate
                                        }
                                    } else {
                                        newStart = candidate
                                    }
                                } else {
                                    newStart = candidate
                                }
                            }
                        } else {
                            newStart = candidate
                        }
                    }
                }
            }
            newStart = max(newStart, starts[order - 1] + 1)
            newStart = min(newStart, weekLineIndex)
            starts.append(newStart)
        }

        var blocks: [String] = []
        for order in 0..<weekLineIndices.count {
            let start = starts[order]
            let end = order + 1 < starts.count ? starts[order + 1] : lines.count
            if start < end {
                blocks.append(lines[start..<end].joined(separator: "\n"))
            }
        }
        return blocks.isEmpty ? [lines.joined(separator: "\n")] : blocks
    }

    private static func lineHasMeaningfulPrefix(_ info: WeekLineInfo) -> Bool {
        guard let first = info.expressions.first else { return false }
        let chars = Array(info.text)
        let end = max(0, min(first.start, chars.count))
        let prefix = String(chars[0..<end])
        let cleaned = prefix.trimmingCharacters(
            in: CharacterSet(charactersIn: " \t()（）[]【】:：-—–_/、,，.。")
        )
        return !cleaned.isEmpty
    }

    private static func looksLikePureDetailLine(_ raw: String) -> Bool {
        let text = cleanTextFragment(raw)
        guard !text.isEmpty else { return false }
        if isMetadataOnlyLine(text) {
            return true
        }
        if looksLikeLocation(text) {
            return true
        }
        if text.contains("老师") || text.contains("教授") || text.contains("讲师") || text.contains("助教") {
            return true
        }
        return false
    }

    // MARK: - Single Block Parsing

    private static func parseCourseBlock(_ block: String, maxWeeks: Int) -> ParsedCourseDraft? {
        let normalized = normalizeWeekText(block)
        let chars = Array(normalized)
        let weekExpressions = findWeekExpressions(in: chars, maxWeeks: maxWeeks)
        let sectionExpressions = findSectionExpressions(in: chars)

        var spans: [(start: Int, end: Int)] = []
        spans.append(contentsOf: weekExpressions.map { (start: $0.start, end: $0.end) })
        spans.append(contentsOf: sectionExpressions.map { (start: $0.start, end: $0.end) })
        let cleanedText = replacingSpans(in: chars, spans: spans)

        let contentLines = cleanedText
            .components(separatedBy: "\n")
            .map { cleanTextFragment($0) }
            .filter { !$0.isEmpty }
        guard !contentLines.isEmpty else { return nil }

        var combinedWeeks = Set<Int>()
        for expression in weekExpressions {
            combinedWeeks.formUnion(expression.weeks)
        }
        let weeks = combinedWeeks.isEmpty ? Array(1...maxWeeks) : combinedWeeks.sorted()
        let explicitSections: (start: Int, end: Int)? = sectionExpressions.first.map {
            (start: $0.startSection, end: $0.endSection)
        }

        let locationLabels = ["上课地点", "上课教室", "教室", "地点", "校区"]
        let teacherLabels = ["任课教师", "授课教师", "主讲教师", "教师", "老师", "主讲"]
        let ignoredLabels = [
            "上课时间", "上课周次", "上课节次", "教学周", "起止周",
            "周次", "节次", "学分", "备注",
            "课程性质", "课程类型", "课程属性", "课程类别", "考核类型",
            "考核方式", "课程编号", "开课学院"
        ]
        let allLabels = locationLabels + teacherLabels + ignoredLabels

        var courseName: String?
        var detailItems: [String] = []

        for (lineIndex, line) in contentLines.enumerated() {
            let nameSource: String
            if let labeledSource = labeledCourseNameSource(from: line) {
                nameSource = labeledSource
            } else if isMetadataOnlyLine(line) {
                continue
            } else {
                nameSource = line
            }
            guard nameSource.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            guard let split = splitNameAndDetails(in: nameSource, detailLabels: allLabels),
                  !split.name.isEmpty else {
                continue
            }

            courseName = split.name
            detailItems.append(contentsOf: split.details)
            for (otherIndex, otherLine) in contentLines.enumerated() where otherIndex != lineIndex {
                detailItems.append(contentsOf: splitWhitespaceTokens(otherLine))
            }
            break
        }

        guard let rawName = courseName, !rawName.isEmpty else { return nil }

        var location = ""
        var teacher = ""
        let ignoredMetaTokens: Set<String> = [
            "必修", "选修", "限选", "任选", "公选", "考试", "考查", "闭卷", "开卷",
            "理论", "实践", "实验", "核心", "基础", "专业课", "公共课"
        ]

        for rawItem in detailItems {
            let token = rawItem.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.isEmpty { continue }

            if let value = valueAfterLabel(token, labels: locationLabels) {
                let cleanedValue = cleanTextFragment(value)
                if !cleanedValue.isEmpty && !location.contains(cleanedValue) {
                    location = location.isEmpty ? cleanedValue : location + " " + cleanedValue
                }
                continue
            }
            if let value = valueAfterLabel(token, labels: teacherLabels) {
                let cleanedValue = cleanTextFragment(value)
                if !cleanedValue.isEmpty && !teacher.contains(cleanedValue) {
                    teacher = teacher.isEmpty ? cleanedValue : teacher + " " + cleanedValue
                }
                continue
            }
            if valueAfterLabel(token, labels: ignoredLabels) != nil {
                continue
            }

            let cleanedToken = cleanTextFragment(token)
            guard !cleanedToken.isEmpty else { continue }
            if isMetadataOnlyLine(cleanedToken) { continue }
            if ignoredMetaTokens.contains(cleanedToken) { continue }
            if cleanedToken.contains("学分") { continue }

            if looksLikeLocation(cleanedToken) {
                if location.isEmpty {
                    location = cleanedToken
                } else if !location.contains(cleanedToken) {
                    location += " " + cleanedToken
                }
            } else if looksLikeTeacher(cleanedToken) {
                if teacher.isEmpty {
                    teacher = cleanedToken
                } else if !teacher.contains(cleanedToken) {
                    teacher += " " + cleanedToken
                }
            } else if looksLikeLatinTeacher(cleanedToken) {
                if teacher.isEmpty {
                    teacher = cleanedToken
                }
            } else if cleanedToken.unicodeScalars.contains(where: { $0.value >= 0x30 && $0.value <= 0x39 }) {
                if location.isEmpty {
                    location = cleanedToken
                }
            } else if teacher.isEmpty {
                teacher = cleanedToken
            }
        }

        return ParsedCourseDraft(
            name: rawName,
            teacher: teacher.trimmingCharacters(in: .whitespacesAndNewlines),
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            weeks: weeks.isEmpty ? Array(1...maxWeeks) : weeks,
            explicitSections: explicitSections
        )
    }

    private static func replacingSpans(in chars: [Character], spans: [(start: Int, end: Int)]) -> String {
        guard !chars.isEmpty else { return "" }
        var masked = [Bool](repeating: false, count: chars.count)
        for span in spans {
            let start = max(0, min(span.start, chars.count))
            let end = max(start, min(span.end, chars.count))
            if start < end {
                for index in start..<end {
                    masked[index] = true
                }
            }
        }
        var result = ""
        result.reserveCapacity(chars.count)
        for (index, character) in chars.enumerated() {
            if masked[index] {
                result.append(" ")
            } else {
                result.append(character)
            }
        }
        return result
    }

    private static func removeEmptyBrackets(_ text: String) -> String {
        let pairs: [Character: Character] = [
            "(": ")", "[": "]", "（": "）", "【": "】", "{": "}"
        ]
        let chars = Array(text)
        var result = ""
        var index = 0
        while index < chars.count {
            let character = chars[index]
            if let closing = pairs[character] {
                var probe = index + 1
                while probe < chars.count && (chars[probe] == " " || chars[probe] == "\t") {
                    probe += 1
                }
                if probe < chars.count && chars[probe] == closing {
                    result.append(" ")
                    index = probe + 1
                    continue
                }
            }
            result.append(character)
            index += 1
        }
        return result
    }

    private static func cleanTextFragment(_ raw: String) -> String {
        let text = removeEmptyBrackets(raw)
        return text.trimmingCharacters(
            in: CharacterSet(charactersIn: " \t\r\n:：,，、;；|/\\-—–_")
        )
    }

    private static func labeledCourseNameSource(from rawLine: String) -> String? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        for label in ["课程名称", "课程名", "课程"] where line.hasPrefix(label) {
            let remainder = String(line.dropFirst(label.count))
            guard let first = remainder.first else { continue }
            guard first == ":" || first == "：" || first.isWhitespace else { continue }
            var value = String(remainder.dropFirst())
                .trimmingCharacters(in: .whitespacesAndNewlines)
            while value.hasPrefix(":") || value.hasPrefix("：") {
                value.removeFirst()
                value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let excludedPrefixes = ["性质", "类型", "编号", "代码", "学分", "属性", "类别"]
            if excludedPrefixes.contains(where: { value.hasPrefix($0) }) {
                return nil
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    private static func splitNameAndDetails(
        in line: String,
        detailLabels: [String]
    ) -> (name: String, details: [String])? {
        let tokens = splitWhitespaceTokens(line)
        guard let firstToken = tokens.first else { return nil }
        var nameTokenCount = 1
        while nameTokenCount < tokens.count {
            let candidate = tokens[nameTokenCount]
            if isMetadataOnlyLine(candidate)
                || looksLikeLocation(candidate)
                || looksLikeTeacher(candidate)
                || valueAfterLabel(candidate, labels: detailLabels) != nil {
                break
            }
            let previous = tokens[nameTokenCount - 1]
            if isASCIIWord(candidate) && (isASCIIWord(previous) || candidate.count <= 3) {
                nameTokenCount += 1
                continue
            }
            break
        }

        let joinedName = tokens[0..<nameTokenCount].joined(separator: " ")
        let cleanedName = cleanCourseName(joinedName)
        let details = Array(tokens[nameTokenCount...])
        if cleanedName.isEmpty && !firstToken.isEmpty {
            return nil
        }
        return (name: cleanedName, details: details)
    }

    private static func cleanCourseName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for label in ["课程名称", "课程名", "课程"] {
            guard name.hasPrefix(label) else { continue }
            let remainder = String(name.dropFirst(label.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if remainder.hasPrefix(":") || remainder.hasPrefix("：") {
                let stripped = String(remainder.dropFirst())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !stripped.isEmpty {
                    name = stripped
                }
            }
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n:：,，、;；"))
        return name
    }

    private static func splitWhitespaceTokens(_ text: String) -> [String] {
        return text.split(whereSeparator: { $0.isWhitespace })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func valueAfterLabel(_ token: String, labels: [String]) -> String? {
        for label in labels where token.hasPrefix(label) {
            let remainder = String(token.dropFirst(label.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if remainder.hasPrefix(":") || remainder.hasPrefix("：") {
                return String(remainder.dropFirst())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if remainder.isEmpty {
                return ""
            }
            return remainder
        }
        return nil
    }

    private static func isMetadataOnlyLine(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let labels = [
            "上课地点", "上课教室", "上课时间", "上课周次", "上课节次",
            "任课教师", "授课教师", "主讲教师", "课程名称", "课程名",
            "课程性质", "课程类型", "课程属性", "课程类别", "课程编号",
            "考核方式", "开课学院", "教学周", "起止周", "教室", "地点",
            "教师", "老师", "主讲", "周次", "节次", "学分", "校区",
            "教学楼", "备注"
        ]
        for label in labels {
            if text == label {
                return true
            }
            if text.hasPrefix(label) {
                let nextIndex = text.index(text.startIndex, offsetBy: label.count)
                let next = text[nextIndex]
                if next == ":" || next == "：" || next.isWhitespace {
                    return true
                }
            }
        }
        return false
    }

    private static func isASCIIWord(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        var hasLetter = false
        for scalar in token.unicodeScalars {
            let value = scalar.value
            if (value >= 65 && value <= 90) || (value >= 97 && value <= 122) {
                hasLetter = true
            } else if value == 39 || value == 45 || value == 46 {
                continue
            } else {
                return false
            }
        }
        return hasLetter
    }

    private static func looksLikeLatinTeacher(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2, text.count <= 40 else { return false }
        var letterCount = 0
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (value >= 65 && value <= 90) || (value >= 97 && value <= 122) {
                letterCount += 1
            } else if value == 32 || value == 45 || value == 39 || value == 46 || value == 0x00B7 {
                continue
            } else {
                return false
            }
        }
        return letterCount >= 2
    }

    private static func looksLikeLocation(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let keywords = [
            "教室", "教学楼", "实验楼", "实训楼", "机房", "实验室", "实训室",
            "校区", "体育馆", "操场", "球场", "报告厅", "会议室", "线上",
            "腾讯会议", "楼", "室", "馆", "场", "栋", "座"
        ]
        if keywords.contains(where: { text.contains($0) }) {
            return true
        }
        let hasASCIIDigit = text.unicodeScalars.contains { $0.value >= 0x30 && $0.value <= 0x39 }
        let hasASCIILetter = text.unicodeScalars.contains {
            ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
        }
        if hasASCIIDigit && (hasASCIILetter || text.contains("教")) {
            return true
        }
        if text.hasSuffix("教") && text.count <= 8 {
            return true
        }
        return false
    }

    private static func isShortCJKName(_ raw: String) -> Bool {
        let text = cleanTextFragment(raw)
        guard !text.isEmpty else { return false }
        var cjkCount = 0
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value >= 0x4E00 && value <= 0x9FFF {
                cjkCount += 1
            } else if value == 0x00B7 || value == 0x2022 {
                continue
            } else {
                return false
            }
        }
        return cjkCount >= 2 && cjkCount <= 3
    }

    private static func looksLikeTeacher(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let titles = ["教授", "副教授", "讲师", "助教", "老师", "博士", "先生", "女士"]
        if titles.contains(where: { text.contains($0) }) {
            return true
        }
        let scalars = Array(text.unicodeScalars)
        var cjkCount = 0
        var allNameScalars = true
        for scalar in scalars {
            let value = scalar.value
            if value >= 0x4E00 && value <= 0x9FFF {
                cjkCount += 1
            } else if value == 0x00B7 || value == 0x2022 || value == 0x30FB {
                continue
            } else {
                allNameScalars = false
            }
        }
        return allNameScalars && cjkCount >= 2 && cjkCount <= 4 && scalars.count <= 8
    }

    private static func weekdayName(_ day: Int) -> String {
        switch day {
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

    private static func warningSnippet(_ text: String) -> String {
        let compact = text.replacingOccurrences(of: "\n", with: " / ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if compact.count <= 28 {
            return compact
        }
        return String(compact.prefix(28)) + "…"
    }

    // MARK: - List Mode

    private static func parseList(
        sheet: SpreadsheetSheet,
        maxWeeks: Int,
        warnings: inout [String]
    ) -> [Course] {
        let rows = sheet.rows
        guard !rows.isEmpty else {
            warnings.append("表格为空，未能解析出课程")
            return []
        }

        var bestHeaderRow = -1
        var bestScore = 0
        var bestColumns = ListColumnMap()

        for (rowIndex, row) in rows.enumerated() {
            var columns = ListColumnMap()
            for (column, rawHeader) in row.enumerated() {
                assignListColumn(header: rawHeader, column: column, map: &columns)
            }
            let score = columns.score
            if score > bestScore {
                bestScore = score
                bestHeaderRow = rowIndex
                bestColumns = columns
            }
        }

        guard bestHeaderRow >= 0, bestScore >= 3, let courseColumn = bestColumns.course else {
            warnings.append("未识别到星期网格表头或课程列表表头，未能导入课程")
            return []
        }

        let headerRow = rows[bestHeaderRow]
        let headerCourseText = normalizedListHeader(
            headerRow.indices.contains(courseColumn) ? headerRow[courseColumn] : ""
        )

        var courses: [Course] = []
        var skippedRows = 0

        func cellValue(_ row: [String], _ column: Int?) -> String {
            guard let column = column, column >= 0, column < row.count else { return "" }
            return row[column]
        }

        if bestHeaderRow + 1 < rows.count {
            for rowIndex in (bestHeaderRow + 1)..<rows.count {
                let row = rows[rowIndex]
                if row.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    continue
                }

                let rowCourseText = normalizedListHeader(
                    row.indices.contains(courseColumn) ? row[courseColumn] : ""
                )
                if !headerCourseText.isEmpty && rowCourseText == headerCourseText {
                    continue
                }

                let rawName = cellValue(row, courseColumn)
                let name = cleanCourseName(rawName)
                if name.isEmpty || ["合计", "总计", "小计", "备注", "说明"].contains(name) {
                    continue
                }

                var day: Int?
                if let dayColumn = bestColumns.day {
                    day = parseDayValue(cellValue(row, dayColumn))
                }
                if day == nil, let combinedColumn = bestColumns.combinedTime {
                    day = parseDayValue(cellValue(row, combinedColumn))
                }
                if day == nil {
                    day = detectDayFromMixedText(row.joined(separator: " "))
                }
                guard let finalDay = day, finalDay >= 1, finalDay <= 7 else {
                    skippedRows += 1
                    continue
                }

                let startText = cellValue(row, bestColumns.startSection)
                let endText = cellValue(row, bestColumns.endSection)
                let startParsed = parseSectionRange(startText)
                let endParsed = parseSectionRange(endText)

                var sectionRange: (start: Int, end: Int)?
                if let startValue = startParsed?.start {
                    let endValue = endParsed?.end ?? endParsed?.start ?? startParsed?.end ?? startValue
                    sectionRange = (start: min(startValue, endValue), end: max(startValue, endValue))
                } else if let endValue = endParsed?.end ?? endParsed?.start {
                    sectionRange = (start: endValue, end: endValue)
                } else {
                    var sectionSources: [String] = []
                    let sectionText = cellValue(row, bestColumns.sectionText)
                    if !sectionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sectionSources.append(sectionText)
                    }
                    let combinedText = cellValue(row, bestColumns.combinedTime)
                    if !combinedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sectionSources.append(combinedText)
                    }
                    for source in sectionSources {
                        if let parsed = parseSectionRange(source) {
                            sectionRange = parsed
                            break
                        }
                    }
                }

                guard let resolvedRange = sectionRange else {
                    skippedRows += 1
                    continue
                }
                let startSection = max(1, min(resolvedRange.start, resolvedRange.end))
                let endSection = max(startSection, max(resolvedRange.start, resolvedRange.end))

                var weeks: [Int] = []
                if let weeksColumn = bestColumns.weeks {
                    weeks = parseWeeks(from: cellValue(row, weeksColumn), maxWeeks: maxWeeks)
                }
                if weeks.isEmpty {
                    for (column, text) in row.enumerated() where column != courseColumn {
                        let expressions = findWeekExpressions(
                            in: Array(normalizeWeekText(text)),
                            maxWeeks: maxWeeks
                        )
                        if let first = expressions.first, !first.weeks.isEmpty {
                            weeks = first.weeks
                            break
                        }
                    }
                }
                if weeks.isEmpty {
                    weeks = Array(1...maxWeeks)
                }

                let location = stripListFieldLabel(
                    cellValue(row, bestColumns.location),
                    labels: ["上课地点", "上课教室", "教室", "地点", "校区"]
                )
                let teacher = stripListFieldLabel(
                    cellValue(row, bestColumns.teacher),
                    labels: ["任课教师", "授课教师", "主讲教师", "教师", "老师", "主讲"]
                )
                let finalName = cleanCourseName(name)
                guard !finalName.isEmpty else {
                    skippedRows += 1
                    continue
                }

                let course = Course(
                    name: finalName,
                    teacher: teacher,
                    location: location,
                    dayOfWeek: finalDay,
                    startSection: startSection,
                    endSection: endSection,
                    weeks: weeks,
                    colorIndex: Course.defaultColorIndex(for: finalName),
                    note: ""
                )
                courses.append(course)
            }
        }

        if skippedRows > 0 {
            warnings.append("列表中有 \(skippedRows) 行缺少有效的星期或节次信息，已跳过")
        }
        if courses.isEmpty {
            warnings.append("已识别列表表头，但未能解析出有效课程")
        }
        return courses
    }

    private static func assignListColumn(
        header rawHeader: String,
        column: Int,
        map: inout ListColumnMap
    ) {
        let header = normalizedListHeader(rawHeader)
        guard !header.isEmpty else { return }
        let containsAny: ([String]) -> Bool = { words in
            words.contains { header.contains($0) }
        }

        if containsAny(["教师", "老师", "任课", "授课", "主讲", "teacher"]) {
            if map.teacher == nil { map.teacher = column }
            return
        }
        if containsAny(["地点", "教室", "location", "room"]) {
            if map.location == nil { map.location = column }
            return
        }

        let hasWeekdayWord = containsAny(["星期", "周几", "weekday", "day"])
        if !hasWeekdayWord
            && (containsAny(["周次", "上课周", "教学周", "起止周", "周数", "weeks", "week"]) || header == "周") {
            if map.weeks == nil { map.weeks = column }
            return
        }
        if hasWeekdayWord {
            if map.day == nil { map.day = column }
            return
        }

        if containsAny(["开始", "起始", "起节", "start"]) && containsAny(["节", "section", "period"]) {
            if map.startSection == nil { map.startSection = column }
            return
        }
        if containsAny(["结束", "终止", "止节", "end"]) && containsAny(["节", "section", "period"]) {
            if map.endSection == nil { map.endSection = column }
            return
        }
        if containsAny(["节次", "节", "section", "period"]) {
            if map.sectionText == nil { map.sectionText = column }
            return
        }
        if containsAny(["时间", "time"]) {
            if !containsAny(["开始", "起始", "结束", "终止"]), map.combinedTime == nil {
                map.combinedTime = column
            }
            return
        }
        if containsAny(["课程", "科目", "course"]) || header == "名称" {
            if containsAny(["性质", "类型", "编号", "代码", "学分", "教师", "老师"]) {
                return
            }
            if map.course == nil { map.course = column }
            return
        }
    }

    private static func normalizedListHeader(_ text: String) -> String {
        return normalizeWeekText(text)
            .lowercased()
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripListFieldLabel(_ raw: String, labels: [String]) -> String {
        let cleaned = cleanTextFragment(raw)
        if let value = valueAfterLabel(cleaned, labels: labels), !value.isEmpty {
            return cleanTextFragment(value)
        }
        return cleaned
    }

    // MARK: - Normalization & Deduplication

    private static func normalizeCourses(
        _ input: [Course],
        maxWeeks: Int,
        warnings: inout [String]
    ) -> [Course] {
        let limit = max(1, maxWeeks)
        let allWeeks = Array(1...limit)
        var merged: [Course] = []
        var indexByKey: [String: Int] = [:]
        var invalidCount = 0

        for raw in input {
            let name = cleanCourseName(raw.name)
            guard !name.isEmpty else { continue }
            guard raw.dayOfWeek >= 1, raw.dayOfWeek <= 7 else {
                invalidCount += 1
                continue
            }

            var startSection = max(1, raw.startSection)
            var endSection = max(1, raw.endSection)
            if endSection < startSection {
                let temporary = startSection
                startSection = endSection
                endSection = temporary
            }

            var weeks = Array(Set(raw.weeks.filter { $0 >= 1 && $0 <= limit })).sorted()
            if weeks.isEmpty {
                weeks = allWeeks
            }

            let course = Course(
                id: raw.id,
                name: name,
                teacher: raw.teacher.trimmingCharacters(in: .whitespacesAndNewlines),
                location: raw.location.trimmingCharacters(in: .whitespacesAndNewlines),
                dayOfWeek: raw.dayOfWeek,
                startSection: startSection,
                endSection: endSection,
                weeks: weeks,
                colorIndex: raw.colorIndex,
                note: raw.note
            )

            let key = mergeKey(for: course)
            if let existingIndex = indexByKey[key] {
                var existing = merged[existingIndex]
                existing.weeks = Array(Set(existing.weeks).union(course.weeks)).sorted()
                if existing.teacher.isEmpty && !course.teacher.isEmpty {
                    existing.teacher = course.teacher
                }
                if existing.location.isEmpty && !course.location.isEmpty {
                    existing.location = course.location
                }
                if existing.note.isEmpty && !course.note.isEmpty {
                    existing.note = course.note
                }
                merged[existingIndex] = existing
            } else {
                indexByKey[key] = merged.count
                merged.append(course)
            }
        }

        if invalidCount > 0 {
            warnings.append("有 \(invalidCount) 门课程的星期信息无效，已跳过")
        }

        return merged.sorted { first, second in
            if first.dayOfWeek != second.dayOfWeek {
                return first.dayOfWeek < second.dayOfWeek
            }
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

    private static func mergeKey(for course: Course) -> String {
        let normalizedName = course.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return "\(normalizedName)|\(course.dayOfWeek)|\(course.startSection)|\(course.endSection)"
    }
}

// MARK: - File-Private Models

private struct WeekExpression {
    let start: Int
    let end: Int
    let phrase: String
    let weeks: [Int]
}

private struct SectionExpression {
    let start: Int
    let end: Int
    let startSection: Int
    let endSection: Int
}

private struct ParsedCourseDraft {
    let name: String
    let teacher: String
    let location: String
    let weeks: [Int]
    let explicitSections: (start: Int, end: Int)?
}

private struct WeekLineInfo {
    let text: String
    let expressions: [WeekExpression]
}

private struct ListColumnMap {
    var course: Int?
    var day: Int?
    var sectionText: Int?
    var startSection: Int?
    var endSection: Int?
    var weeks: Int?
    var location: Int?
    var teacher: Int?
    var combinedTime: Int?

    var score: Int {
        var value = 0
        if course != nil { value += 2 }
        if day != nil { value += 1 }
        if sectionText != nil || startSection != nil || endSection != nil || combinedTime != nil {
            value += 1
        }
        if weeks != nil { value += 1 }
        if location != nil { value += 1 }
        if teacher != nil { value += 1 }
        return value
    }
}
