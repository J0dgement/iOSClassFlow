import SwiftUI

struct WeekScheduleView: View {
    let onRequestImport: () -> Void
    @EnvironmentObject var store: ScheduleStore

    @State private var editingCourse: Course?
    @State private var isAddingCourse = false
    @State private var addDefaultDay = 1
    @State private var addDefaultSection = 1
    @State private var isShowingWeekPicker = false

    private let sectionHeight: CGFloat = 62
    private let timeRailWidth: CGFloat = 44
    private let dayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private var visibleDaysCount: Int {
        store.settings.showWeekend ? 7 : 5
    }

    private var currentWeek: Int {
        store.settings.currentWeek()
    }

    private var weekDates: [Date] {
        store.settings.datesForWeek(store.selectedWeek)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                weekHeaderBar
                weekdayHeaderRow
                Divider()
                ZStack {
                    scheduleGrid
                    if store.courses.isEmpty {
                        emptyOverlay
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarHidden(true)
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
                    defaultDay: addDefaultDay,
                    defaultStartSection: addDefaultSection
                )
                .environmentObject(store)
            }
            .sheet(isPresented: $isShowingWeekPicker) {
                weekPickerSheet
                    .presentationDetents([.medium])
                    .liquidSheetBackground()
            }
        }
    }

    private var weekHeaderBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Button {
                        shiftWeek(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 28, height: 28)
                    }
                    .disabled(store.selectedWeek <= 1)

                    Button {
                        TactileHaptic.selection()
                        isShowingWeekPicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Text("第 \(store.selectedWeek) 周")
                                .font(.title3.weight(.bold))
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        shiftWeek(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 28, height: 28)
                    }
                    .disabled(store.selectedWeek >= store.settings.totalWeeks)

                    if store.selectedWeek != currentWeek {
                        Button("回本周") {
                            TactileHaptic.selection()
                            withAnimation(AppleMotion.standard) {
                                store.jumpToCurrentWeek()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    }
                }

                Text(store.settings.semesterName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    TactileHaptic.lightImpact()
                    onRequestImport()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .nativeLiquidGlass(in: Circle())
                }
                .buttonStyle(TactilePressButtonStyle())
                .accessibilityLabel("导入课表")

                Button {
                    TactileHaptic.lightImpact()
                    addDefaultDay = 1
                    addDefaultSection = 1
                    isAddingCourse = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .nativeLiquidGlass(in: Circle())
                }
                .buttonStyle(TactilePressButtonStyle())
                .accessibilityLabel("添加课程")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var weekdayHeaderRow: some View {
        let dates = weekDates
        let calendar = Calendar.current
        let monthText: String = {
            guard let first = dates.first else { return "" }
            return "\(calendar.component(.month, from: first))月"
        }()

        return HStack(spacing: 0) {
            Text(monthText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: timeRailWidth)

            ForEach(0..<visibleDaysCount, id: \.self) { index in
                let date = index < dates.count ? dates[index] : Date()
                let isToday = calendar.isDateInToday(date)
                let dayNumber = calendar.component(.day, from: date)

                VStack(spacing: 2) {
                    Text(dayNames[index])
                        .font(.caption2.weight(isToday ? .bold : .medium))
                        .foregroundStyle(isToday ? Color.accentColor : .secondary)
                    Text("\(dayNumber)")
                        .font(.caption.weight(isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? .white : .primary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(isToday ? Color.accentColor : Color.clear)
                        )
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 4)
        .background(Color(.secondarySystemGroupedBackground).opacity(0.6))
    }

    private var scheduleGrid: some View {
        let totalSections = max(1, store.settings.totalSections)
        let totalHeight = CGFloat(totalSections) * sectionHeight

        return ScrollView(.vertical, showsIndicators: false) {
            GeometryReader { geo in
                let colWidth = max(1, (geo.size.width - timeRailWidth - 8) / CGFloat(visibleDaysCount))

                HStack(alignment: .top, spacing: 0) {
                    // Left section time rail
                    VStack(spacing: 0) {
                        ForEach(1...totalSections, id: \.self) { section in
                            let time = store.settings.sectionTime(for: section)
                            VStack(spacing: 1) {
                                Text("\(section)")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                if let time {
                                    Text(time.start)
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                    Text(time.end)
                                        .font(.system(size: 9))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .frame(width: timeRailWidth, height: sectionHeight)
                        }
                    }

                    // Course grid area
                    ZStack(alignment: .topLeading) {
                        // Horizontal grid lines
                        VStack(spacing: 0) {
                            ForEach(1...totalSections, id: \.self) { _ in
                                Rectangle()
                                    .fill(Color.clear)
                                    .frame(height: sectionHeight)
                                    .overlay(alignment: .bottom) {
                                        Divider().opacity(0.45)
                                    }
                            }
                        }

                        // Day columns
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(1...visibleDaysCount, id: \.self) { day in
                                dayColumn(day: day, width: colWidth, totalHeight: totalHeight)
                            }
                        }
                    }
                    .frame(width: colWidth * CGFloat(visibleDaysCount), height: totalHeight)
                }
                .padding(.horizontal, 4)
            }
            .frame(height: totalHeight + 16)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 45, coordinateSpace: .local)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) > abs(dy) * 1.4, abs(dx) > 55 else { return }
                    if dx < 0 {
                        shiftWeek(by: 1)
                    } else {
                        shiftWeek(by: -1)
                    }
                }
        )
    }

    private func dayColumn(day: Int, width: CGFloat, totalHeight: CGFloat) -> some View {
        let courses = store.courses(
            forDay: day,
            week: store.selectedWeek,
            includeInactive: store.settings.showNonCurrentWeekCourses
        )
        // Render inactive courses behind active courses; overlapping active courses stack full-width by layer priority
        let activeCourses = courses
            .filter { $0.isActive(inWeek: store.selectedWeek) }
            .sorted {
                if $0.startSection != $1.startSection { return $0.startSection < $1.startSection }
                return $0.endSection > $1.endSection
            }
        let inactiveCourses = courses
            .filter { !$0.isActive(inWeek: store.selectedWeek) }
            .sorted { $0.startSection < $1.startSection }

        let clusters = overlapClusters(for: activeCourses)

        return ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let section = min(
                        max(1, Int(location.y / sectionHeight) + 1),
                        store.settings.totalSections
                    )
                    addDefaultDay = day
                    addDefaultSection = section
                    isAddingCourse = true
                }

            ForEach(inactiveCourses) { course in
                positionedCourseCard(course: course, active: false, width: width)
            }

            ForEach(Array(clusters.enumerated()), id: \.offset) { _, group in
                clusterCards(group, width: width)
            }
        }
        .frame(width: width, height: totalHeight)
    }

    private func overlapClusters(for courses: [Course]) -> [[Course]] {
        guard !courses.isEmpty else { return [] }
        var clusters: [[Course]] = []
        var cluster: [Course] = []
        var clusterEnd = 0

        for course in courses {
            if cluster.isEmpty {
                cluster = [course]
                clusterEnd = course.endSection
            } else if course.startSection <= clusterEnd {
                cluster.append(course)
                clusterEnd = max(clusterEnd, course.endSection)
            } else {
                clusters.append(cluster)
                cluster = [course]
                clusterEnd = course.endSection
            }
        }
        if !cluster.isEmpty {
            clusters.append(cluster)
        }
        return clusters
    }

    private func baseOrdered(_ group: [Course]) -> [Course] {
        group.sorted {
            if $0.startSection != $1.startSection { return $0.startSection < $1.startSection }
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    @ViewBuilder
    private func clusterCards(_ group: [Course], width: CGFloat) -> some View {
        if group.count == 1, let course = group.first {
            positionedCourseCard(course: course, active: true, width: width)
        } else {
            let ordered = baseOrdered(group)
            let ranked = group.sorted {
                let firstPriority = store.layerPriority(for: $0.id)
                let secondPriority = store.layerPriority(for: $1.id)
                if firstPriority != secondPriority { return firstPriority < secondPriority }
                if $0.startSection != $1.startSection { return $0.startSection < $1.startSection }
                return $0.id.uuidString < $1.id.uuidString
            }
            let topCard = ranked.last
            let topIndex = ordered.firstIndex(where: { $0.id == topCard?.id }) ?? 0

            ZStack(alignment: .topLeading) {
                ForEach(Array(ranked.enumerated()), id: \.element.id) { index, course in
                    let isTop = course.id == topCard?.id
                    positionedCourseCard(
                        course: course,
                        active: true,
                        width: width,
                        overlapBadge: isTop ? (index: topIndex, total: group.count, onCycle: { cycleOverlapGroup(group) }) : nil
                    )
                    .zIndex(Double(index))
                }
            }
        }
    }

    private func cycleOverlapGroup(_ group: [Course]) {
        let ordered = baseOrdered(group)
        guard !ordered.isEmpty else { return }

        var currentIdx = 0
        var bestPriority = Int.min
        for (index, course) in ordered.enumerated() {
            let priority = store.layerPriority(for: course.id)
            if priority >= bestPriority {
                bestPriority = priority
                currentIdx = index
            }
        }

        let next = ordered[(currentIdx + 1) % ordered.count]
        TactileHaptic.selection()
        withAnimation(AppleMotion.standard) {
            store.bringCourseToFront(next.id)
        }
    }

    private func positionedCourseCard(
        course: Course,
        active: Bool,
        width: CGFloat,
        overlapBadge: (index: Int, total: Int, onCycle: () -> Void)? = nil
    ) -> some View {
        let clampedStart = max(1, min(course.startSection, store.settings.totalSections))
        let clampedEnd = max(clampedStart, min(course.endSection, store.settings.totalSections))
        let span = clampedEnd - clampedStart + 1
        let yOffset = CGFloat(clampedStart - 1) * sectionHeight + 2
        let cardHeight = CGFloat(span) * sectionHeight - 4

        let cardWidth = max(1, width - 4)
        let xOffset: CGFloat = 2

        return courseCard(course: course, active: active)
            .frame(width: cardWidth, height: max(24, cardHeight))
            .onTapGesture {
                TactileHaptic.selection()
                editingCourse = course
            }
            .overlay(alignment: .topTrailing) {
                if let badge = overlapBadge {
                    Button {
                        badge.onCycle()
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "square.2.layers.3d")
                            Text("\(badge.index + 1)/\(badge.total)")
                        }
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.68), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(3)
                    .accessibilityLabel("切换重叠课程层级")
                }
            }
            .offset(x: xOffset, y: yOffset)
    }

    private func courseCard(course: Course, active: Bool) -> some View {
        let palette = CourseColorPalette.palette(for: course.colorIndex)

        return VStack(alignment: .leading, spacing: 2) {
            if !active {
                Text("非本周")
                    .font(.system(size: 8, weight: .semibold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.18), in: Capsule())
                    .foregroundStyle(.secondary)
            }

            Text(course.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? palette.accent : .secondary)
                .lineLimit(course.sectionCount >= 2 ? 3 : 2)
                .multilineTextAlignment(.leading)

            if !course.location.isEmpty {
                Text("@\(course.location)")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(active ? palette.accent.opacity(0.85) : .secondary)
                    .lineLimit(2)
            }

            if !course.teacher.isEmpty && course.sectionCount >= 2 {
                Text(course.teacher)
                    .font(.system(size: 9))
                    .foregroundStyle(active ? .secondary : .tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                if active {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                }
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? palette.background : Color(.tertiarySystemGroupedBackground).opacity(0.75))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(
                    active ? palette.border : Color.secondary.opacity(0.28),
                    style: active ? StrokeStyle(lineWidth: 1) : StrokeStyle(lineWidth: 1, dash: [3, 2])
                )
        )
        .opacity(active ? 1.0 : 0.62)
    }

    private var emptyOverlay: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 42))
                .foregroundStyle(Color.accentColor)
            Text("还没有导入课表")
                .font(.headline)
            Text("支持直接导入教务系统导出的 .xls、.xlsx 或 .csv 课表，也支持点击网格手动添加。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            HStack(spacing: 12) {
                Button {
                    TactileHaptic.lightImpact()
                    onRequestImport()
                } label: {
                    Label("导入 .xls 课表", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(TactilePressButtonStyle())

                Button {
                    TactileHaptic.lightImpact()
                    withAnimation(AppleMotion.standard) {
                        store.loadSampleSchedule()
                    }
                } label: {
                    Text("体验示例课表")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .nativeLiquidGlass(in: Capsule())
                }
                .buttonStyle(TactilePressButtonStyle())
            }
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(24)
    }

    private var weekPickerSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                    ForEach(1...max(1, store.settings.totalWeeks), id: \.self) { week in
                        let isSelected = week == store.selectedWeek
                        let isCurrent = week == currentWeek
                        Button {
                            TactileHaptic.selection()
                            withAnimation(AppleMotion.standard) {
                                store.selectedWeek = week
                            }
                            isShowingWeekPicker = false
                        } label: {
                            VStack(spacing: 2) {
                                Text("第\(week)周")
                                    .font(.subheadline.weight(isSelected ? .bold : .medium))
                                if isCurrent {
                                    Text("本周")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                            )
                            .foregroundStyle(isSelected ? .white : (isCurrent ? Color.accentColor : .primary))
                        }
                        .buttonStyle(TactilePressButtonStyle())
                    }
                }
                .padding()
            }
            .navigationTitle("选择周次")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("本周") {
                        store.jumpToCurrentWeek()
                        isShowingWeekPicker = false
                    }
                }
            }
        }
    }

    private func shiftWeek(by delta: Int) {
        let next = min(max(1, store.selectedWeek + delta), max(1, store.settings.totalWeeks))
        guard next != store.selectedWeek else { return }
        TactileHaptic.selection()
        withAnimation(AppleMotion.standard) {
            store.selectedWeek = next
        }
    }
}
