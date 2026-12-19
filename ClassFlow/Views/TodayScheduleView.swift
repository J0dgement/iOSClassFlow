import SwiftUI

struct TodayScheduleView: View {
    let onRequestImport: () -> Void
    @EnvironmentObject var store: ScheduleStore

    @State private var selectedDate: Date = Date()
    @State private var editingCourse: Course?

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        return cal
    }

    private var dayOfWeek: Int {
        let weekday = calendar.component(.weekday, from: selectedDate)
        return ((weekday + 5) % 7) + 1
    }

    private var weekNumber: Int {
        store.settings.currentWeek(for: selectedDate)
    }

    private var dayCourses: [Course] {
        store.courses(forDay: dayOfWeek, week: weekNumber, includeInactive: false)
    }

    private var isToday: Bool {
        calendar.isDateInToday(selectedDate)
    }

    private var formattedDateTitle: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: selectedDate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    dateControlCard

                    if dayCourses.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "sun.max.fill")
                                .font(.system(size: 44))
                                .foregroundStyle(.orange.gradient)
                            Text("今天没有课程安排")
                                .font(.headline)
                            Text("好好休息，或者去探索新知识吧。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 52)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(dayCourses) { course in
                                courseRow(course)
                                    .onTapGesture {
                                        TactileHaptic.selection()
                                        editingCourse = course
                                    }
                            }
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("今日课表")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        TactileHaptic.lightImpact()
                        onRequestImport()
                    } label: {
                        Label("导入", systemImage: "square.and.arrow.down")
                    }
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
        }
    }

    private var dateControlCard: some View {
        HStack {
            Button {
                shiftDay(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(width: 34, height: 34)
                    .nativeLiquidGlass(in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle())

            Spacer()

            VStack(spacing: 4) {
                Text(formattedDateTitle)
                    .font(.headline)
                HStack(spacing: 8) {
                    Text("第 \(weekNumber) 周")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("共 \(dayCourses.count) 节课")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !isToday {
                        Button("回今天") {
                            TactileHaptic.selection()
                            withAnimation(AppleMotion.standard) {
                                selectedDate = Date()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    }
                }
            }

            Spacer()

            Button {
                shiftDay(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.headline)
                    .frame(width: 34, height: 34)
                    .nativeLiquidGlass(in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle())
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func courseRow(_ course: Course) -> some View {
        let palette = CourseColorPalette.palette(for: course.colorIndex)
        let startTime = store.settings.sectionTime(for: course.startSection)?.start ?? ""
        let endTime = store.settings.sectionTime(for: course.endSection)?.end ?? ""

        return HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 3) {
                Text(startTime.isEmpty ? "第\(course.startSection)节" : startTime)
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                Text(endTime.isEmpty ? "第\(course.endSection)节" : endTime)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text(course.sectionRangeDescription)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 60, alignment: .trailing)

            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(palette.accent)
                .frame(width: 4)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 5) {
                Text(course.name)
                    .font(.headline)
                    .foregroundStyle(.primary)

                HStack(spacing: 10) {
                    if !course.location.isEmpty {
                        Label(course.location, systemImage: "mappin.and.ellipse")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !course.teacher.isEmpty {
                        Label(course.teacher, systemImage: "person")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(course.weeksDescription)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(palette.background, in: Capsule())
                    .foregroundStyle(palette.accent)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func shiftDay(by delta: Int) {
        guard let next = calendar.date(byAdding: .day, value: delta, to: selectedDate) else { return }
        TactileHaptic.selection()
        withAnimation(AppleMotion.standard) {
            selectedDate = next
        }
    }
}
