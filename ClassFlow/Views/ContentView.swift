import SwiftUI
import UniformTypeIdentifiers

private struct IdentifiableImportResult: Identifiable {
    let id = UUID()
    let result: ScheduleImportResult
}

struct ContentView: View {
    @EnvironmentObject var store: ScheduleStore
    @Binding var incomingFileURL: URL?

    @State private var isShowingImporter = false
    @State private var pendingImport: IdentifiableImportResult?
    @State private var importErrorMessage: String?

    private static var allowedImportTypes: [UTType] {
        var types: [UTType] = [.commaSeparatedText, .data]
        if let xls = UTType(filenameExtension: "xls") { types.insert(xls, at: 0) }
        if let xlsx = UTType(filenameExtension: "xlsx") { types.insert(xlsx, at: 1) }
        return types
    }

    var body: some View {
        TabView {
            Tab("课表", systemImage: "calendar") {
                WeekScheduleView(onRequestImport: { isShowingImporter = true })
            }
            Tab("今日", systemImage: "sun.max") {
                TodayScheduleView(onRequestImport: { isShowingImporter = true })
            }
            Tab("全部", systemImage: "books.vertical") {
                AllCoursesView(onRequestImport: { isShowingImporter = true })
            }
            Tab("设置", systemImage: "gearshape") {
                SettingsView(onRequestImport: { isShowingImporter = true })
            }
        }
        .fileImporter(
            isPresented: $isShowingImporter,
            allowedContentTypes: Self.allowedImportTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    handleImport(url: url)
                }
            case .failure(let error):
                importErrorMessage = error.localizedDescription
            }
        }
        .onChange(of: incomingFileURL) { _, newURL in
            guard let url = newURL else { return }
            handleImport(url: url)
            incomingFileURL = nil
        }
        .sheet(item: $pendingImport) { item in
            ImportPreviewSheet(importResult: item.result)
                .environmentObject(store)
        }
        .alert("导入失败", isPresented: Binding(
            get: { importErrorMessage != nil },
            set: { if !$0 { importErrorMessage = nil } }
        )) {
            Button("好的", role: .cancel) { importErrorMessage = nil }
        } message: {
            Text(importErrorMessage ?? "无法解析该文件，请确认文件为 .xls / .xlsx / .csv 课表。")
        }
    }

    private func handleImport(url: URL) {
        do {
            let parsed = try store.parseImportFile(at: url)
            if parsed.courses.isEmpty {
                importErrorMessage = "未在文件中识别到课程数据（识别格式：\(parsed.detectedFormat.rawValue)）。请检查表格是否包含星期或课程名称列。"
            } else {
                pendingImport = IdentifiableImportResult(result: parsed)
                TactileHaptic.lightImpact()
            }
        } catch {
            importErrorMessage = error.localizedDescription
        }
    }
}
