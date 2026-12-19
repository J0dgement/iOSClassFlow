import SwiftUI

struct AllCoursesView: View {
    let onRequestImport: () -> Void
    @EnvironmentObject var store: ScheduleStore

    @State private var searchText = ""
    @State private var groupMode: GroupMode = .byCourse
    @State private var editingCourse: Course?
    @State private var isAddingCourse = false

    enum GroupMode: String, CaseIterable, Identifiable {
        case byCourse = "按课程"
        case byDay = "按星期"

        var id: String { rawValue }
    }

    private var filteredCourses: [Course] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return store.courses }
        return store.courses.filter { course in
            course.name.lowercased().contains(keyword)
                || course.teacher.lowercased().contains(keyword)
                || course.location.lowercased().contains(keyword)
                || course.note.lowercased().contains(keyword)
        }
    }

    private var uniqueCourseCount: Int {
        Set(filteredCourses.map { $0.name }).count
    }

    private var scheduleCount: Int {
        filteredCourses.count
    }

    private var sectionGroups: [(title: String, courses: [Course])] {
        switch groupMode {
        case .byCourse:
            let sorted = filteredCourses.sorted {
                if $0.name != $1.name { return $0.name < $1.name }
                if $0.dayOfWeek != $1.dayOfWeek { return $0.dayOfWeek < $1.dayOfWeek }
                return $0.startSection < $1.startSection
            }
            return sorted.isEmpty ? [] : [("全部课程", sorted)]

        case .byDay:
            let dayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
            return (1...7).compactMap { day in
                let dayCourses = filteredCourses
                    .filter { $0.dayOfWeek == day }
                    .sorted { $0.startSection < $1.startSection }
                guard !dayCourses.isEmpty else { return nil }
                return (dayNames[day - 1], dayCourses)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    summaryCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
                        .listRowBackground(Color.clear)
                }

                Picker("分组方式", selection: $groupMode) {
                    ForEach(GroupMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)

                if filteredCourses.isEmpty {
                    emptyState
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(sectionGroups, id: \.title) { group in
                        Section {
                            ForEach(group.courses) { course in
                                courseRow(course)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        TactileHaptic.selection()
                                        editingCourse = course
                                    }
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button(role: .destructive) {
                                            withAnimation(AppleMotion.standard) {
                                                store.deleteCourse(course)
                                            }
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                            }
                        } header: {
                            if groupMode == .byDay {
                                Text(group.title)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .background(Color(.systemGroupedBackground))
            .searchable(text: $searchText, prompt: "搜索课程、教师、教室")
            .navigationTitle("全部课程")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        TactileHaptic.lightImpact()
                        isAddingCourse = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加课程")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        TactileHaptic.lightImpact()
                        onRequestImport()
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel("导入课表")
                }
            }
            .sheet(item: $editingCourse) { course in
                CourseEditorSheet(
                    editingCourse: course,
                    defaultDay: course.dayOfWeek,
                    defaultStartSection: course.startSection
                )
                .environmentObject(store)
            }
            .sheet(isPresented: $isAddingCourse) {
                CourseEditorSheet(
                    editingCourse: nil,
                    defaultDay: 1,
                    defaultStartSection: 1
                )
                .environmentObject(store)
            }
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "books.vertical.fill")
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("共 \(uniqueCourseCount) 门课程 · \(scheduleCount) 条排课")
                    .font(.subheadline.weight(.semibold))
                Text(store.settings.semesterName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical")
                .font(.system(size: 40))
                .foregroundStyle(Color.accentColor)
            Text(searchText.isEmpty ? "还没有课程" : "没有匹配的课程")
                .font(.headline)
            Text(searchText.isEmpty ? "点击右上角 + 添加课程，或导入课表文件。" : "试试更换关键词。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 20)
    }

    private func courseRow(_ course: Course) -> some View {
        let palette = CourseColorPalette.palette(for: course.colorIndex)

        return HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(palette.accent)
                .frame(width: 12, height: 12)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 5) {
                Text(course.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(course.dayName)
                    Text(course.sectionRangeDescription)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.accent)

                Text(course.weeksDescription)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(palette.background, in: Capsule())
                    .foregroundStyle(palette.accent)

                HStack(spacing: 10) {
                    if !course.location.isEmpty {
                        Label(course.location, systemImage: "mappin.and.ellipse")
                    }
                    if !course.teacher.isEmpty {
                        Label(course.teacher, systemImage: "person")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(.vertical, 4)
    }
}
