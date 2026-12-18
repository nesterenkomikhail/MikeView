import SwiftUI

struct FileRows: View {
    @ObservedObject var b: Browser
    let folder: Entry
    var t: Language { b.language }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(t("Name","Имя")); Spacer()
                Text(t("Size","Размер")).frame(width:120,alignment:.trailing)
                Text(t("On disk","На диске")).frame(width:120,alignment:.trailing)
                Text(t("Counted","Учтено")).frame(width:120,alignment:.trailing)
            }.font(.caption.weight(.medium)).foregroundColor(.secondary).padding(.horizontal,24).padding(.vertical,8)
            Divider()
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(folder.children) { e in
                        HStack(spacing:8) {
                            if !e.leaf { Image(systemName:"folder.fill").foregroundColor(.accentColor) }
                            else { Circle().fill(e.kind.color).frame(width:10,height:10) }
                            Text(verbatim:e.name).lineLimit(1).truncationMode(.middle)
                            if e.sharing != .unique {
                                Text(e.sharing == .clone ? t("Clone","Клон") : t("Hard link","Жёсткая ссылка"))
                                    .font(.caption2.weight(.medium)).foregroundColor(.secondary)
                            }
                            Spacer(minLength:0)
                            Text(t.amount(e.logical)).frame(width:120,alignment:.trailing).help(t.exact(e.logical))
                            Text(t.amount(e.allocated)).frame(width:120,alignment:.trailing).help(t.exact(e.allocated))
                            Text(t.amount(e.charge)).frame(width:120,alignment:.trailing).help(t.exact(e.charge))
                        }
                        .monospacedDigit().padding(.horizontal,14).frame(height:32)
                        .background(b.picked === e ? Color.accentColor.opacity(0.20) : .clear)
                        .cornerRadius(6).contentShape(Rectangle()).help(e.path)
                        .onTapGesture(count:2) { b.select(e) }
                        .onTapGesture { if b.check(e) != nil { b.picked = e } }
                        .contextMenu {
                            Button(t("Show in Finder","Показать в Finder")) { b.reveal(e) }
                            Button(t("Copy Path","Копировать путь")) { clipboard(e.path) }
                            Button(t("Zoom to Folder","Открыть папку")) { b.zoom(e) }
                        }
                    }
                }.padding(.horizontal,10).padding(.vertical,5)
            }
        }
    }
}
struct Information: View {
    @ObservedObject var b: Browser
    let help: Bool
    var t: Language { b.language }
    func line(_ label: String, _ detail: String) -> some View {
        HStack { Text(label).foregroundColor(.secondary); Spacer(); Text(verbatim:detail).monospacedDigit() }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(help ? "MikeView 2.0 Beta" : t("Drive Information","Сведения о диске")).font(.title2.bold())
            if help {
                Text(t("Hover to check the full path, file size and allocated space. Click to select the file in Finder. Click a folder label or ⌘-click a tile to zoom in.",
                       "Наведите курсор, чтобы проверить путь, размер и место на диске. Щелчок выделит файл в Finder. Для перехода внутрь папки нажмите её название или используйте ⌘ и щелчок."))
                Text(t("Use Tab for the list, Delete to go up, ⌘O to open a folder, ⌘C to copy a path and Esc to stop a scan.",
                       "Tab переключает карту и список, Delete открывает уровень выше, ⌘O выбирает папку, ⌘C копирует путь, Esc останавливает сканирование."))
            } else {
                if let disk = b.space {
                    line(t("Capacity","Ёмкость"),t.amount(disk.capacity))
                    line(t("Used","Занято"),t.amount(disk.used))
                    line(t("Free","Свободно"),t.amount(disk.free))
                    Divider()
                }
                if let s = b.snapshot {
                    line(t("Files","Файлов"),String(s.count.files))
                    line(t("Folders","Папок"),String(s.count.folders))
                    line(t("Additional hard links","Повторных жёстких ссылок"),String(s.count.links))
                    line(t("Full clones recognized","Распознано полных клонов"),String(s.count.clones))
                    line(t("Scan time","Время сканирования"),String(format:"%.2f",s.seconds) + t(" s"," с"))
                    line(t("Watch for removals","Отслеживание удалений"),b.live ? t("Active","Включено") : t("Refresh manually","Обновите вручную"))
                    Button(t("Skipped: ","Пропущено: ")+String(s.skips.count)) { b.panel = .skipped }
                }
            }
            Divider()
            Text(t("Used and Free come from macOS. The map shows file allocations. Each hard link group and each detected full clone group is charged once. Partly shared APFS blocks, snapshots and restricted folders can cause differences.",
                   "Занятое и свободное место сообщает macOS. Карта показывает выделенное файлам место. Жёсткие ссылки и распознанные полные клоны учитываются однократно. Общие блоки APFS, снимки и закрытые папки могут влиять на разницу."))
            Text(t("Refresh with ⌘R to include new names and recompute shared space after moving or deleting files.",
                   "После перемещения или удаления файлов нажмите ⌘R, чтобы добавить новые имена и заново распределить общее место."))
            HStack { Spacer(); Button(t("Done","Готово")) { b.panel = nil }.keyboardShortcut(.defaultAction) }
        }.fixedSize(horizontal:false,vertical:true).padding(24).frame(width:490)
    }
}
struct SkipView: View {
    @ObservedObject var b: Browser
    @State private var reason = -1
    @State private var query = ""
    var t: Language { b.language }
    var body: some View {
        let all = b.snapshot?.skips ?? []
        let counts = Dictionary(grouping:all,by:\.reason).mapValues(\.count)
        let rows = all.filter { (reason == -1 || reason == $0.reason.rawValue) &&
            (query.isEmpty || $0.path.localizedCaseInsensitiveContains(query)) }
        VStack(alignment:.leading,spacing:14) {
            Text(t("Skipped","Пропущено") + " · \(rows.count)").font(.title2.bold())
            HStack {
                Picker("",selection:$reason) {
                    Text(t("All reasons","Все причины")).tag(-1)
                    ForEach(Reason.allCases,id:\.self) { r in
                        if let n = counts[r] { Text(t.reason(r)+" · \(n)").tag(r.rawValue) }
                    }
                }.labelsHidden().frame(width:260)
                TextField(t("Filter by path","Фильтр по пути"),text:$query)
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:9) {
                    ForEach(rows.indices,id:\.self) { i in
                        let row = rows[i]
                        VStack(alignment:.leading,spacing:4) {
                            Text(verbatim:row.path).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            Text(t.reason(row.reason) + (row.code == 0 ? "" : " (\(row.code))")).foregroundColor(.secondary)
                        }
                        .contextMenu { Button(t("Copy Path","Копировать путь")) { clipboard(row.path) } }
                        Divider()
                    }
                }
            }
            HStack {
                Button(t("Copy List","Скопировать список")) {
                    clipboard(rows.map { $0.path + "\t" + t.reason($0.reason) }.joined(separator:"\n"))
                }.disabled(rows.isEmpty)
                Spacer()
                Button(t("Done","Готово")) { b.panel = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:740,height:460)
    }
}
