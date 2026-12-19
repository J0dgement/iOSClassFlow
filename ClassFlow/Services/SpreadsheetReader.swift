import Foundation
import CoreFoundation
import Compression

struct SpreadsheetCellSpan: Hashable {
    let row: Int
    let col: Int
    let rowSpan: Int
    let colSpan: Int
}

enum SpreadsheetFormat: String {
    case biff8Xls = "Excel 97-2003 (.xls)"
    case htmlTable = "教务网页表格 (.xls)"
    case spreadsheetML = "Excel XML (.xls)"
    case xlsx = "Excel (.xlsx)"
    case csv = "CSV/TSV 表格"
}

struct SpreadsheetSheet {
    let name: String
    let rows: [[String]]
    let merges: [SpreadsheetCellSpan]
    let format: SpreadsheetFormat
}

enum SpreadsheetReaderError: LocalizedError {
    case emptyFile
    case unsupportedFormat(String)
    case corruptedFile(String)

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "文件内容为空"
        case .unsupportedFormat(let detail):
            return "不支持的文件格式：\(detail)"
        case .corruptedFile(let detail):
            return "文件已损坏或无法解析：\(detail)"
        }
    }
}

enum SpreadsheetReader {
    static func read(url: URL) throws -> SpreadsheetSheet {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw SpreadsheetReaderError.corruptedFile("无法读取文件：\(error.localizedDescription)")
        }
        let name = url.deletingPathExtension().lastPathComponent
        return try readInternal(
            data: data,
            fileExtension: url.pathExtension,
            suggestedName: name.isEmpty ? "Sheet1" : name
        )
    }

    static func read(data: Data, fileExtension: String) throws -> SpreadsheetSheet {
        try readInternal(data: data, fileExtension: fileExtension, suggestedName: "Sheet1")
    }

    private static func readInternal(
        data: Data,
        fileExtension: String,
        suggestedName: String
    ) throws -> SpreadsheetSheet {
        guard !data.isEmpty else {
            throw SpreadsheetReaderError.emptyFile
        }

        if dataHasPrefix(data, [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            return try readBIFF8(data: data)
        }
        if dataHasPrefix(data, [0x50, 0x4B, 0x03, 0x04]) {
            return try readXLSX(data: data, suggestedName: suggestedName)
        }
        if dataHasPrefix(data, [0x50, 0x4B, 0x05, 0x06]) || dataHasPrefix(data, [0x50, 0x4B, 0x07, 0x08]) {
            throw SpreadsheetReaderError.corruptedFile("ZIP 文件为空或已损坏")
        }

        guard let text = decodeText(data) else {
            throw SpreadsheetReaderError.unsupportedFormat("无法识别文件编码")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower.contains("<html")
            || lower.contains("<table")
            || lower.contains("<!doctype html")
            || (lower.contains("<tr") && lower.contains("<td")) {
            return try readHTMLTable(text: text, name: suggestedName)
        }
        if lower.contains("<workbook")
            || lower.contains("schemas-microsoft-com:office:spreadsheet") {
            return try readSpreadsheetML(text: text, name: suggestedName)
        }

        let ext = fileExtension
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        if ext == "csv" || ext == "tsv" || ext == "txt" {
            return readDelimited(text: text, name: suggestedName, fileExtension: ext)
        }

        throw SpreadsheetReaderError.unsupportedFormat("暂不支持 .\(ext) 文件")
    }

    // MARK: - Text & Encoding

    private static func dataHasPrefix(_ data: Data, _ signature: [UInt8]) -> Bool {
        guard data.count >= signature.count else { return false }
        return Array(data.prefix(signature.count)) == signature
    }

    private static func decodeText(_ data: Data) -> String? {
        if data.count >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF {
            if let decoded = String(data: Data(data.dropFirst(3)), encoding: .utf8) {
                return stripBOM(decoded)
            }
        }
        if data.count >= 2 {
            if data[0] == 0xFF && data[1] == 0xFE {
                if let decoded = String(data: data, encoding: .utf16)
                    ?? String(data: Data(data.dropFirst(2)), encoding: .utf16LittleEndian) {
                    return stripBOM(decoded)
                }
            }
            if data[0] == 0xFE && data[1] == 0xFF {
                if let decoded = String(data: data, encoding: .utf16)
                    ?? String(data: Data(data.dropFirst(2)), encoding: .utf16BigEndian) {
                    return stripBOM(decoded)
                }
            }
        }
        if let decoded = String(data: data, encoding: .utf8) {
            return stripBOM(decoded)
        }

        let cfEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        let gbEncoding = String.Encoding(rawValue: cfEncoding)
        if let decoded = String(data: data, encoding: gbEncoding) {
            return stripBOM(decoded)
        }
        return nil
    }

    private static func stripBOM(_ text: String) -> String {
        if text.hasPrefix("\u{FEFF}") {
            return String(text.dropFirst())
        }
        return text
    }

    // MARK: - HTML Table

    private static func readHTMLTable(text: String, name: String) throws -> SpreadsheetSheet {
        let chars = Array(text)
        let count = chars.count
        var index = 0

        var started = false
        var finished = false
        var tableDepth = 0
        var skippingTagName: String?
        var rawRows: [[RawHTMLCell]] = []
        var currentRow: [RawHTMLCell]?
        var inCell = false
        var currentCellText = ""
        var currentCellRowSpan = 1
        var currentCellColSpan = 1

        func finishCell() {
            guard inCell else { return }
            if currentRow == nil {
                currentRow = []
            }
            currentRow?.append(
                RawHTMLCell(
                    text: normalizeHTMLCellText(currentCellText),
                    rowSpan: currentCellRowSpan,
                    colSpan: currentCellColSpan
                )
            )
            currentCellText = ""
            currentCellRowSpan = 1
            currentCellColSpan = 1
            inCell = false
        }

        while index < count && !finished {
            let character = chars[index]
            if character == "<" {
                var tagEnd = index + 1
                var quote: Character?
                while tagEnd < count {
                    let c = chars[tagEnd]
                    if let activeQuote = quote {
                        if c == activeQuote {
                            quote = nil
                        }
                    } else if c == "\"" || c == "'" {
                        quote = c
                    } else if c == ">" {
                        break
                    }
                    tagEnd += 1
                }

                if tagEnd >= count {
                    if started && tableDepth == 1 && inCell && skippingTagName == nil {
                        currentCellText.append(String(chars[index...]))
                    }
                    break
                }

                let rawTag = String(chars[(index + 1)..<tagEnd])
                index = tagEnd + 1

                if rawTag.hasPrefix("!--") {
                    while index + 2 < count {
                        if chars[index] == "-" && chars[index + 1] == "-" && chars[index + 2] == ">" {
                            index += 3
                            break
                        }
                        index += 1
                    }
                    continue
                }

                guard let tag = parseHTMLTag(rawTag) else {
                    continue
                }

                if let skippedName = skippingTagName {
                    if tag.isClosing && tag.name == skippedName {
                        skippingTagName = nil
                    }
                    continue
                }

                if !tag.isClosing && (tag.name == "script" || tag.name == "style") {
                    skippingTagName = tag.name
                    continue
                }

                if tag.name == "table" {
                    if !started {
                        if !tag.isClosing {
                            started = true
                            tableDepth = 1
                        }
                    } else if tag.isClosing {
                        tableDepth -= 1
                        if tableDepth <= 0 {
                            finished = true
                        }
                    } else {
                        tableDepth += 1
                    }
                    continue
                }

                guard started, tableDepth == 1 else {
                    continue
                }

                switch tag.name {
                case "tr":
                    if tag.isClosing {
                        if inCell {
                            finishCell()
                        }
                        if let row = currentRow {
                            rawRows.append(row)
                            currentRow = nil
                        }
                    } else {
                        if inCell {
                            finishCell()
                        }
                        if let row = currentRow {
                            rawRows.append(row)
                        }
                        currentRow = []
                    }
                case "td", "th":
                    if tag.isClosing {
                        if inCell {
                            if currentRow == nil {
                                currentRow = []
                            }
                            finishCell()
                        }
                    } else {
                        if inCell {
                            finishCell()
                        }
                        if currentRow == nil {
                            currentRow = []
                        }
                        let rowSpanValue = Int((tag.attributes["rowspan"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
                        let colSpanValue = Int((tag.attributes["colspan"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
                        currentCellRowSpan = min(max(1, rowSpanValue), 1_000)
                        currentCellColSpan = min(max(1, colSpanValue), 1_000)
                        currentCellText = ""
                        inCell = true
                    }
                case "br":
                    if inCell {
                        currentCellText.append("\n")
                    }
                case "p", "div":
                    if inCell {
                        if tag.isClosing {
                            currentCellText.append("\n")
                        } else if !currentCellText.isEmpty && !currentCellText.hasSuffix("\n") {
                            currentCellText.append("\n")
                        }
                    }
                default:
                    break
                }
            } else {
                if started && tableDepth == 1 && skippingTagName == nil && inCell {
                    currentCellText.append(character)
                }
                index += 1
            }
        }

        guard started else {
            throw SpreadsheetReaderError.corruptedFile("HTML 中未找到 <table> 表格")
        }

        if inCell {
            finishCell()
        }
        if let row = currentRow {
            rawRows.append(row)
        }

        let rowCount = rawRows.count
        var grid: [[String]] = []
        var occupied: [Int: Set<Int>] = [:]
        var merges: [SpreadsheetCellSpan] = []

        for rowIndex in 0..<rowCount {
            var values: [String] = []
            var column = 0
            for cell in rawRows[rowIndex] {
                let occupiedInRow = occupied[rowIndex] ?? []
                while occupiedInRow.contains(column) {
                    column += 1
                }
                while values.count <= column {
                    values.append("")
                }
                values[column] = cell.text

                let remainingRows = max(1, rowCount - rowIndex)
                let rowSpan = max(1, min(min(cell.rowSpan, remainingRows), 2_000))
                let colSpan = max(1, min(cell.colSpan, 256))
                if rowSpan > 1 || colSpan > 1 {
                    merges.append(
                        SpreadsheetCellSpan(
                            row: rowIndex,
                            col: column,
                            rowSpan: rowSpan,
                            colSpan: colSpan
                        )
                    )
                }

                for r in rowIndex..<(rowIndex + rowSpan) {
                    var columns = occupied[r] ?? []
                    for c in column..<(column + colSpan) {
                        columns.insert(c)
                    }
                    occupied[r] = columns
                }

                while values.count < column + colSpan {
                    values.append("")
                }
                column += colSpan
            }
            grid.append(values)
        }

        let width = grid.map { $0.count }.max() ?? 0
        if width > 0 {
            for rowIndex in grid.indices where grid[rowIndex].count < width {
                grid[rowIndex].append(contentsOf: Array(repeating: "", count: width - grid[rowIndex].count))
            }
        }

        return SpreadsheetSheet(
            name: name.isEmpty ? "Sheet1" : name,
            rows: grid,
            merges: merges,
            format: .htmlTable
        )
    }

    private static func parseHTMLTag(_ rawTag: String) -> (name: String, isClosing: Bool, attributes: [String: String])? {
        let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("!"), !trimmed.hasPrefix("?") else {
            return nil
        }
        let chars = Array(trimmed)
        var cursor = 0
        var isClosing = false
        if chars[cursor] == "/" {
            isClosing = true
            cursor += 1
            while cursor < chars.count && chars[cursor].isWhitespace {
                cursor += 1
            }
        }
        let nameStart = cursor
        while cursor < chars.count {
            let c = chars[cursor]
            if c.isWhitespace || c == "/" || c == ">" {
                break
            }
            cursor += 1
        }
        guard cursor > nameStart else { return nil }
        let name = String(chars[nameStart..<cursor]).lowercased()
        let attributePart = cursor < chars.count ? String(chars[cursor...]) : ""
        let attributes = isClosing ? [:] : parseHTMLAttributes(attributePart)
        return (name: name, isClosing: isClosing, attributes: attributes)
    }

    private static func parseHTMLAttributes(_ raw: String) -> [String: String] {
        let chars = Array(raw)
        let count = chars.count
        var attributes: [String: String] = [:]
        var cursor = 0

        while cursor < count {
            while cursor < count && (chars[cursor].isWhitespace || chars[cursor] == "/" || chars[cursor] == ">") {
                cursor += 1
            }
            guard cursor < count else { break }

            let nameStart = cursor
            while cursor < count {
                let c = chars[cursor]
                if c.isWhitespace || c == "=" || c == "/" || c == ">" {
                    break
                }
                cursor += 1
            }
            let name = String(chars[nameStart..<cursor]).lowercased()
            guard !name.isEmpty else {
                cursor += 1
                continue
            }

            while cursor < count && chars[cursor].isWhitespace {
                cursor += 1
            }

            if cursor < count && chars[cursor] == "=" {
                cursor += 1
                while cursor < count && chars[cursor].isWhitespace {
                    cursor += 1
                }
                var value = ""
                if cursor < count && (chars[cursor] == "\"" || chars[cursor] == "'") {
                    let quote = chars[cursor]
                    cursor += 1
                    let valueStart = cursor
                    while cursor < count && chars[cursor] != quote {
                        cursor += 1
                    }
                    if cursor > valueStart {
                        value = String(chars[valueStart..<cursor])
                    }
                    if cursor < count {
                        cursor += 1
                    }
                } else {
                    let valueStart = cursor
                    while cursor < count {
                        let c = chars[cursor]
                        if c.isWhitespace || c == ">" {
                            break
                        }
                        if c == "/" && cursor + 1 < count && chars[cursor + 1] == ">" {
                            break
                        }
                        cursor += 1
                    }
                    if cursor > valueStart {
                        value = String(chars[valueStart..<cursor])
                    }
                }
                attributes[name] = value
            } else {
                attributes[name] = ""
            }
        }
        return attributes
    }

    private static func normalizeHTMLCellText(_ raw: String) -> String {
        var text = decodeHTMLEntities(raw)
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        text = text.replacingOccurrences(of: "\u{00A0}", with: " ")

        let lines = text.components(separatedBy: "\n").map { line in
            line.trimmingCharacters(in: .whitespaces)
        }
        var result: [String] = []
        var lastWasBlank = false
        for line in lines {
            if line.isEmpty {
                if result.isEmpty || lastWasBlank {
                    continue
                }
                result.append("")
                lastWasBlank = true
            } else {
                result.append(line)
                lastWasBlank = false
            }
        }
        while let last = result.last, last.isEmpty {
            result.removeLast()
        }
        return result.joined(separator: "\n")
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        let chars = Array(input)
        let count = chars.count
        var result = ""
        var index = 0

        while index < count {
            let current = chars[index]
            if current == "&" {
                var cursor = index + 1
                var foundSemicolon = false
                var entity = ""
                while cursor < count && cursor - index <= 16 {
                    let c = chars[cursor]
                    if c == ";" {
                        entity = String(chars[(index + 1)..<cursor])
                        foundSemicolon = true
                        cursor += 1
                        break
                    }
                    if c == "&" || c == "<" || c == " " || c == "\n" {
                        break
                    }
                    cursor += 1
                }
                if foundSemicolon, let decoded = decodeHTMLEntity(entity) {
                    result += decoded
                    index = cursor
                    continue
                }
            }
            result.append(current)
            index += 1
        }
        return result
    }

    private static func decodeHTMLEntity(_ entity: String) -> String? {
        guard !entity.isEmpty else { return nil }
        let lower = entity.lowercased()
        switch lower {
        case "nbsp": return " "
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "ldquo": return "“"
        case "rdquo": return "”"
        case "lsquo": return "‘"
        case "rsquo": return "’"
        case "mdash": return "—"
        case "ndash": return "–"
        case "middot": return "·"
        case "hellip": return "…"
        default: break
        }

        if lower.hasPrefix("#") {
            let body = String(lower.dropFirst())
            var code: UInt32?
            if body.hasPrefix("x") {
                code = UInt32(body.dropFirst(), radix: 16)
            } else {
                code = UInt32(body, radix: 10)
            }
            if let code = code, let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
        }
        return nil
    }

    // MARK: - CSV / TSV

    private static func readDelimited(text: String, name: String, fileExtension: String) -> SpreadsheetSheet {
        let cleaned = stripBOM(text)
        let delimiter = chooseDelimiter(for: cleaned, fileExtension: fileExtension)
        let chars = Array(cleaned)
        let count = chars.count

        var rows: [[String]] = []
        var currentRow: [String] = []
        var field = ""
        var inQuotes = false
        var index = 0
        var sawAnyCharacter = false

        while index < count {
            let character = chars[index]
            sawAnyCharacter = true

            if inQuotes {
                if character == "\"" {
                    if index + 1 < count && chars[index + 1] == "\"" {
                        field.append("\"")
                        index += 2
                        continue
                    }
                    inQuotes = false
                    index += 1
                    continue
                }
                field.append(character)
                index += 1
                continue
            }

            if character == "\"" && field.isEmpty {
                inQuotes = true
                index += 1
                continue
            }

            if character == delimiter {
                currentRow.append(field)
                field = ""
                index += 1
                continue
            }

            if character == "\n" || character == "\r" {
                if character == "\r" && index + 1 < count && chars[index + 1] == "\n" {
                    index += 1
                }
                currentRow.append(field)
                field = ""
                rows.append(currentRow)
                currentRow = []
                index += 1
                continue
            }

            field.append(character)
            index += 1
        }

        if !field.isEmpty || !currentRow.isEmpty {
            currentRow.append(field)
            rows.append(currentRow)
        } else if sawAnyCharacter && rows.isEmpty && inQuotes {
            rows.append([field])
        }

        while let last = rows.last, last.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            rows.removeLast()
        }

        let width = rows.map { $0.count }.max() ?? 0
        let normalizedRows: [[String]]
        if width > 0 {
            normalizedRows = rows.map { row in
                if row.count < width {
                    return row + Array(repeating: "", count: width - row.count)
                }
                return row
            }
        } else {
            normalizedRows = []
        }

        return SpreadsheetSheet(
            name: name.isEmpty ? "Sheet1" : name,
            rows: normalizedRows,
            merges: [],
            format: .csv
        )
    }

    private static func chooseDelimiter(for text: String, fileExtension: String) -> Character {
        let firstLine = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map { String($0) } ?? ""
        let tabs = firstLine.filter { $0 == "\t" }.count
        let commas = firstLine.filter { $0 == "," }.count
        if fileExtension == "tsv" {
            return "\t"
        }
        if fileExtension == "csv" {
            return (tabs > 0 && commas == 0) ? "\t" : ","
        }
        return tabs > commas ? "\t" : ","
    }

    // MARK: - XLSX (ZIP + XML)

    private static func readXLSX(data: Data, suggestedName: String) throws -> SpreadsheetSheet {
        let bytes = [UInt8](data)
        let entries = try readZIPEntries(bytes)

        var sharedStrings: [String] = []
        if let sharedEntry = entries.first(where: {
            normalizeZipPath($0.name).lowercased() == "xl/sharedstrings.xml"
        }) {
            let sharedData = try extractZipEntry(sharedEntry, from: bytes)
            sharedStrings = try parseSharedStrings(sharedData)
        }

        let candidates = entries.filter { entry in
            let path = normalizeZipPath(entry.name).lowercased()
            return path.hasPrefix("xl/worksheets/sheet") && path.hasSuffix(".xml")
        }.sorted { first, second in
            let firstNumber = sheetNumber(from: first.name)
            let secondNumber = sheetNumber(from: second.name)
            if firstNumber != secondNumber {
                return firstNumber < secondNumber
            }
            return first.name.lowercased() < second.name.lowercased()
        }

        guard let worksheetEntry = candidates.first else {
            throw SpreadsheetReaderError.corruptedFile("XLSX 中未找到 worksheet")
        }

        let worksheetData = try extractZipEntry(worksheetEntry, from: bytes)
        let worksheetDelegate = XLSXWorksheetDelegate(sharedStrings: sharedStrings)
        let worksheetParser = XMLParser(data: worksheetData)
        worksheetParser.delegate = worksheetDelegate
        worksheetParser.shouldProcessNamespaces = false
        worksheetParser.shouldResolveExternalEntities = false
        guard worksheetParser.parse() else {
            let detail = worksheetParser.parserError?.localizedDescription ?? "XML 格式错误"
            throw SpreadsheetReaderError.corruptedFile("worksheet 解析失败：\(detail)")
        }

        var rows = worksheetDelegate.rows
        let merges = worksheetDelegate.merges
        normalizeGrid(&rows, merges: merges)

        var sheetName = suggestedName
        if let workbookEntry = entries.first(where: {
            normalizeZipPath($0.name).lowercased() == "xl/workbook.xml"
        }), let workbookData = try? extractZipEntry(workbookEntry, from: bytes) {
            let workbookDelegate = XLSXWorkbookDelegate()
            let workbookParser = XMLParser(data: workbookData)
            workbookParser.delegate = workbookDelegate
            workbookParser.shouldProcessNamespaces = false
            workbookParser.shouldResolveExternalEntities = false
            if workbookParser.parse(), let firstSheetName = workbookDelegate.firstSheetName, !firstSheetName.isEmpty {
                sheetName = firstSheetName
            }
        }
        if sheetName.isEmpty {
            sheetName = "Sheet1"
        }

        return SpreadsheetSheet(
            name: sheetName,
            rows: rows,
            merges: merges,
            format: .xlsx
        )
    }

    private static func sheetNumber(from path: String) -> Int {
        let lower = normalizeZipPath(path).lowercased()
        let base = lower.split(separator: "/").last.map { String($0) } ?? lower
        let digits = base.filter { $0.isNumber }
        return Int(digits) ?? Int.max
    }

    private static func parseSharedStrings(_ data: Data) throws -> [String] {
        let delegate = XLSXSharedStringsDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            let detail = parser.parserError?.localizedDescription ?? "XML 格式错误"
            throw SpreadsheetReaderError.corruptedFile("sharedStrings.xml 解析失败：\(detail)")
        }
        return delegate.strings
    }

    private static func readZIPEntries(_ bytes: [UInt8]) throws -> [ZipEntry] {
        guard bytes.count >= 22 else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 文件过短")
        }
        let minimumOffset = max(0, bytes.count - 22 - 65_535)
        var scan = bytes.count - 22
        var eocdOffset: Int?
        while scan >= minimumOffset {
            if bytes[scan] == 0x50 && bytes[scan + 1] == 0x4B && bytes[scan + 2] == 0x05 && bytes[scan + 3] == 0x06 {
                let commentLength = Int(readUInt16LE(bytes, scan + 20) ?? 0)
                if scan + 22 + commentLength <= bytes.count {
                    eocdOffset = scan
                    break
                }
            }
            scan -= 1
        }
        guard let eocd = eocdOffset else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 结束记录缺失")
        }
        guard let totalEntriesRaw = readUInt16LE(bytes, eocd + 10),
              let directorySizeRaw = readUInt32LE(bytes, eocd + 12),
              let directoryOffsetRaw = readUInt32LE(bytes, eocd + 16) else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 结束记录不完整")
        }
        if totalEntriesRaw == 0xFFFF || directorySizeRaw == 0xFFFF_FFFF || directoryOffsetRaw == 0xFFFF_FFFF {
            throw SpreadsheetReaderError.corruptedFile("暂不支持 ZIP64 格式")
        }

        let totalEntries = Int(totalEntriesRaw)
        let directoryOffset = Int(directoryOffsetRaw)
        let directorySize = Int(directorySizeRaw)
        guard totalEntries >= 0, totalEntries <= 100_000,
              directoryOffset >= 0, directorySize >= 0,
              directoryOffset + directorySize <= bytes.count else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 中央目录越界")
        }

        var entries: [ZipEntry] = []
        entries.reserveCapacity(totalEntries)
        var cursor = directoryOffset

        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count,
                  let signature = readUInt32LE(bytes, cursor), signature == 0x0201_4B50,
                  let method = readUInt16LE(bytes, cursor + 10),
                  let compressedRaw = readUInt32LE(bytes, cursor + 20),
                  let uncompressedRaw = readUInt32LE(bytes, cursor + 24),
                  let nameLengthRaw = readUInt16LE(bytes, cursor + 28),
                  let extraLengthRaw = readUInt16LE(bytes, cursor + 30),
                  let commentLengthRaw = readUInt16LE(bytes, cursor + 32),
                  let localOffsetRaw = readUInt32LE(bytes, cursor + 42) else {
                throw SpreadsheetReaderError.corruptedFile("ZIP 中央目录项损坏")
            }
            if compressedRaw == 0xFFFF_FFFF || uncompressedRaw == 0xFFFF_FFFF || localOffsetRaw == 0xFFFF_FFFF {
                throw SpreadsheetReaderError.corruptedFile("暂不支持 ZIP64 条目")
            }

            let nameLength = Int(nameLengthRaw)
            let extraLength = Int(extraLengthRaw)
            let commentLength = Int(commentLengthRaw)
            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd <= bytes.count else {
                throw SpreadsheetReaderError.corruptedFile("ZIP 文件名越界")
            }
            let nameBytes = Array(bytes[nameStart..<nameEnd])
            let name = String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1)
                ?? ""

            entries.append(
                ZipEntry(
                    name: name,
                    method: method,
                    compressedSize: Int(compressedRaw),
                    uncompressedSize: Int(uncompressedRaw),
                    localHeaderOffset: Int(localOffsetRaw)
                )
            )

            cursor = nameEnd + extraLength + commentLength
            guard cursor <= bytes.count else {
                throw SpreadsheetReaderError.corruptedFile("ZIP 中央目录项越界")
            }
        }
        return entries
    }

    private static func extractZipEntry(_ entry: ZipEntry, from bytes: [UInt8]) throws -> Data {
        let localOffset = entry.localHeaderOffset
        guard localOffset >= 0, localOffset + 30 <= bytes.count else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 本地文件头越界")
        }
        guard let signature = readUInt32LE(bytes, localOffset), signature == 0x0403_4B50,
              let nameLengthRaw = readUInt16LE(bytes, localOffset + 26),
              let extraLengthRaw = readUInt16LE(bytes, localOffset + 28) else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 本地文件头损坏")
        }
        let nameLength = Int(nameLengthRaw)
        let extraLength = Int(extraLengthRaw)
        let dataStart = localOffset + 30 + nameLength + extraLength
        let dataEnd = dataStart + entry.compressedSize
        guard dataStart >= 0, entry.compressedSize >= 0, dataEnd <= bytes.count else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 压缩数据越界")
        }
        let maximumEntrySize = 64 * 1024 * 1024
        guard entry.uncompressedSize >= 0, entry.uncompressedSize <= maximumEntrySize else {
            throw SpreadsheetReaderError.corruptedFile("ZIP 条目解压后过大")
        }

        if entry.method == 0 {
            guard entry.uncompressedSize <= entry.compressedSize,
                  dataStart + entry.uncompressedSize <= bytes.count else {
                throw SpreadsheetReaderError.corruptedFile("ZIP Stored 条目长度异常")
            }
            return Data(bytes[dataStart..<(dataStart + entry.uncompressedSize)])
        }

        guard entry.method == 8 else {
            throw SpreadsheetReaderError.corruptedFile("不支持的 ZIP 压缩方式：\(entry.method)")
        }

        let expectedSize = entry.uncompressedSize
        if expectedSize == 0 {
            return Data()
        }
        guard entry.compressedSize > 0 else {
            throw SpreadsheetReaderError.corruptedFile("ZIP Deflate 数据为空")
        }
        let compressed = Array(bytes[dataStart..<dataEnd])

        if let decoded = decodeDeflate(compressed, capacity: expectedSize) {
            return Data(decoded)
        }

        var fallbackCapacity = max(compressed.count * 4, 65_536)
        for _ in 0..<6 {
            if fallbackCapacity > maximumEntrySize {
                break
            }
            if let decoded = decodeDeflate(compressed, capacity: fallbackCapacity) {
                return Data(decoded)
            }
            fallbackCapacity *= 2
        }
        throw SpreadsheetReaderError.corruptedFile("ZIP Deflate 解压失败")
    }

    private static func decodeDeflate(_ compressed: [UInt8], capacity: Int) -> [UInt8]? {
        guard capacity > 0, !compressed.isEmpty else { return nil }
        var output = [UInt8](repeating: 0, count: capacity)
        let decodedCount: Int = output.withUnsafeMutableBufferPointer { destination in
            compressed.withUnsafeBufferPointer { source in
                guard let destinationBase = destination.baseAddress,
                      let sourceBase = source.baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    destinationBase,
                    destination.count,
                    sourceBase,
                    source.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0, decodedCount <= capacity else {
            return nil
        }
        return Array(output.prefix(decodedCount))
    }

    private static func normalizeGrid(_ rows: inout [[String]], merges: [SpreadsheetCellSpan]) {
        var maxColumns = rows.map { $0.count }.max() ?? 0
        for merge in merges where merge.row >= 0 && merge.col >= 0 {
            let span = max(1, min(merge.colSpan, spreadsheetMaxMergeColumnSpan))
            maxColumns = max(maxColumns, merge.col + span)
        }
        maxColumns = min(maxColumns, spreadsheetMaxColumns)

        if maxColumns > 0 {
            for index in rows.indices {
                if rows[index].count > maxColumns {
                    rows[index] = Array(rows[index].prefix(maxColumns))
                } else if rows[index].count < maxColumns {
                    rows[index].append(contentsOf: Array(repeating: "", count: maxColumns - rows[index].count))
                }
            }
        }

        let mergeBottom = merges.map { merge -> Int in
            let span = max(1, min(merge.rowSpan, spreadsheetMaxMergeRowSpan))
            return merge.row + span
        }.max() ?? 0
        let targetRows = min(max(rows.count, mergeBottom), spreadsheetMaxRows)
        if rows.count < targetRows {
            rows.append(contentsOf: Array(repeating: Array(repeating: "", count: maxColumns), count: targetRows - rows.count))
        } else if rows.count > spreadsheetMaxRows {
            rows = Array(rows.prefix(spreadsheetMaxRows))
        }
    }

    // MARK: - SpreadsheetML XML (.xls)

    private static func readSpreadsheetML(text: String, name: String) throws -> SpreadsheetSheet {
        guard let data = text.data(using: .utf8) else {
            throw SpreadsheetReaderError.corruptedFile("SpreadsheetML 文本编码无效")
        }
        let fallbackName = name.isEmpty ? "Sheet1" : name
        let delegate = SpreadsheetMLDelegate(fallbackName: fallbackName)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            let detail = parser.parserError?.localizedDescription ?? "XML 格式错误"
            throw SpreadsheetReaderError.corruptedFile("SpreadsheetML 解析失败：\(detail)")
        }

        var rows = delegate.rows
        let merges = delegate.merges
        normalizeGrid(&rows, merges: merges)

        let resolvedName = delegate.sheetName.trimmingCharacters(in: .whitespacesAndNewlines)
        return SpreadsheetSheet(
            name: resolvedName.isEmpty ? fallbackName : resolvedName,
            rows: rows,
            merges: merges,
            format: .spreadsheetML
        )
    }

    // MARK: - BIFF8 (.xls / OLE2 CFBF)

    private static func readBIFF8(data: Data) throws -> SpreadsheetSheet {
        let container = try CFBFContainer(bytes: [UInt8](data))
        guard let workbookEntry = container.firstStream(named: ["Workbook", "Book"]) else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 中未找到 Workbook 流")
        }
        let workbook = try container.readStream(entry: workbookEntry)
        guard workbook.count >= 8 else {
            throw SpreadsheetReaderError.corruptedFile("Workbook 流为空或已损坏")
        }

        var records: [BIFFRecord] = []
        var cursor = 0
        while cursor + 4 <= workbook.count {
            guard let opcode = readUInt16LE(workbook, cursor),
                  let lengthRaw = readUInt16LE(workbook, cursor + 2) else {
                break
            }
            let payloadStart = cursor + 4
            let length = Int(lengthRaw)
            guard payloadStart + length <= workbook.count else {
                break
            }
            records.append(BIFFRecord(opcode: opcode, offset: payloadStart, length: length))
            cursor = payloadStart + length
        }
        guard !records.isEmpty else {
            throw SpreadsheetReaderError.corruptedFile("Workbook 记录为空")
        }

        var boundsheets: [(name: String, offset: Int)] = []
        var sharedStrings: [String] = []
        var recordIndex = 0

        while recordIndex < records.count {
            let record = records[recordIndex]
            if record.opcode == 0x00FC {
                var chunks: [[UInt8]] = []
                chunks.append(Array(workbook[record.offset..<(record.offset + record.length)]))
                var nextIndex = recordIndex + 1
                while nextIndex < records.count && records[nextIndex].opcode == 0x003C {
                    let continuation = records[nextIndex]
                    chunks.append(Array(workbook[continuation.offset..<(continuation.offset + continuation.length)]))
                    nextIndex += 1
                }
                sharedStrings = parseSST(chunks: chunks)
                recordIndex = nextIndex
                continue
            }
            if record.opcode == 0x0085, let bound = parseBoundSheet(workbook: workbook, record: record) {
                boundsheets.append(bound)
            }
            recordIndex += 1
        }

        var fallbackName: String?
        for bound in boundsheets {
            guard bound.offset >= 0, bound.offset + 4 <= workbook.count else {
                continue
            }
            if fallbackName == nil {
                fallbackName = bound.name
            }
            let parsed = parseBIFFWorksheet(workbook: workbook, startOffset: bound.offset, sst: sharedStrings)
            let hasContent = parsed.rows.contains { row in
                row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }
            if hasContent {
                let resolvedName = bound.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return SpreadsheetSheet(
                    name: resolvedName.isEmpty ? "Sheet1" : resolvedName,
                    rows: parsed.rows,
                    merges: parsed.merges,
                    format: .biff8Xls
                )
            }
        }

        if let fallbackName = fallbackName {
            let resolvedName = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
            return SpreadsheetSheet(
                name: resolvedName.isEmpty ? "Sheet1" : resolvedName,
                rows: [],
                merges: [],
                format: .biff8Xls
            )
        }
        throw SpreadsheetReaderError.corruptedFile("未找到可解析的 BIFF8 工作表")
    }

    private static func parseBoundSheet(workbook: [UInt8], record: BIFFRecord) -> (name: String, offset: Int)? {
        let start = record.offset
        let end = record.offset + record.length
        guard record.length >= 8, end <= workbook.count,
              let offset = readUInt32LE(workbook, start) else {
            return nil
        }
        let characterCount = Int(workbook[start + 6])
        let flags = workbook[start + 7]
        let usesUTF16 = (flags & 0x01) != 0
        let nameStart = start + 8
        let byteCount = usesUTF16 ? characterCount * 2 : characterCount
        guard byteCount >= 0, nameStart + byteCount <= end else {
            return nil
        }
        let nameBytes = Array(workbook[nameStart..<(nameStart + byteCount)])
        let name: String
        if usesUTF16 {
            name = String(bytes: nameBytes, encoding: .utf16LittleEndian) ?? ""
        } else {
            name = String(bytes: nameBytes, encoding: .isoLatin1) ?? ""
        }
        return (name: name, offset: Int(offset))
    }

    private static func parseSST(chunks: [[UInt8]]) -> [String] {
        guard let first = chunks.first, first.count >= 8,
              let uniqueCountRaw = readUInt32LE(first, 4) else {
            return []
        }
        let uniqueCount = Int(min(uniqueCountRaw, 1_000_000))
        var segments: [[UInt8]] = [Array(first.dropFirst(8))]
        if chunks.count > 1 {
            segments.append(contentsOf: chunks.dropFirst())
        }

        var cursor = SSTCursor(segments: segments)
        var strings: [String] = []
        strings.reserveCapacity(min(uniqueCount, 100_000))

        var stringIndex = 0
        while stringIndex < uniqueCount {
            guard cursor.hasMore else { break }
            guard let characterCount = cursor.readUInt16(),
                  let flags = cursor.readUInt8() else {
                break
            }

            var richRuns = 0
            if (flags & 0x08) != 0 {
                guard let runs = cursor.readUInt16() else { break }
                richRuns = Int(runs)
            }
            var extSize = 0
            if (flags & 0x04) != 0 {
                guard let ext = cursor.readUInt32() else { break }
                extSize = Int(ext)
            }

            let usesUTF16 = (flags & 0x01) != 0
            let text = cursor.readString(charCount: Int(characterCount), highByte: usesUTF16)
            strings.append(text)

            cursor.skipRaw(richRuns * 4)
            cursor.skipRaw(extSize)
            stringIndex += 1
        }
        return strings
    }

    private static func parseBIFFWorksheet(
        workbook: [UInt8],
        startOffset: Int,
        sst: [String]
    ) -> BIFFWorksheetData {
        var cells: [Int: [Int: String]] = [:]
        var merges: [SpreadsheetCellSpan] = []
        var position = startOffset
        var recordCounter = 0
        let maximumRecords = 2_000_000

        while position + 4 <= workbook.count && recordCounter < maximumRecords {
            recordCounter += 1
            guard let opcode = readUInt16LE(workbook, position),
                  let lengthRaw = readUInt16LE(workbook, position + 2) else {
                break
            }
            let length = Int(lengthRaw)
            let payload = position + 4
            let end = payload + length
            guard end <= workbook.count else {
                break
            }

            switch opcode {
            case 0x000A:
                return buildBIFFGrid(cells: cells, merges: merges)

            case 0x00FD: // LABELSST
                if length >= 10,
                   let row = readUInt16LE(workbook, payload),
                   let col = readUInt16LE(workbook, payload + 2),
                   let sstIndex = readUInt32LE(workbook, payload + 6) {
                    let index = Int(sstIndex)
                    if index >= 0 && index < sst.count {
                        setBIFFCell(&cells, row: Int(row), col: Int(col), value: sst[index])
                    }
                }

            case 0x0204: // LABEL
                if length >= 9,
                   let row = readUInt16LE(workbook, payload),
                   let col = readUInt16LE(workbook, payload + 2),
                   let text = parseBIFFUnicodeString(workbook, start: payload + 6, end: end) {
                    setBIFFCell(&cells, row: Int(row), col: Int(col), value: text)
                }

            case 0x0203: // NUMBER
                if length >= 14,
                   let row = readUInt16LE(workbook, payload),
                   let col = readUInt16LE(workbook, payload + 2),
                   let value = readDoubleLE(workbook, payload + 6) {
                    setBIFFCell(
                        &cells,
                        row: Int(row),
                        col: Int(col),
                        value: formatSpreadsheetNumber(value)
                    )
                }

            case 0x027E: // RK
                if length >= 10,
                   let row = readUInt16LE(workbook, payload),
                   let col = readUInt16LE(workbook, payload + 2),
                   let rk = readUInt32LE(workbook, payload + 6) {
                    let value = decodeRK(rk)
                    setBIFFCell(
                        &cells,
                        row: Int(row),
                        col: Int(col),
                        value: formatSpreadsheetNumber(value)
                    )
                }

            case 0x00BD: // MULRK
                if length >= 12,
                   let row = readUInt16LE(workbook, payload),
                   let firstCol = readUInt16LE(workbook, payload + 2) {
                    let count = (length - 6) / 6
                    if count > 0 {
                        for cellIndex in 0..<count {
                            let entryOffset = payload + 4 + cellIndex * 6
                            guard entryOffset + 6 <= end - 2,
                                  let rk = readUInt32LE(workbook, entryOffset + 2) else {
                                break
                            }
                            let value = decodeRK(rk)
                            setBIFFCell(
                                &cells,
                                row: Int(row),
                                col: Int(firstCol) + cellIndex,
                                value: formatSpreadsheetNumber(value)
                            )
                        }
                    }
                }

            case 0x0006: // FORMULA (+ optional STRING record 0x0207)
                if length >= 20,
                   let row = readUInt16LE(workbook, payload),
                   let col = readUInt16LE(workbook, payload + 2) {
                    var handledStringResult = false
                    let nextPosition = end
                    if nextPosition + 4 <= workbook.count,
                       let nextOpcode = readUInt16LE(workbook, nextPosition),
                       nextOpcode == 0x0207,
                       let nextLengthRaw = readUInt16LE(workbook, nextPosition + 2) {
                        let nextLength = Int(nextLengthRaw)
                        let nextPayload = nextPosition + 4
                        let nextEnd = nextPayload + nextLength
                        if nextEnd <= workbook.count,
                           let text = parseBIFFUnicodeString(workbook, start: nextPayload, end: nextEnd) {
                            setBIFFCell(&cells, row: Int(row), col: Int(col), value: text)
                            position = nextEnd
                            handledStringResult = true
                        }
                    }
                    if handledStringResult {
                        continue
                    }
                    if let value = readDoubleLE(workbook, payload + 6), value.isFinite {
                        setBIFFCell(
                            &cells,
                            row: Int(row),
                            col: Int(col),
                            value: formatSpreadsheetNumber(value)
                        )
                    }
                }

            case 0x00E5: // MERGECELLS
                if length >= 2, let countRaw = readUInt16LE(workbook, payload) {
                    let maximumCount = (length - 2) / 8
                    let mergeCount = min(Int(countRaw), maximumCount)
                    if mergeCount > 0 {
                        for mergeIndex in 0..<mergeCount {
                            let reference = payload + 2 + mergeIndex * 8
                            guard let firstRow = readUInt16LE(workbook, reference),
                                  let lastRow = readUInt16LE(workbook, reference + 2),
                                  let firstCol = readUInt16LE(workbook, reference + 4),
                                  let lastCol = readUInt16LE(workbook, reference + 6) else {
                                continue
                            }
                            let rowStart = Int(min(firstRow, lastRow))
                            let rowEnd = Int(max(firstRow, lastRow))
                            let colStart = Int(min(firstCol, lastCol))
                            let colEnd = Int(max(firstCol, lastCol))
                            guard rowStart >= 0, colStart >= 0 else { continue }
                            let rowSpan = rowEnd - rowStart + 1
                            let colSpan = colEnd - colStart + 1
                            if rowSpan > 1 || colSpan > 1 {
                                merges.append(
                                    SpreadsheetCellSpan(
                                        row: rowStart,
                                        col: colStart,
                                        rowSpan: min(rowSpan, spreadsheetMaxMergeRowSpan),
                                        colSpan: min(colSpan, spreadsheetMaxMergeColumnSpan)
                                    )
                                )
                            }
                        }
                    }
                }

            default:
                break
            }

            position = end
        }

        return buildBIFFGrid(cells: cells, merges: merges)
    }

    private static func parseBIFFUnicodeString(
        _ bytes: [UInt8],
        start: Int,
        end: Int
    ) -> String? {
        guard start >= 0, start + 3 <= end, end <= bytes.count else {
            return nil
        }
        guard let characterCountRaw = readUInt16LE(bytes, start) else {
            return nil
        }
        let characterCount = Int(characterCountRaw)
        let flags = bytes[start + 2]
        let usesUTF16 = (flags & 0x01) != 0
        let characterStart = start + 3
        let availableBytes = end - characterStart
        guard availableBytes >= 0 else { return nil }

        let bytesPerCharacter = usesUTF16 ? 2 : 1
        let availableCharacters = availableBytes / bytesPerCharacter
        let usableCharacters = min(characterCount, availableCharacters)
        guard usableCharacters > 0 else { return "" }
        let byteCount = usableCharacters * bytesPerCharacter
        let slice = Array(bytes[characterStart..<(characterStart + byteCount)])
        if usesUTF16 {
            return String(data: Data(slice), encoding: .utf16LittleEndian)
        }
        return String(data: Data(slice), encoding: .isoLatin1)
    }

    private static func setBIFFCell(
        _ cells: inout [Int: [Int: String]],
        row: Int,
        col: Int,
        value: String
    ) {
        guard row >= 0, row < spreadsheetMaxRows,
              col >= 0, col < spreadsheetMaxColumns else {
            return
        }
        var rowCells = cells[row] ?? [:]
        rowCells[col] = value
        cells[row] = rowCells
    }

    private static func buildBIFFGrid(
        cells: [Int: [Int: String]],
        merges: [SpreadsheetCellSpan]
    ) -> BIFFWorksheetData {
        var maxRow = -1
        var maxColumn = -1
        for (row, rowCells) in cells {
            if row > maxRow { maxRow = row }
            for column in rowCells.keys where column > maxColumn {
                maxColumn = column
            }
        }
        for merge in merges {
            if merge.row >= 0, merge.col >= 0 {
                maxRow = max(maxRow, min(spreadsheetMaxRows - 1, merge.row + max(1, merge.rowSpan) - 1))
                maxColumn = max(maxColumn, min(spreadsheetMaxColumns - 1, merge.col + max(1, merge.colSpan) - 1))
            }
        }
        guard maxRow >= 0, maxColumn >= 0 else {
            return BIFFWorksheetData(rows: [], merges: [])
        }

        maxRow = min(maxRow, spreadsheetMaxRows - 1)
        maxColumn = min(maxColumn, spreadsheetMaxColumns - 1)
        let cellBudget = (maxRow + 1) * (maxColumn + 1)
        guard cellBudget > 0, cellBudget <= 1_500_000 else {
            return BIFFWorksheetData(rows: [], merges: [])
        }

        var rows: [[String]] = []
        rows.reserveCapacity(maxRow + 1)
        for rowIndex in 0...maxRow {
            var row = Array(repeating: "", count: maxColumn + 1)
            if let rowCells = cells[rowIndex] {
                for (column, value) in rowCells where column >= 0 && column <= maxColumn {
                    row[column] = value
                }
            }
            rows.append(row)
        }

        let mergeBottom = merges.map { merge -> Int in
            merge.row + max(1, merge.rowSpan)
        }.max() ?? 0
        while rows.count > max(1, mergeBottom), let last = rows.last, last.allSatisfy({ $0.isEmpty }) {
            rows.removeLast()
        }

        var lastNonEmptyColumn = -1
        for row in rows {
            for (column, value) in row.enumerated() where !value.isEmpty {
                if column > lastNonEmptyColumn {
                    lastNonEmptyColumn = column
                }
            }
        }
        let mergeRight = merges.map { merge -> Int in
            merge.col + max(1, merge.colSpan)
        }.max() ?? 0
        let finalWidth = min(maxColumn + 1, max(lastNonEmptyColumn + 1, mergeRight))
        if finalWidth > 0 && finalWidth < maxColumn + 1 {
            rows = rows.map { Array($0.prefix(finalWidth)) }
        }

        let height = rows.count
        let width = rows.first?.count ?? 0
        let safeMerges: [SpreadsheetCellSpan] = merges.compactMap { merge in
            guard merge.row >= 0, merge.col >= 0,
                  merge.row < height, merge.col < width else {
                return nil
            }
            let rowSpan = min(max(1, merge.rowSpan), height - merge.row)
            let colSpan = min(max(1, merge.colSpan), width - merge.col)
            guard rowSpan > 0, colSpan > 0 else { return nil }
            return SpreadsheetCellSpan(
                row: merge.row,
                col: merge.col,
                rowSpan: rowSpan,
                colSpan: colSpan
            )
        }
        return BIFFWorksheetData(rows: rows, merges: safeMerges)
    }

    private static func decodeRK(_ rk: UInt32) -> Double {
        let isMultipliedBy100 = (rk & 0x01) != 0
        let isInteger = (rk & 0x02) != 0
        var value: Double
        if isInteger {
            let signed = Int32(bitPattern: rk) >> 2
            value = Double(signed)
        } else {
            let highBits = UInt64(rk & 0xFFFF_FFFC) << 32
            value = Double(bitPattern: highBits)
        }
        if isMultipliedBy100 {
            value /= 100.0
        }
        return value
    }

    private static func formatSpreadsheetNumber(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        if value == 0 {
            return "0"
        }
        return String(value)
    }
}

