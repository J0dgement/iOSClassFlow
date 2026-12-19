import SwiftUI

struct SettingsView: View {
    let onRequestImport: () -> Void
    @EnvironmentObject var store: ScheduleStore

    @State private var showClearConfirm = false

    private var semesterNameBinding: Binding<String> {
        Binding(
            get: { store.settings.semesterName },
            set: { newValue in
                var updated = store.settings
                updated.semesterName = newValue
                store.updateSettings(updated)
            }
        )
    }

    private var semesterStartDateBinding: Binding<Date> {
        Binding(
            get: { store.settings.semesterStartDate },
            set: { newValue in
                var updated = store.settings
                updated.semesterStartDate = ScheduleSettings.mondayOfWeek(containing: newValue)
                store.updateSettings(updated)
            }
        )
    }

    private var totalWeeksBinding: Binding<Int> {
        Binding(
            get: { store.settings.totalWeeks },
            set: { newValue in
                var updated = store.settings
                updated.totalWeeks = newValue
                store.updateSettings(updated)
            }
        )
    }

    private var totalSectionsBinding: Binding<Int> {
        Binding(
            get: { store.settings.totalSections },
            set: { newValue in
                var updated = store.settings
                updated.totalSections = newValue
                store.updateSettings(updated)
            }
        )
    }

    private var showWeekendBinding: Binding<Bool> {
        Binding(
            get: { store.settings.showWeekend },
            set: { newValue in
                var updated = store.settings
                updated.showWeekend = newValue
                store.updateSettings(updated)
            }
        )
    }

    private var showNonCurrentBinding: Binding<Bool> {
        Binding(
            get: { store.settings.showNonCurrentWeekCourses },
            set: { newValue in
                var updated = store.settings
                updated.showNonCurrentWeekCourses = newValue
                store.updateSettings(updated)
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("学期设置") {
                    TextField("学期名称", text: semesterNameBinding)

                    DatePicker(
                        "第一周开学日期",
                        selection: semesterStartDateBinding,
                        displayedComponents: .date
                    )

                    Stepper("学期总周数：\(store.settings.totalWeeks) 周", value: totalWeeksBinding, in: 1...30)
                    Stepper("每天节数：\(store.settings.totalSections) 节", value: totalSectionsBinding, in: 6...14)
                }

                Section("显示偏好") {
                    Toggle("显示周六与周日", isOn: showWeekendBinding)
                    Toggle("灰显非本周课程", isOn: showNonCurrentBinding)
                }

                Section("作息时间") {
                    ForEach(SectionTimePreset.allCases) { preset in
                        Button {
                            TactileHaptic.selection()
                            var updated = store.settings
                            updated.applyPreset(preset)
                            store.updateSettings(updated)
                        } label: {
                            HStack {
                                Text("应用「\(preset.title)」")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "clock")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }

                    NavigationLink("自定义每节课时间") {
                        SectionTimeEditorView()
                            .environmentObject(store)
                    }
                }

                Section("课表数据") {
                    Button {
                        TactileHaptic.lightImpact()
                        onRequestImport()
                    } label: {
                        Label("导入 .xls / .xlsx / .csv 课表", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        TactileHaptic.lightImpact()
                        store.loadSampleSchedule()
                    } label: {
                        Label("加载示例课表", systemImage: "sparkles")
                    }

                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("清空全部课程（当前 \(store.courses.count) 条）", systemImage: "trash")
                    }
                    .disabled(store.courses.isEmpty)
                }

                Section("如何导入 .xls 课表") {
                    Text("1. 从学校教务系统导出 .xls（支持传统二进制 Excel、教务网页表格 .xls、Excel XML、.xlsx 与 CSV）。\n2. 在微信、QQ 或「文件」App 中打开该文件，点击右上角「用其他应用打开」选择「轻课」，即可自动进入导入预览。\n3. 也可以直接点击上方「导入」按钮从「文件」中选择课表。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .alert("确认清空全部课程？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    store.clearAll()
                }
            } message: {
                Text("清空后将移除当前所有课程数据，此操作不可撤销。")
            }
        }
    }
}

private struct SectionTimeEditorView: View {
    @EnvironmentObject var store: ScheduleStore

    var body: some View {
        Form {
            ForEach(0..<store.settings.sectionTimes.count, id: \.self) { index in
                let item = store.settings.sectionTimes[index]
                HStack {
                    Text("第 \(item.id) 节")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 64, alignment: .leading)

                    TextField("开始", text: Binding(
                        get: { store.settings.sectionTimes[index].start },
                        set: { val in
                            var updated = store.settings
                            updated.sectionTimes[index].start = val
                            store.updateSettings(updated)
                        }
                    ))
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.roundedBorder)

                    Text("-")
                        .foregroundStyle(.secondary)

                    TextField("结束", text: Binding(
                        get: { store.settings.sectionTimes[index].end },
                        set: { val in
                            var updated = store.settings
                            updated.sectionTimes[index].end = val
                            store.updateSettings(updated)
                        }
                    ))
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.roundedBorder)
                }
            }
        }
        .navigationTitle("作息时间")
        .navigationBarTitleDisplayMode(.inline)
    }
}
