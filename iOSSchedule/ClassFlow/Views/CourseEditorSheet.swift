import SwiftUI

struct CourseEditorSheet: View {
    let editingCourse: Course?
    let defaultDay: Int
    let defaultStartSection: Int

    @EnvironmentObject var store: ScheduleStore
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var location: String = ""
    @State private var teacher: String = ""
    @State private var dayOfWeek: Int = 1
    @State private var startSection: Int = 1
    @State private var endSection: Int = 2
    @State private var selectedWeeks: Set<Int> = Set(1...16)
    @State private var colorIndex: Int = 0
    @State private var note: String = ""
    @State private var showDeleteConfirm = false

    private let dayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private var maxSections: Int {
        max(1, store.settings.totalSections)
    }

    private var maxWeeks: Int {
        max(1, store.settings.totalWeeks)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !selectedWeeks.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("课程名称（必填）", text: $name)
                    TextField("上课地点 / 教室", text: $location)
                    TextField("任课教师", text: $teacher)
                }

                Section("上课时间") {
                    Picker("星期", selection: $dayOfWeek) {
                        ForEach(1...7, id: \.self) { day in
                            Text(dayNames[day - 1]).tag(day)
                        }
                    }

                    Picker("开始节次", selection: $startSection) {
                        ForEach(1...maxSections, id: \.self) { sec in
                            Text("第 \(sec) 节").tag(sec)
                        }
                    }
                    .onChange(of: startSection) { _, newVal in
                        if endSection < newVal {
                            endSection = newVal
                        }
                    }

                    Picker("结束节次", selection: $endSection) {
                        ForEach(startSection...maxSections, id: \.self) { sec in
                            Text("第 \(sec) 节").tag(sec)
                        }
                    }
                }

                Section {
                    HStack(spacing: 8) {
                        quickWeekButton("全选") { selectedWeeks = Set(1...maxWeeks) }
                        quickWeekButton("单周") { selectedWeeks = Set(stride(from: 1, through: maxWeeks, by: 2)) }
                        quickWeekButton("双周") { selectedWeeks = Set(stride(from: 2, through: maxWeeks, by: 2)) }
                        quickWeekButton("清空") { selectedWeeks = [] }
                    }
                    .padding(.vertical, 2)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                        ForEach(1...maxWeeks, id: \.self) { week in
                            let selected = selectedWeeks.contains(week)
                            Button {
                                TactileHaptic.selection()
                                if selected {
                                    selectedWeeks.remove(week)
                                } else {
                                    selectedWeeks.insert(week)
                                }
                            } label: {
                                Text("\(week)")
                                    .font(.subheadline.weight(selected ? .bold : .regular))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selected ? Color.accentColor : Color(.tertiarySystemGroupedBackground))
                                    )
                                    .foregroundStyle(selected ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("上课周次（已选 \(selectedWeeks.count) 周）")
                }

                Section("卡片颜色") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
                        ForEach(0..<CourseColorPalette.colors.count, id: \.self) { idx in
                            let palette = CourseColorPalette.palette(for: idx)
                            Button {
                                TactileHaptic.selection()
                                colorIndex = idx
                            } label: {
                                Circle()
                                    .fill(palette.accent)
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        if colorIndex == idx {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("备注") {
                    TextField("课程备注（可选）", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                }

                if editingCourse != nil {
                    Section {
                        Button("删除这门课程", role: .destructive) {
                            showDeleteConfirm = true
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .navigationTitle(editingCourse == nil ? "添加课程" : "编辑课程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveCourse()
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .alert("确认删除课程？", isPresented: $showDeleteConfirm) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    if let course = editingCourse {
                        store.deleteCourse(course)
                    }
                    dismiss()
                }
            }
            .onAppear {
                loadInitialState()
            }
        }
    }

    private func quickWeekButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            TactileHaptic.selection()
            action()
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
                .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
    }

    private func loadInitialState() {
        if let course = editingCourse {
            name = course.name
            location = course.location
            teacher = course.teacher
            dayOfWeek = min(max(1, course.dayOfWeek), 7)
            startSection = min(max(1, course.startSection), maxSections)
            endSection = min(max(startSection, course.endSection), maxSections)
            selectedWeeks = Set(course.weeks)
            colorIndex = course.colorIndex
            note = course.note
        } else {
            dayOfWeek = min(max(1, defaultDay), 7)
            startSection = min(max(1, defaultStartSection), maxSections)
            endSection = min(startSection + 1, maxSections)
            selectedWeeks = Set(1...min(16, maxWeeks))
            colorIndex = Int.random(in: 0..<CourseColorPalette.colors.count)
        }
    }

    private func saveCourse() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let sortedWeeks = selectedWeeks.sorted()
        let course = Course(
            id: editingCourse?.id ?? UUID(),
            name: trimmedName,
            teacher: teacher.trimmingCharacters(in: .whitespacesAndNewlines),
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            dayOfWeek: dayOfWeek,
            startSection: startSection,
            endSection: max(startSection, endSection),
            weeks: sortedWeeks,
            colorIndex: colorIndex,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        if editingCourse != nil {
            store.updateCourse(course)
        } else {
            store.addCourse(course)
        }
        TactileHaptic.lightImpact()
    }
}