// MARK: - Shared File-Private Helpers

private let spreadsheetMaxRows = 20_000
private let spreadsheetMaxColumns = 512
private let spreadsheetMaxMergeRowSpan = 2_000
private let spreadsheetMaxMergeColumnSpan = 256

private func readUInt16LE(_ bytes: [UInt8], _ offset: Int) -> UInt16? {
    guard offset >= 0, offset + 2 <= bytes.count else { return nil }
    return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
}

private func readUInt32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
    guard offset >= 0, offset + 4 <= bytes.count else { return nil }
    return UInt32(bytes[offset])
        | (UInt32(bytes[offset + 1]) << 8)
        | (UInt32(bytes[offset + 2]) << 16)
        | (UInt32(bytes[offset + 3]) << 24)
}

private func readDoubleLE(_ bytes: [UInt8], _ offset: Int) -> Double? {
    guard offset >= 0, offset + 8 <= bytes.count else { return nil }
    var bits: UInt64 = 0
    for index in 0..<8 {
        bits |= UInt64(bytes[offset + index]) << UInt64(index * 8)
    }
    return Double(bitPattern: bits)
}

private func intFromUInt64(_ value: UInt64) -> Int? {
    guard value <= UInt64(Int.max) else { return nil }
    return Int(value)
}

private func xmlLocalName(_ name: String) -> String {
    if let separator = name.lastIndex(of: ":") {
        return String(name[name.index(after: separator)...])
    }
    return name
}

