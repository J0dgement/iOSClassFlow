import SwiftUI

struct ImportPreviewSheet: View {
    let importResult: ScheduleImportResult
    @EnvironmentObject var store: ScheduleStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedIDs: Set<UUID> = []
    @State private var syncDetectedSemester = true

    private var hasDetectedSemesterMeta: Bool {
        importResult.detectedSemesterStartDate != nil
            || importResult.detectedTotalWeeks != nil
            || importResult.detectedSemesterName != nil
    }

    private var detectedSemesterSummary: String {
        var parts: [String] = []
        if let date = importResult.detectedSemesterStartDate {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            parts.append("开学 \(f.string(from: date))")
        }
        if let weeks = importResult.detectedTotalWeeks {
            parts.append("共 \(weeks) 周")
        }
        return parts.joined(separator: " · ")
    }

    private var selectedCourses: [Course] {
        importResult.courses.filter { selectedIDs.contains($0.id) }
    }

    private var allSelected: Bool {
        selectedIDs.count == importResult.courses.count && !importResult.courses.isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    Section {
                        HStack {
                            Label("识别格式", systemImage: "doc.text")
                            Spacer()
                            Text(importResult.detectedFormat.rawValue)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Label("解析模式", systemImage: "tablecells")
                            Spacer()
                            Text(importResult.parseMode)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Label("识别课程", systemImage: "checkmark.circle")
                            Spacer()
                            Text("已选 \(selectedIDs.count) / \(importResult.courses.count) 条")
                                .foregroundStyle(Color.accentColor)
                                .fontWeight(.semibold)
                        }
                        if hasDetectedSemesterMeta {
                            Toggle(isOn: $syncDetectedSemester) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("自动同步开学日期与周数")
                                    if !detectedSemesterSummary.isEmpty {
                                        Text(detectedSemesterSummary)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    if !importResult.warnings.isEmpty {
                        Section("解析提示") {
                            ForEach(importResult.warnings.indices, id: \.self) { idx in
                                Text(importResult.warnings[idx])
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }

                    Section {
                        ForEach(importResult.courses) { course in
                            let isSelected = selectedIDs.contains(course.id)
                            let palette = CourseColorPalette.palette(for: course.colorIndex)

                            Button {
                                TactileHaptic.selection()
                                if isSelected {
                                    selectedIDs.remove(course.id)
                                } else {
                                    selectedIDs.insert(course.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(course.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)

                                        HStack(spacing: 8) {
                                            Text("\(course.dayName) \(course.sectionRangeDescription)")
                                                .font(.caption)
                                                .foregroundStyle(palette.accent)
                                            Text(course.weeksDescription)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }

                                        if !course.location.isEmpty || !course.teacher.isEmpty {
                                            Text([course.location, course.teacher].filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text("课程预览")
                            Spacer()
                            Button(allSelected ? "取消全选" : "全选") {
                                if allSelected {
                                    selectedIDs.removeAll()
                                } else {
                                    selectedIDs = Set(importResult.courses.map(\.id))
                                }
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }

                // Bottom action bar
                HStack(spacing: 12) {
                    Button {
                        TactileHaptic.lightImpact()
                        applyDetectedSemesterIfNeeded()
                        store.merge(with: selectedCourses)
                        dismiss()
                    } label: {
                        Text("合并导入")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .nativeLiquidGlass(in: Capsule())
                    }
                    .buttonStyle(TactilePressButtonStyle())
                    .disabled(selectedCourses.isEmpty)

                    Button {
                        TactileHaptic.lightImpact()
                        applyDetectedSemesterIfNeeded()
                        store.replaceAll(with: selectedCourses)
                        dismiss()
                    } label: {
                        Text("替换当前课表")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(TactilePressButtonStyle())
                    .disabled(selectedCourses.isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial)
            }
            .navigationTitle("导入预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                selectedIDs = Set(importResult.courses.map(\.id))
            }
        }
    }

    private func applyDetectedSemesterIfNeeded() {
        guard syncDetectedSemester, hasDetectedSemesterMeta else { return }
        var updated = store.settings
        if let start = importResult.detectedSemesterStartDate {
            updated.semesterStartDate = ScheduleSettings.mondayOfWeek(containing: start)
        }
        if let totalWeeks = importResult.detectedTotalWeeks {
            updated.totalWeeks = max(updated.totalWeeks, min(30, totalWeeks))
        }
        if let name = importResult.detectedSemesterName, !name.isEmpty {
            updated.semesterName = name
        }
        store.updateSettings(updated)
        store.jumpToCurrentWeek()
    }
}
