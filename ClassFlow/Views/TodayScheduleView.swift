import SwiftUI

struct TodayScheduleView: View {
    let onRequestImport: () -> Void
    @EnvironmentObject var store: ScheduleStore

    @State private var selectedDate: Date = Date()
    @State private var editingCourse: Course?
    @State private var editingEvent: ScheduleEvent?
    @State private var showNewEvent = false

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

    private var dayEvents: [ScheduleEvent] {
        store.events(on: selectedDate)
    }

    private var upcomingEvents: [ScheduleEvent] {
        store.upcomingEvents()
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

                    if dayCourses.isEmpty && dayEvents.isEmpty {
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
                        if !dayCourses.isEmpty {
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

                        if !dayEvents.isEmpty {
                            LazyVStack(spacing: 10) {
                                ForEach(dayEvents) { event in
                                    eventRow(event)
                                        .onTapGesture {
                                            TactileHaptic.selection()
                                            editingEvent = event
                                        }
                                }
                            }
                        }
                    }

                    if isToday && !upcomingEvents.isEmpty {
                        upcomingSection
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("今日课表")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        TactileHaptic.lightImpact()
                        showNewEvent = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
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
            .sheet(item: $editingEvent) { event in
                EventEditorSheet(editingEvent: event, defaultDate: event.startDate)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showNewEvent) {
                EventEditorSheet(editingEvent: nil, defaultDate: selectedDate)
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

    private func eventRow(_ event: ScheduleEvent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: event.kind.symbolName)
                .font(.headline)
                .foregroundStyle(event.kind.tintColor)
                .frame(width: 32, height: 32)
                .background(event.kind.tintColor.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(event.kind.rawValue)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(event.kind.tintColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(event.kind.tintColor)

                    Text(event.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Text(eventTimeDescription(event))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !event.location.isEmpty {
                        Label(event.location, systemImage: "mappin.and.ellipse")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !event.note.isEmpty {
                    Text(event.note)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("近期考试与日程")
                .font(.headline)
                .padding(.horizontal, 4)

            ForEach(upcomingEvents) { event in
                upcomingRow(event)
                    .onTapGesture {
                        TactileHaptic.selection()
                        editingEvent = event
                    }
            }
        }
        .padding(.top, 4)
    }

    private func upcomingRow(_ event: ScheduleEvent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: event.kind.symbolName)
                .font(.subheadline)
                .foregroundStyle(event.kind.tintColor)
                .frame(width: 30, height: 30)
                .background(event.kind.tintColor.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(event.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(shortDateDescription(event))
                    if !event.location.isEmpty {
                        Text(event.location)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 0)

            Text(countdownText(for: event))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(event.kind.tintColor.opacity(0.14), in: Capsule())
                .foregroundStyle(event.kind.tintColor)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func eventTimeDescription(_ event: ScheduleEvent) -> String {
        if event.isAllDay {
            return "全天"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return "\(formatter.string(from: event.startDate)) - \(formatter.string(from: event.endDate))"
    }

    private func shortDateDescription(_ event: ScheduleEvent) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = event.isAllDay ? "M月d日 EEE" : "M月d日 HH:mm"
        return formatter.string(from: event.startDate)
    }

    private func countdownText(for event: ScheduleEvent) -> String {
        let days = event.daysUntil()
        if days == 0 {
            return "今天"
        }
        if days > 0 {
            return "还有 \(days) 天"
        }
        return "已过 \(-days) 天"
    }

    private func shiftDay(by delta: Int) {
        guard let next = calendar.date(byAdding: .day, value: delta, to: selectedDate) else { return }
        TactileHaptic.selection()
        withAnimation(AppleMotion.standard) {
            selectedDate = next
        }
    }
}