private func xmlAttribute(_ attributes: [String: String], _ localName: String) -> String? {
    if let direct = attributes[localName] {
        return direct
    }
    for (key, value) in attributes where xmlLocalName(key) == localName {
        return value
    }
    let lowered = localName.lowercased()
    for (key, value) in attributes where xmlLocalName(key).lowercased() == lowered {
        return value
    }
    return nil
}

private func parseCellReference(_ raw: String) -> (row: Int, col: Int)? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var column = 0
    var row = 0
    var sawLetter = false
    var sawDigit = false
    var readingDigits = false

    for character in trimmed {
        if character == "$" {
            continue
        }
        guard let scalar = character.unicodeScalars.first else { return nil }
        let value = scalar.value
        if value >= 65 && value <= 90 {
            if readingDigits { return nil }
            column = column * 26 + Int(value - 64)
            sawLetter = true
            if column > 1_000_000 { return nil }
        } else if value >= 97 && value <= 122 {
            if readingDigits { return nil }
            column = column * 26 + Int(value - 96)
            sawLetter = true
            if column > 1_000_000 { return nil }
        } else if value >= 48 && value <= 57 {
            readingDigits = true
            row = row * 10 + Int(value - 48)
            sawDigit = true
            if row > 10_000_000 { return nil }
        } else {
            return nil
        }
    }
    guard sawLetter, sawDigit, row >= 1, column >= 1 else { return nil }
    return (row - 1, column - 1)
}

