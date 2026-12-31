import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct SettingsView: View {
    @ObservedObject var model: RitmModel
    private enum EditorRoute: Identifiable {
        case create, edit(StateStore.Habit)
        var id:String { switch self { case .create:return "create"; case .edit(let h):return h.id } }
    }
    @State private var editor: EditorRoute?
    @State private var pickingFolder = false
    @State private var confirmFolder = false
    @State private var confirmDisconnect = false
    @State private var importing = false
    @State private var exporting = false
    @State private var staged: Data?
    @State private var confirmRestore = false
    @State private var backup: RitmBackupDocument?

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                VStack(alignment:.leading,spacing:4) {
                    Text("ДНЕВНИК ПРИВЫЧЕК").font(.system(size:10,weight:.semibold)).tracking(1.7).foregroundStyle(RitmPalette.muted)
                    Text("Настройки").font(.system(size:43,weight:.semibold)).tracking(-2.2).foregroundStyle(RitmPalette.ink)
                    Text("Настрой Ритм под себя.").font(.subheadline).foregroundStyle(RitmPalette.muted)
                }
                #if os(macOS)
                HStack(alignment:.top,spacing:18) {
                    VStack(spacing:18){ appearance; backups }.frame(maxWidth:.infinity)
                    VStack(spacing:18){ cloud; allHabits }.frame(maxWidth:.infinity)
                }
                #else
                VStack(spacing:16){ appearance; cloud; backups; allHabits }
                #endif
            }
            #if os(macOS)
            .padding(32)
            #else
            .padding(.horizontal,17).padding(.vertical,22)
            #endif
            .frame(maxWidth:1200).frame(maxWidth:.infinity,alignment:.center)
        }
        .background(RitmPalette.canvas)
        .sheet(item:$editor) { route in
            switch route {
            case .create: HabitEditorView(model:model,habit:nil)
            case .edit(let habit): HabitEditorView(model:model,habit:habit)
            }
        }

    }

    private func heading(_ text:String,_ icon:String) -> some View {
        HStack {
            Text(text).font(.system(size:22,weight:.semibold)).tracking(-0.7).foregroundStyle(RitmPalette.ink)
            Spacer(); Image(systemName:icon).foregroundStyle(RitmPalette.accent).font(.system(size:21,weight:.light))
        }
    }
    private var appearance: some View {
        VStack(alignment:.leading,spacing:13) {
            heading("Оформление","sun.max")
            Text("Выбери тему для этого устройства.").font(.subheadline).foregroundStyle(RitmPalette.muted)
            Picker("Тема",selection:$model.theme) {
                Text("Авто").tag(RitmTheme.system)
                Text("Светлая").tag(RitmTheme.light)
                Text("Тёмная").tag(RitmTheme.dark)
            }.pickerStyle(.segmented).labelsHidden()
        }.frame(maxWidth:.infinity,alignment:.leading).ritmCard()
    }
    private var backups: some View {
        VStack(alignment:.leading,spacing:13) {
            heading("Резервные копии","arrow.down.document")
            Text("Сохрани привычки и отметки в JSON или восстанови из файла. Копии совместимы с веб-версией Ритма.").font(.subheadline).foregroundStyle(RitmPalette.muted)
            ViewThatFits(in:.horizontal) {
                HStack { backupSave; backupLoad }
                VStack(alignment:.leading,spacing:9){ backupSave; backupLoad }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).ritmCard()
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]) { result in
            switch result {
            case .success(let url):
                do { staged = try NativeBackup.read(url); confirmRestore = true }
                catch { model.error = "Не удалось прочитать резервную копию." }
            case .failure(let error): model.error=error.localizedDescription
            }
        }
        .fileExporter(isPresented:$exporting,document:backup,contentType:.json,defaultFilename:"ritm-"+RitmCalendar.day(Date())+".json") { result in
            if case .failure(let error)=result { model.error=error.localizedDescription }
        }
        .alert("Восстановить резервную копию?",isPresented:$confirmRestore) {
            Button("Заменить",role:.destructive) {
                if let data=staged { model.importBackup(data:data) }; staged=nil
            }
            Button("Отмена",role:.cancel){ staged=nil }
        } message: { Text("Текущие привычки и отметки будут заменены данными из файла. С подключёнными устройствами изменения синхронизируются автоматически.") }
    }
    private var backupSave: some View {
        Button("Сохранить копию") {
            do { backup=RitmBackupDocument(data:try model.exportBackup()); exporting=true }
            catch { model.error="Не удалось подготовить резервную копию." }
        }.buttonStyle(RitmSecondaryButton())
    }
    private var backupLoad: some View {
        Button("Восстановить") { importing=true }.buttonStyle(RitmSecondaryButton())
    }
    private var cloudTitle: String {
        let c=model.cloudStatus
        if c.syncing { return "Обновляем папку…" }
        if !c.connected { return "Не подключено" }
        if c.status == "permission" { return "Папка недоступна" }
        if c.status == "error" { return "Не удалось обновить папку" }
        if c.pending { return "Ожидаем данные папки" }
        return c.peerSeen ? "Получены данные другого устройства" : "Папка обновлена"
    }
    private var cloud: some View {
        let c=model.cloudStatus
        return VStack(alignment:.leading,spacing:13) {
            heading("iCloud Drive","icloud")
            Text("На Mac и iPhone выбери одну и ту же личную папку «Ритм» в iCloud Drive. Дневник автоматически проверяет её при изменениях и пока приложение открыто.")
                .font(.subheadline).foregroundStyle(RitmPalette.muted)
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:7) {
                    Circle().fill(c.connected && !c.pending && c.status != "error" ? RitmPalette.completed : Color.orange.opacity(0.75)).frame(width:8,height:8)
                    Text(cloudTitle).font(.system(size:14,weight:.semibold))
                }
                if let folder=c.folder { Text("Папка: "+folder).font(.caption).foregroundStyle(RitmPalette.muted) }
                if let stamp=c.lastSync, let last=ISO8601DateFormatter().date(from:stamp) { Text("Проверена: "+last.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(RitmPalette.muted) }
                if let error=c.error { Text(error).font(.caption).foregroundStyle(RitmPalette.muted).fixedSize(horizontal:false,vertical:true) }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(13).background(RoundedRectangle(cornerRadius:12).fill(RitmPalette.soft))
            Button(c.connected ? "Выбрать папку" : "Подключить iCloud Drive") {
                if c.connected { confirmFolder=true } else { pickingFolder=true }
            }.buttonStyle(RitmPrimaryButton()).disabled(c.syncing)
            if c.connected {
                HStack {
                    Button("Проверить"){ model.syncCloud() }.buttonStyle(RitmSecondaryButton()).disabled(c.syncing)
                    Button("Отключить",role:.destructive){confirmDisconnect=true}
                        .buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(.red).disabled(c.syncing)
                }
            }
            Text("Локальная копия сохраняется даже без интернета. Передача между устройствами зависит от iCloud Drive и может занять время. Не используй общую папку.")
                .font(.caption).foregroundStyle(RitmPalette.muted)
        }.frame(maxWidth:.infinity,alignment:.leading).ritmCard()
        .fileImporter(isPresented:$pickingFolder,allowedContentTypes:[.folder]) { result in
            switch result {
            case .success(let url): model.connectCloudFolder(url)
            case .failure(let error): model.error=error.localizedDescription
            }
        }
        .alert("Сменить папку?",isPresented:$confirmFolder) {
            Button("Выбрать папку"){ pickingFolder=true }
            Button("Отмена",role:.cancel){}
        } message: { Text("Текущий дневник объединится с данными в новой папке. Старую папку Ритм удалять не будет.") }
        .confirmationDialog("Отключить папку?",isPresented:$confirmDisconnect,titleVisibility:.visible) {
            Button("Отключить",role:.destructive){ model.disconnectCloudFolder() }
            Button("Отмена",role:.cancel){}
        } message: { Text("Локальный дневник и файлы iCloud останутся. Автоматическая синхронизация на этом устройстве остановится.") }    }
    private var allHabits: some View {
        VStack(alignment:.leading,spacing:13) {
            heading("Все привычки","square.stack")
            if model.habits.isEmpty {
                Text("Здесь будут активные и архивные привычки.").font(.subheadline).foregroundStyle(RitmPalette.muted)
            }
            ForEach(model.habits,id:\.id) { h in
                if h.id != model.habits.first?.id { Divider() }
                HStack(spacing:10) {
                    RitmIcon(icon:h.icon,color:h.color,size:39)
                    VStack(alignment:.leading,spacing:4) {
                        Text(h.name).font(.subheadline.weight(.semibold))
                        Text(h.archivedAt == nil ? (h.schedule.count == 7 ? "Каждый день" : [1,2,3,4,5,6,0].filter{h.schedule.contains($0)}.map{["Вс","Пн","Вт","Ср","Чт","Пт","Сб"][$0]}.joined(separator:", ")) : "Архив")
                            .font(.caption).foregroundStyle(RitmPalette.muted)
                    }
                    Spacer()
                    if h.archivedAt == nil {
                        Button { editor = .edit(h) } label: { Image(systemName:"pencil").frame(width:38,height:38) }
                            .buttonStyle(.plain).accessibilityLabel("Изменить "+h.name)
                    } else {
                        Button("Вернуть") { model.restore(h.id) }.buttonStyle(.plain).foregroundStyle(RitmPalette.accent).font(.caption.weight(.semibold))
                    }
                }
            }
            Button {editor = .create} label:{Label("Новая привычка",systemImage:"plus")}.buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(RitmPalette.accent)
        }.frame(maxWidth:.infinity,alignment:.leading).ritmCard()
    }
}
