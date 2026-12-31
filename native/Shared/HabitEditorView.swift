import SwiftUI

@MainActor
struct HabitEditorView: View {
    @ObservedObject var model: RitmModel
    let habit: StateStore.Habit?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var note: String
    @State private var target: Int
    @State private var unit: String
    @State private var schedule: Set<Int>
    @State private var icon: String
    @State private var color: String
    @State private var confirmArchive = false

    init(model: RitmModel, habit: StateStore.Habit?) {
        self.model = model; self.habit = habit
        _name = State(initialValue: habit?.name ?? "")
        _note = State(initialValue: habit?.note ?? "")
        _target = State(initialValue: habit?.target ?? 1)
        _unit = State(initialValue: habit?.unit ?? "")
        _schedule = State(initialValue: Set(habit?.schedule ?? [0,1,2,3,4,5,6]))
        _icon = State(initialValue: habit?.icon ?? "leaf")
        _color = State(initialValue: habit?.color ?? "sage")
    }

    private var valid: Bool {
        !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        name.utf16.count <= 120 && note.utf16.count <= 1600 && unit.utf16.count <= 60 &&
        !schedule.isEmpty && (1...999).contains(target)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                RitmIcon(icon: icon,color: color,size: 49)
                VStack(alignment:.leading,spacing:3) {
                    Text(habit == nil ? "Новая привычка" : "Настроить привычку")
                        .font(.title2.weight(.semibold))
                    Text("Маленький шаг к большому результату.").font(.caption).foregroundStyle(RitmPalette.muted)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName:"xmark").font(.system(size:14,weight:.semibold)).frame(width:40,height:40)
                }.buttonStyle(.plain).accessibilityLabel("Закрыть")
            }.padding(23)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:19) {
                    field("Название") { TextField("Например, учить сербский",text:$name).textFieldStyle(.plain) }
                    field("Заметка · необязательно") { TextField("Что именно хочется сделать?",text:$note,axis:.vertical).textFieldStyle(.plain).lineLimit(1...3) }
                    HStack(alignment:.top,spacing:12) {
                        VStack(alignment:.leading,spacing:7) {
                            label("Цель на день")
                            Stepper(value:$target,in:1...999) {
                                TextField("1",value:$target,format:.number).textFieldStyle(.plain).monospacedDigit()
                                #if os(iOS)
                                .keyboardType(.numberPad)
                                #endif
                            }.padding(12).background(RoundedRectangle(cornerRadius:12).fill(RitmPalette.soft))
                        }
                        field("Единица") { TextField("стаканов, страниц…",text:$unit).textFieldStyle(.plain) }
                    }
                    VStack(alignment:.leading,spacing:7) {
                        label("Дни недели")
                        HStack(spacing:5) {
                            ForEach([1,2,3,4,5,6,0],id:\.self) { day in
                                Button {
                                    if schedule.contains(day) { schedule.remove(day) } else { schedule.insert(day) }
                                } label: {
                                    Text(["Вс","Пн","Вт","Ср","Чт","Пт","Сб"][day])
                                        .font(.system(size:13,weight:.semibold))
                                        .foregroundStyle(schedule.contains(day) ? RitmPalette.canvas : RitmPalette.ink)
                                        .frame(maxWidth:.infinity).frame(height:41)
                                        .background(RoundedRectangle(cornerRadius:11).fill(schedule.contains(day) ? RitmPalette.ink : RitmPalette.soft))
                                }.buttonStyle(.plain)
                                    .accessibilityAddTraits(schedule.contains(day) ? .isSelected : [])
                            }
                        }
                    }
                    VStack(alignment:.leading,spacing:7) {
                        label("Иконка")
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:4),spacing:8) {
                            ForEach(RitmPalette.icons.indices,id:\.self) { index in
                                let (k,l)=RitmPalette.icons[index]
                                Button { icon=k } label: {
                                    Image(systemName:RitmPalette.symbol(k)).font(.system(size:19,weight:.medium))
                                        .frame(maxWidth:.infinity).frame(height:43)
                                        .foregroundStyle(icon == k ? RitmPalette.canvas : RitmPalette.ink)
                                        .background(RoundedRectangle(cornerRadius:11).fill(icon == k ? RitmPalette.ink : RitmPalette.soft))
                                }.buttonStyle(.plain).accessibilityLabel(l)
                                    .accessibilityAddTraits(icon == k ? .isSelected : [])
                            }
                        }
                    }
                    VStack(alignment:.leading,spacing:7) {
                        label("Цвет")
                        HStack(spacing:5) {
                            ForEach(RitmPalette.colors.indices,id:\.self) { index in
                                let (k,l)=RitmPalette.colors[index]
                                Button { color=k } label: {
                                    Circle().fill(RitmPalette.color(k)).frame(width:27,height:27)
                                        .padding(7).overlay(Circle().strokeBorder(color == k ? RitmPalette.ink : Color.clear,lineWidth:2))
                                        .frame(maxWidth:.infinity)
                                }.buttonStyle(.plain).accessibilityLabel(l)
                                    .accessibilityAddTraits(color == k ? .isSelected : [])
                            }
                        }
                    }
                    if schedule.isEmpty { Text("Выбери хотя бы один день недели.").font(.caption).foregroundStyle(.red) }
                    if let error=model.error { Text(error).font(.caption).foregroundStyle(.red) }
                }.padding(23)
            }
            Divider()
            HStack {
                if habit != nil {
                    Button(role:.destructive) { confirmArchive=true } label: { Label("В архив",systemImage:"archivebox") }
                        .buttonStyle(.plain).foregroundStyle(.red).font(.subheadline.weight(.medium))
                }
                Spacer()
                Button("Отмена"){ dismiss() }.buttonStyle(RitmSecondaryButton())
                Button("Сохранить") { save() }.buttonStyle(RitmPrimaryButton()).disabled(!valid).opacity(valid ? 1 : 0.48)
            }.padding(20)
        }
        .background(RitmPalette.panel)
        #if os(macOS)
        .frame(width:500,height:700)
        #endif
        .alert("Убрать в архив?",isPresented:$confirmArchive) {
            Button("В архив",role:.destructive) {
                if let habit=habit, model.archive(habit.id,date:RitmCalendar.day(Date())) { dismiss() }
            }
            Button("Отмена",role:.cancel){}
        } message: { Text("Привычка исчезнет из активного плана. Прошлые отметки сохранятся в календаре.") }
    }

    private func label(_ title:String) -> some View {
        Text(title).font(.system(size:13,weight:.semibold)).foregroundStyle(RitmPalette.ink)
    }
    private func field<Content:View>(_ title:String,@ViewBuilder content:()->Content) -> some View {
        VStack(alignment:.leading,spacing:7) {
            label(title)
            content().font(.system(size:15)).padding(12).frame(minHeight:43)
                .background(RoundedRectangle(cornerRadius:12).fill(RitmPalette.soft))
        }
    }
    private func save() {
        guard valid else { return }
        let new=StateStore.Habit(id:habit?.id ?? UUID().uuidString,
            name:name.trimmingCharacters(in:.whitespacesAndNewlines),icon:icon,color:color,
            schedule:[1,2,3,4,5,6,0].filter{schedule.contains($0)},target:target,
            unit:unit.trimmingCharacters(in:.whitespacesAndNewlines),note:note.trimmingCharacters(in:.whitespacesAndNewlines),
            startDate:habit?.startDate ?? RitmCalendar.day(Date()),archivedAt:habit?.archivedAt)
        if model.upsert(new) {
            if habit == nil { model.selectedDate=RitmCalendar.day(Date()) }
            dismiss()
        }
    }
}