private func parseMergeSpan(_ reference: String) -> SpreadsheetCellSpan? {
    let parts = reference.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: true).map { String($0) }
    guard let firstPart = parts.first, let start = parseCellReference(firstPart) else {
        return nil
    }
    let end = parts.count > 1 ? (parseCellReference(parts[1]) ?? start) : start
    let row = min(start.row, end.row)
    let col = min(start.col, end.col)
    guard row >= 0, col >= 0, row < spreadsheetMaxRows, col < spreadsheetMaxColumns else {
        return nil
    }
    let allowedRowSpan = min(spreadsheetMaxMergeRowSpan, spreadsheetMaxRows - row)
    let allowedColSpan = min(spreadsheetMaxMergeColumnSpan, spreadsheetMaxColumns - col)
    let rowSpan = min(abs(end.row - start.row) + 1, allowedRowSpan)
    let colSpan = min(abs(end.col - start.col) + 1, allowedColSpan)
    guard rowSpan > 0, colSpan > 0 else { return nil }
    return SpreadsheetCellSpan(row: row, col: col, rowSpan: rowSpan, colSpan: colSpan)
}

private func normalizeZipPath(_ path: String) -> String {
    var value = path.replacingOccurrences(of: "\\", with: "/")
    while value.hasPrefix("/") {
        value.removeFirst()
    }
    while value.hasPrefix("./") {
        value.removeFirst(2)
    }
    return value
}

