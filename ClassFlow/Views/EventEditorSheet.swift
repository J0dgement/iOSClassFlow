import SwiftUI

struct EventEditorSheet: View {
    let editingEvent: ScheduleEvent?
    let defaultDate: Date

    @EnvironmentObject var store: ScheduleStore
    @Environment(\.dismiss) private var dismiss

    @State private var kind: ScheduleEventKind = .exam
    @State private var title: String = ""
    @State private var location: String = ""
    @State private var isAllDay: Bool = false
    @State private var startDate: Date = Date()
    @State private var endDate: Date = Date()
    @State private var note: String = ""
    @State private var showDeleteConfirm = false

    init(editingEvent: ScheduleEvent?, defaultDate: Date) {
        self.editingEvent = editingEvent
        self.defaultDate = defaultDate

        if let event = editingEvent {
            _kind = State(initialValue: event.kind)
            _title = State(initialValue: event.title)
            _location = State(initialValue: event.location)
            _isAllDay = State(initialValue: event.isAllDay)
            _startDate = State(initialValue: event.startDate)
            _endDate = State(initialValue: event.endDate)
            _note = State(initialValue: event.note)
        } else {
            let calendar = Calendar.current
            let base = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: defaultDate) ?? defaultDate
            _startDate = State(initialValue: base)
            _endDate = State(initialValue: base.addingTimeInterval(60 * 60))
        }
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    Picker("类型", selection: $kind) {
                        ForEach(ScheduleEventKind.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("标题（必填）", text: $title)
                    TextField("地点 / 考场", text: $location)
                }

                Section("时间") {
                    Toggle("全天", isOn: $isAllDay)

                    DatePicker(
                        "开始",
                        selection: $startDate,
                        displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                    .onChange(of: startDate) { _, newValue in
                        if endDate < newValue {
                            endDate = newValue.addingTimeInterval(isAllDay ? 0 : 60 * 60)
                        }
                    }

                    DatePicker(
                        "结束",
                        selection: $endDate,
                        displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                    .onChange(of: endDate) { _, newValue in
                        if newValue < startDate {
                            startDate = newValue
                        }
                    }
                }

                Section("备注") {
                    TextField("座位号 / 考试范围等（可选）", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                }

                if editingEvent != nil {
                    Section {
                        Button("删除日程", role: .destructive) {
                            showDeleteConfirm = true
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .navigationTitle(editingEvent == nil ? "添加日程" : "编辑日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveEvent()
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .alert("确认删除日程？", isPresented: $showDeleteConfirm) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    if let event = editingEvent {
                        store.deleteEvent(event)
                    }
                    dismiss()
                }
            }
        }
    }

    private func saveEvent() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var finalStart = startDate
        var finalEnd = endDate
        if isAllDay {
            let calendar = Calendar.current
            finalStart = calendar.startOfDay(for: startDate)
            let endDay = calendar.startOfDay(for: max(endDate, startDate))
            finalEnd = endDay
        } else if finalEnd < finalStart {
            finalEnd = finalStart.addingTimeInterval(60 * 60)
        }

        let event = ScheduleEvent(
            id: editingEvent?.id ?? UUID(),
            title: trimmedTitle,
            kind: kind,
            startDate: finalStart,
            endDate: finalEnd,
            isAllDay: isAllDay,
            location: location.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        if editingEvent != nil {
            store.updateEvent(event)
        } else {
            store.addEvent(event)
        }
        TactileHaptic.lightImpact()
    }
}