// MARK: - HTML Helpers

private struct RawHTMLCell {
    let text: String
    let rowSpan: Int
    let colSpan: Int
}

// MARK: - ZIP Helpers

private struct ZipEntry {
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

// MARK: - XLSX Delegates

private final class XLSXSharedStringsDelegate: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var currentString = ""
    private var inSharedItem = false
    private var inText = false
    private var phoneticDepth = 0

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = xmlLocalName(elementName)
        if local == "si" {
            inSharedItem = true
            currentString = ""
            inText = false
            phoneticDepth = 0
        } else if local == "rPh" {
            phoneticDepth += 1
        } else if local == "t" && inSharedItem && phoneticDepth == 0 {
            inText = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText {
            currentString += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if inText, let string = String(data: CDATABlock, encoding: .utf8) {
            currentString += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = xmlLocalName(elementName)
        if local == "t" {
            inText = false
        } else if local == "rPh" {
            phoneticDepth = max(0, phoneticDepth - 1)
        } else if local == "si" {
            strings.append(currentString)
            currentString = ""
            inSharedItem = false
            inText = false
            phoneticDepth = 0
        }
    }
}

private final class XLSXWorksheetDelegate: NSObject, XMLParserDelegate {
    let sharedStrings: [String]
    var rows: [[String]] = []
    var merges: [SpreadsheetCellSpan] = []

    private var nextRowNumber = 1
    private var currentRowIndex = 0
    private var currentRowCells: [Int: String] = [:]
    private var currentRowMaxColumn = -1
    private var inRow = false
    private var nextColumn = 0

    private var inCell = false
    private var cellAccepted = false
    private var cellColumn = 0
    private var cellType = ""
    private var cellValue = ""
    private var inlineText = ""
    private var inValue = false
    private var inInlineString = false
    private var inInlineText = false

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = xmlLocalName(elementName)
        switch local {
        case "row":
            let rawIndex = xmlAttribute(attributeDict, "r").flatMap {
                Int($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let rowNumber = rawIndex ?? nextRowNumber
            nextRowNumber = rowNumber + 1
            currentRowIndex = rowNumber - 1
            inRow = currentRowIndex >= 0 && currentRowIndex < spreadsheetMaxRows
            currentRowCells = [:]
            currentRowMaxColumn = -1
            nextColumn = 0
            inCell = false
            cellAccepted = false
            inValue = false
            inInlineString = false
            inInlineText = false

        case "c":
            guard inRow else { return }
            let reference = xmlAttribute(attributeDict, "r")
            var column = nextColumn
            if let reference = reference, let parsed = parseCellReference(reference) {
                column = parsed.col
            }
            column = min(max(0, column), spreadsheetMaxColumns)
            cellColumn = column
            nextColumn = column + 1
            cellAccepted = column >= 0 && column < spreadsheetMaxColumns
            cellType = (xmlAttribute(attributeDict, "t") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            cellValue = ""
            inlineText = ""
            inValue = false
            inInlineString = false
            inInlineText = false
            inCell = true

        case "v":
            if inCell && !inInlineString {
                inValue = true
            }

        case "is":
            if inCell {
                inInlineString = true
                inlineText = ""
                inInlineText = false
            }

        case "t":
            if inCell && inInlineString {
                inInlineText = true
            }

        case "mergeCell":
            if let reference = xmlAttribute(attributeDict, "ref"),
               let span = parseMergeSpan(reference) {
                merges.append(span)
            }

        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue {
            cellValue += string
        }
        if inInlineText {
            inlineText += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard let string = String(data: CDATABlock, encoding: .utf8) else { return }
        if inValue {
            cellValue += string
        }
        if inInlineText {
            inlineText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = xmlLocalName(elementName)
        switch local {
        case "v":
            inValue = false
        case "t":
            inInlineText = false
        case "is":
            inInlineString = false
            inInlineText = false
        case "c":
            guard inCell else { return }
            let resolved = resolveCellValue()
            if cellAccepted {
                currentRowCells[cellColumn] = resolved
                if cellColumn > currentRowMaxColumn {
                    currentRowMaxColumn = cellColumn
                }
            }
            inCell = false
            cellAccepted = false
            inValue = false
            inInlineString = false
            inInlineText = false
            cellValue = ""
            inlineText = ""
        case "row":
            guard inRow else { return }
            flushRow()
            inRow = false
        default:
            break
        }
    }

    private func resolveCellValue() -> String {
        switch cellType {
        case "s":
            let trimmed = cellValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let index = Int(trimmed), index >= 0, index < sharedStrings.count {
                return sharedStrings[index]
            }
            return ""
        case "inlineStr":
            return inlineText.isEmpty ? cellValue : inlineText
        case "str":
            return cellValue
        case "b":
            let trimmed = cellValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "1" { return "TRUE" }
            if trimmed == "0" { return "FALSE" }
            return trimmed
        default:
            return cellValue
        }
    }

    private func flushRow() {
        guard currentRowIndex >= 0, currentRowIndex < spreadsheetMaxRows else { return }
        while rows.count <= currentRowIndex {
            rows.append([])
        }
        guard currentRowMaxColumn >= 0 else {
            rows[currentRowIndex] = []
            return
        }
        let width = min(currentRowMaxColumn + 1, spreadsheetMaxColumns)
        var row = Array(repeating: "", count: width)
        for (column, value) in currentRowCells where column >= 0 && column < width {
            row[column] = value
        }
        rows[currentRowIndex] = row
    }
}

private final class XLSXWorkbookDelegate: NSObject, XMLParserDelegate {
    var firstSheetName: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if firstSheetName == nil && xmlLocalName(elementName) == "sheet" {
            if let name = xmlAttribute(attributeDict, "name"), !name.isEmpty {
                firstSheetName = name
            }
        }
    }
}

// MARK: - SpreadsheetML Delegate

private final class SpreadsheetMLDelegate: NSObject, XMLParserDelegate {
    let fallbackName: String
    var sheetName = ""
    var rows: [[String]] = []
    var merges: [SpreadsheetCellSpan] = []

    private var worksheetCount = 0
    private var parsingWorksheet = false
    private var inTable = false
    private var hasParsedTable = false
    private var nextRowNumber = 1
    private var currentRowIndex = 0
    private var inRow = false
    private var nextColumn = 0
    private var currentRowCells: [Int: String] = [:]
    private var currentRowMaxColumn = -1

    private var inCell = false
    private var inData = false
    private var cellText = ""
    private var cellColumn = 0
    private var cellMergeAcross = 0
    private var cellMergeDown = 0

    init(fallbackName: String) {
        self.fallbackName = fallbackName
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = xmlLocalName(elementName)
        switch local {
        case "Worksheet":
            if worksheetCount == 0 {
                parsingWorksheet = true
                if let rawName = xmlAttribute(attributeDict, "Name") {
                    let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        sheetName = trimmed
                    }
                }
            } else {
                parsingWorksheet = false
            }
            worksheetCount += 1

        case "Table":
            if parsingWorksheet && worksheetCount == 1 && !hasParsedTable && !inTable {
                inTable = true
                nextRowNumber = 1
            }

        case "Row":
            guard parsingWorksheet, worksheetCount == 1, inTable else { return }
            let rawIndex = xmlAttribute(attributeDict, "Index").flatMap {
                Int($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let rowNumber = max(1, rawIndex ?? nextRowNumber)
            currentRowIndex = rowNumber - 1
            nextRowNumber = rowNumber + 1
            inRow = currentRowIndex >= 0 && currentRowIndex < spreadsheetMaxRows
            currentRowCells = [:]
            currentRowMaxColumn = -1
            nextColumn = 0
            inCell = false
            inData = false
            cellText = ""

        case "Cell":
            guard inRow else { return }
            let rawIndex = xmlAttribute(attributeDict, "Index").flatMap {
                Int($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let rawColumn = max(1, rawIndex ?? (nextColumn + 1)) - 1
            cellColumn = min(max(0, rawColumn), spreadsheetMaxColumns)
            let mergeAcrossValue = Int((xmlAttribute(attributeDict, "MergeAcross") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let mergeDownValue = Int((xmlAttribute(attributeDict, "MergeDown") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            cellMergeAcross = min(max(0, mergeAcrossValue), spreadsheetMaxMergeColumnSpan - 1)
            cellMergeDown = min(max(0, mergeDownValue), spreadsheetMaxMergeRowSpan - 1)
            cellText = ""
            inCell = true
            inData = false
            nextColumn = cellColumn + cellMergeAcross + 1

        case "Data":
            if inCell {
                inData = true
            }

        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inCell && inData {
            cellText += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if inCell && inData, let string = String(data: CDATABlock, encoding: .utf8) {
            cellText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = xmlLocalName(elementName)
        switch local {
        case "Data":
            inData = false

        case "Cell":
            guard inCell else { return }
            let text = cellText.trimmingCharacters(in: .whitespacesAndNewlines)
            if cellColumn >= 0 && cellColumn < spreadsheetMaxColumns {
                currentRowCells[cellColumn] = text
                currentRowMaxColumn = max(currentRowMaxColumn, cellColumn + cellMergeAcross)
                if cellMergeAcross > 0 || cellMergeDown > 0 {
                    let span = SpreadsheetCellSpan(
                        row: currentRowIndex,
                        col: cellColumn,
                        rowSpan: cellMergeDown + 1,
                        colSpan: cellMergeAcross + 1
                    )
                    merges.append(span)
                }
            }
            inCell = false
            inData = false
            cellText = ""

        case "Row":
            guard inRow else { return }
            flushRow()
            inRow = false
            nextColumn = 0

        case "Table":
            if inTable {
                inTable = false
                hasParsedTable = true
            }

        case "Worksheet":
            parsingWorksheet = false

        default:
            break
        }
    }

    private func flushRow() {
        guard currentRowIndex >= 0, currentRowIndex < spreadsheetMaxRows else { return }
        while rows.count <= currentRowIndex {
            rows.append([])
        }
        guard currentRowMaxColumn >= 0 else {
            rows[currentRowIndex] = []
            return
        }
        let width = min(currentRowMaxColumn + 1, spreadsheetMaxColumns)
        var row = Array(repeating: "", count: width)
        for (column, value) in currentRowCells where column >= 0 && column < width {
            row[column] = value
        }
        rows[currentRowIndex] = row
    }
}

// MARK: - BIFF8 Helpers

private struct BIFFRecord {
    let opcode: UInt16
    let offset: Int
    let length: Int
}

private struct BIFFWorksheetData {
    let rows: [[String]]
    let merges: [SpreadsheetCellSpan]
}

private struct CFBFDirectoryEntry {
    let name: String
    let objectType: UInt8
    let startSector: UInt32
    let streamSize: UInt64
}

private let cfbEndOfChain: UInt32 = 0xFFFF_FFFE
private let cfbFreeSector: UInt32 = 0xFFFF_FFFF

private func isSpecialCFBFSector(_ sector: UInt32) -> Bool {
    sector >= 0xFFFF_FFFA
}

private struct CFBFContainer {
    let bytes: [UInt8]
    let sectorSize: Int
    let miniSectorSize: Int
    let miniStreamCutoff: Int
    let majorVersion: UInt16
    let fat: [UInt32]
    let miniFAT: [UInt32]
    let miniStream: [UInt8]
    let entries: [CFBFDirectoryEntry]

    init(bytes: [UInt8]) throws {
        guard bytes.count >= 512 else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 文件头不完整")
        }
        guard bytes[0] == 0xD0, bytes[1] == 0xCF, bytes[2] == 0x11, bytes[3] == 0xE0,
              bytes[4] == 0xA1, bytes[5] == 0xB1, bytes[6] == 0x1A, bytes[7] == 0xE1 else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 文件签名无效")
        }
        guard let majorVersion = readUInt16LE(bytes, 26),
              let sectorShiftRaw = readUInt16LE(bytes, 30),
              let miniSectorShiftRaw = readUInt16LE(bytes, 32),
              let fatSectorCountRaw = readUInt32LE(bytes, 44),
              let firstDirectorySector = readUInt32LE(bytes, 48),
              let miniCutoffRaw = readUInt32LE(bytes, 56),
              let firstMiniFATSector = readUInt32LE(bytes, 60),
              let miniFATSectorCount = readUInt32LE(bytes, 64),
              let firstDIFATSector = readUInt32LE(bytes, 68),
              let difatSectorCount = readUInt32LE(bytes, 72) else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 文件头字段不完整")
        }

        let sectorShift = Int(sectorShiftRaw)
        let miniSectorShift = Int(miniSectorShiftRaw)
        guard sectorShift == 9 || sectorShift == 12,
              miniSectorShift >= 1, miniSectorShift <= sectorShift else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 扇区大小参数无效")
        }

        let sectorSizeValue = 1 << sectorShift
        let miniSectorSizeValue = 1 << miniSectorShift
        let cutoffValue = max(1, Int(miniCutoffRaw))

        func rawSector(_ sid: UInt32) -> [UInt8]? {
            if isSpecialCFBFSector(sid) {
                return nil
            }
            let start = (Int(sid) + 1) * sectorSizeValue
            let end = start + sectorSizeValue
            guard start >= 0, end <= bytes.count, start <= end else {
                return nil
            }
            return Array(bytes[start..<end])
        }

        func chainBytes(start: UInt32, table: [UInt32], limit: Int) -> [UInt8]? {
            if isSpecialCFBFSector(start) {
                return []
            }
            var result: [UInt8] = []
            var sid = start
            var visited = Set<UInt32>()
            while !isSpecialCFBFSector(sid) {
                if visited.contains(sid) {
                    return nil
                }
                visited.insert(sid)
                guard let sector = rawSector(sid) else {
                    return nil
                }
                result.append(contentsOf: sector)
                if result.count > limit {
                    return nil
                }
                guard Int(sid) < table.count else {
                    return nil
                }
                let next = table[Int(sid)]
                if next == cfbEndOfChain || next == cfbFreeSector {
                    break
                }
                sid = next
            }
            return result
        }

        // Collect FAT sector locations from the 109 header DIFAT slots and DIFAT chain.
        let declaredFATSectors = Int(min(fatSectorCountRaw, 1_000_000))
        var fatSectorIDs: [UInt32] = []
        for slot in 0..<109 {
            if fatSectorIDs.count >= declaredFATSectors {
                break
            }
            guard let sid = readUInt32LE(bytes, 76 + slot * 4) else { break }
            if sid == cfbFreeSector || sid == cfbEndOfChain {
                break
            }
            fatSectorIDs.append(sid)
        }

        var difatSID = firstDIFATSector
        var visitedDIFAT = Set<UInt32>()
        let maximumDIFATSteps = min(Int(min(difatSectorCount, 100_000)), 100_000)
        var difatStep = 0
        while difatStep < maximumDIFATSteps, !isSpecialCFBFSector(difatSID), difatSID != cfbEndOfChain {
            if visitedDIFAT.contains(difatSID) {
                break
            }
            visitedDIFAT.insert(difatSID)
            difatStep += 1
            guard let difatBytes = rawSector(difatSID) else {
                break
            }
            let slotsPerSector = sectorSizeValue / 4
            guard slotsPerSector > 1 else { break }
            for slot in 0..<(slotsPerSector - 1) {
                if fatSectorIDs.count >= declaredFATSectors {
                    break
                }
                guard let sid = readUInt32LE(difatBytes, slot * 4) else { break }
                if sid == cfbFreeSector || sid == cfbEndOfChain {
                    continue
                }
                fatSectorIDs.append(sid)
            }
            guard let nextDIFAT = readUInt32LE(difatBytes, (slotsPerSector - 1) * 4) else {
                break
            }
            difatSID = nextDIFAT
        }

        guard !fatSectorIDs.isEmpty else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 FAT 为空")
        }

        var fatTable: [UInt32] = []
        fatTable.reserveCapacity(fatSectorIDs.count * (sectorSizeValue / 4))
        for sid in fatSectorIDs {
            guard let sector = rawSector(sid) else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 FAT 扇区越界")
            }
            let entryCount = sectorSizeValue / 4
            for entry in 0..<entryCount {
                guard let value = readUInt32LE(sector, entry * 4) else {
                    throw SpreadsheetReaderError.corruptedFile("OLE2 FAT 表项截断")
                }
                fatTable.append(value)
            }
        }

        guard let directoryStream = chainBytes(
            start: firstDirectorySector,
            table: fatTable,
            limit: 64 * 1024 * 1024
        ), !directoryStream.isEmpty else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 目录流损坏")
        }

        var parsedEntries: [CFBFDirectoryEntry] = []
        var entryOffset = 0
        while entryOffset + 128 <= directoryStream.count {
            let entryBytes = Array(directoryStream[entryOffset..<(entryOffset + 128)])
            entryOffset += 128
            let objectType = entryBytes[66]
            if objectType == 0 {
                continue
            }
            let rawNameLength = Int(readUInt16LE(entryBytes, 64) ?? 0)
            let clampedNameLength = min(64, max(0, rawNameLength))
            var nameBytes: [UInt8] = []
            if clampedNameLength >= 2 {
                var usableLength = clampedNameLength
                if usableLength % 2 == 1 {
                    usableLength -= 1
                }
                if usableLength >= 2 {
                    nameBytes = Array(entryBytes[0..<(usableLength - 2)])
                }
            }
            let name = String(bytes: nameBytes, encoding: .utf16LittleEndian) ?? ""
            let startSector = readUInt32LE(entryBytes, 116) ?? 0
            let sizeLow = UInt64(readUInt32LE(entryBytes, 120) ?? 0)
            let sizeHigh = UInt64(readUInt32LE(entryBytes, 124) ?? 0)
            let streamSize: UInt64
            if majorVersion == 3 {
                streamSize = sizeLow
            } else {
                streamSize = (sizeHigh << 32) | sizeLow
            }
            parsedEntries.append(
                CFBFDirectoryEntry(
                    name: name,
                    objectType: objectType,
                    startSector: startSector,
                    streamSize: streamSize
                )
            )
        }

        guard let rootEntry = parsedEntries.first(where: { $0.objectType == 5 }) else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 缺少根目录项")
        }

        var miniFATTable: [UInt32] = []
        if miniFATSectorCount > 0, !isSpecialCFBFSector(firstMiniFATSector), firstMiniFATSector != cfbEndOfChain {
            guard let miniFATBytes = chainBytes(
                start: firstMiniFATSector,
                table: fatTable,
                limit: 64 * 1024 * 1024
            ) else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 MiniFAT 损坏")
            }
            let entryCount = miniFATBytes.count / 4
            for entry in 0..<entryCount {
                if let value = readUInt32LE(miniFATBytes, entry * 4) {
                    miniFATTable.append(value)
                }
            }
        }

        var miniStreamBytes: [UInt8] = []
        if rootEntry.streamSize > 0, !isSpecialCFBFSector(rootEntry.startSector) {
            guard let rawMiniStream = chainBytes(
                start: rootEntry.startSector,
                table: fatTable,
                limit: 64 * 1024 * 1024
            ) else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 迷你流损坏")
            }
            guard let rootSize = intFromUInt64(rootEntry.streamSize) else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 迷你流大小无效")
            }
            if rootSize >= 0 && rootSize <= rawMiniStream.count {
                miniStreamBytes = Array(rawMiniStream.prefix(rootSize))
            } else {
                miniStreamBytes = rawMiniStream
            }
        }

        self.bytes = bytes
        self.sectorSize = sectorSizeValue
        self.miniSectorSize = miniSectorSizeValue
        self.miniStreamCutoff = cutoffValue
        self.majorVersion = majorVersion
        self.fat = fatTable
        self.miniFAT = miniFATTable
        self.miniStream = miniStreamBytes
        self.entries = parsedEntries
    }

    func firstStream(named names: [String]) -> CFBFDirectoryEntry? {
        for target in names {
            let loweredTarget = target.lowercased()
            if let match = entries.first(where: {
                $0.objectType == 2 && $0.name.lowercased() == loweredTarget
            }) {
                return match
            }
        }
        return nil
    }

    func readStream(entry: CFBFDirectoryEntry) throws -> [UInt8] {
        guard let size = intFromUInt64(entry.streamSize) else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 流大小无效")
        }
        if size <= 0 {
            return []
        }
        if entry.streamSize < UInt64(miniStreamCutoff) {
            if let mini = try? readMiniStream(start: entry.startSector, size: size) {
                return mini
            }
        }
        return try readRegularStream(start: entry.startSector, size: size)
    }

    private func sectorBytes(_ sid: UInt32) -> [UInt8]? {
        if isSpecialCFBFSector(sid) {
            return nil
        }
        let start = (Int(sid) + 1) * sectorSize
        let end = start + sectorSize
        guard start >= 0, end <= bytes.count, start <= end else {
            return nil
        }
        return Array(bytes[start..<end])
    }

    private func readRegularStream(start: UInt32, size: Int) throws -> [UInt8] {
        guard !isSpecialCFBFSector(start) else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 流起始扇区无效")
        }
        var result: [UInt8] = []
        result.reserveCapacity(min(size, 16 * 1024 * 1024))
        var sid = start
        var visited = Set<UInt32>()
        let maximumSize = 64 * 1024 * 1024

        while !isSpecialCFBFSector(sid) && result.count < size {
            if visited.contains(sid) {
                throw SpreadsheetReaderError.corruptedFile("OLE2 扇区链存在循环")
            }
            visited.insert(sid)
            guard let sector = sectorBytes(sid) else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 流扇区越界")
            }
            result.append(contentsOf: sector)
            if result.count > maximumSize {
                throw SpreadsheetReaderError.corruptedFile("OLE2 数据流过大")
            }
            guard Int(sid) < fat.count else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 FAT 索引越界")
            }
            let next = fat[Int(sid)]
            if isSpecialCFBFSector(next) {
                break
            }
            sid = next
        }

        if result.count > size {
            result.removeLast(result.count - size)
        }
        guard !result.isEmpty else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 数据流为空")
        }
        return result
    }

    private func readMiniStream(start: UInt32, size: Int) throws -> [UInt8] {
        guard !isSpecialCFBFSector(start), miniSectorSize > 0 else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 迷你流起始扇区无效")
        }
        var result: [UInt8] = []
        result.reserveCapacity(min(size, 16 * 1024 * 1024))
        var sid = start
        var visited = Set<UInt32>()
        let maximumSize = 32 * 1024 * 1024

        while !isSpecialCFBFSector(sid) && result.count < size {
            if visited.contains(sid) {
                throw SpreadsheetReaderError.corruptedFile("OLE2 迷你扇区链存在循环")
            }
            visited.insert(sid)
            let offset = Int(sid) * miniSectorSize
            let end = offset + miniSectorSize
            guard offset >= 0, end <= miniStream.count, offset <= end else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 迷你扇区越界")
            }
            result.append(contentsOf: miniStream[offset..<end])
            if result.count > maximumSize {
                throw SpreadsheetReaderError.corruptedFile("OLE2 迷你流过大")
            }
            guard Int(sid) < miniFAT.count else {
                throw SpreadsheetReaderError.corruptedFile("OLE2 MiniFAT 索引越界")
            }
            let next = miniFAT[Int(sid)]
            if isSpecialCFBFSector(next) {
                break
            }
            sid = next
        }

        if result.count > size {
            result.removeLast(result.count - size)
        }
        guard !result.isEmpty else {
            throw SpreadsheetReaderError.corruptedFile("OLE2 迷你流为空")
        }
        return result
    }
}

private struct SSTCursor {
    let segments: [[UInt8]]
    var segmentIndex = 0
    var offset = 0

    init(segments: [[UInt8]]) {
        self.segments = segments
    }

    var hasMore: Bool {
        var index = segmentIndex
        var currentOffset = offset
        while index < segments.count {
            if currentOffset < segments[index].count {
                return true
            }
            index += 1
            currentOffset = 0
        }
        return false
    }

    private mutating func advanceToData() -> Bool {
        while segmentIndex < segments.count && offset >= segments[segmentIndex].count {
            segmentIndex += 1
            offset = 0
        }
        return segmentIndex < segments.count
    }

    mutating func readUInt8() -> UInt8? {
        guard advanceToData() else { return nil }
        let value = segments[segmentIndex][offset]
        offset += 1
        return value
    }

    mutating func readUInt16() -> UInt16? {
        guard let first = readUInt8(), let second = readUInt8() else { return nil }
        return UInt16(first) | (UInt16(second) << 8)
    }

    mutating func readUInt32() -> UInt32? {
        guard let first = readUInt8(),
              let second = readUInt8(),
              let third = readUInt8(),
              let fourth = readUInt8() else {
            return nil
        }
        return UInt32(first)
            | (UInt32(second) << 8)
            | (UInt32(third) << 16)
            | (UInt32(fourth) << 24)
    }

    mutating func skipRaw(_ count: Int) {
        var remaining = max(0, count)
        while remaining > 0 {
            guard advanceToData() else { break }
            let available = segments[segmentIndex].count - offset
            let take = min(remaining, available)
            offset += take
            remaining -= take
        }
    }

    mutating func readString(charCount: Int, highByte: Bool) -> String {
        guard charCount > 0 else { return "" }
        var remaining = charCount
        var isHigh = highByte
        var result = ""
        var iterations = 0
        let maximumIterations = charCount * 2 + segments.count + 16

        while remaining > 0 && iterations < maximumIterations {
            iterations += 1
            guard segmentIndex < segments.count else { break }

            if offset >= segments[segmentIndex].count {
                segmentIndex += 1
                offset = 0
                while segmentIndex < segments.count && segments[segmentIndex].isEmpty {
                    segmentIndex += 1
                    offset = 0
                }
                guard segmentIndex < segments.count else { break }
                // A CONTINUE record that continues string characters starts with a fresh option byte.
                let option = segments[segmentIndex][0]
                offset = 1
                isHigh = (option & 0x01) != 0
                continue
            }

            let segment = segments[segmentIndex]
            if isHigh {
                let availableCharacters = (segment.count - offset) / 2
                if availableCharacters <= 0 {
                    let byte = segment[offset]
                    offset += 1
                    if let scalar = UnicodeScalar(UInt32(byte)) {
                        result += String(scalar)
                    }
                    remaining -= 1
                    continue
                }
                let take = min(remaining, availableCharacters)
                let byteEnd = offset + take * 2
                let slice = Array(segment[offset..<byteEnd])
                result += String(data: Data(slice), encoding: .utf16LittleEndian) ?? ""
                offset = byteEnd
                remaining -= take
            } else {
                let availableCharacters = segment.count - offset
                let take = min(remaining, availableCharacters)
                let byteEnd = offset + take
                let slice = Array(segment[offset..<byteEnd])
                result += String(data: Data(slice), encoding: .isoLatin1) ?? ""
                offset = byteEnd
                remaining -= take
            }
        }
        return result
    }
}
