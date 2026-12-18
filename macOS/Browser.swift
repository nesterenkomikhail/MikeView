import SwiftUI
import AppKit

struct Language {
    var ru: Bool
    func callAsFunction(_ en: String, _ russian: String) -> String { ru ? russian : en }
    func amount(_ value: Int64) -> String {
        let units = ru ? ["Б","КБ","МБ","ГБ","ТБ","ПБ","ЭБ"] : ["B","KB","MB","GB","TB","PB","EB"]
        var d = Double(value), i = 0
        while d >= 1000 && i < units.count-1 { d /= 1000; i += 1 }
        let s = String(format:i == 0 ? "%.0f" : (d < 10 ? "%.2f" : "%.1f"),d)
        return (ru ? s.replacingOccurrences(of:".",with:",") : s) + " " + units[i]
    }
    func exact(_ value: Int64) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ru ? "\u{202F}" : ","
        f.usesGroupingSeparator = true
        let n = f.string(from:NSNumber(value:value)) ?? String(value)
        return n + self(" bytes"," байт")
    }
    func type(_ k: Kind) -> String {
        let en = ["Video","Images","Audio","Documents","Other","Archives","Applications","Libraries","Source code","System files"]
        let r = ["Видео","Изображения","Аудио","Документы","Прочее","Архивы","Программы","Библиотеки","Исходный код","Служебные"]
        return self(en[k.rawValue],r[k.rawValue])
    }
    func reason(_ k: Reason) -> String {
        let en = ["Access denied","Missing or changed","Item in use","Path too long","Depth limit","Read error",
                  "Symbolic link","Separate volume","Special file","Cloud placeholder","Repeated directory","Trash","Version history"]
        let r = ["Нет доступа","Удалён или изменился","Объект занят","Длинный путь","Глубина вложения","Ошибка чтения",
                 "Символическая ссылка","Другой том","Особый файл","Только в облаке","Повторный путь","Корзина","История версий"]
        return self(en[k.rawValue],r[k.rawValue])
    }
}
extension Kind {
    var color: Color { Color(red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255) }
}
func clipboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text,forType:.string)
}
enum Panel: Int, Identifiable {
    case skipped, info, help
    var id: Int { rawValue }
}

final class Browser: ObservableObject {
    @Published var language = Language(ru:UserDefaults.standard.string(forKey:"Interface") == "ru") {
        didSet { UserDefaults.standard.set(language.ru ? "ru" : "en",forKey:"Interface") }
    }
    @Published var panel: Panel?
    @Published var list = false
    @Published var options = MapOptions()
    @Published var appearance = 0
    @Published var snapshot: Snapshot?
    @Published var trail: [Entry] = [] {
        didSet {
            if oldValue.last?.path != trail.last?.path {
                watchFolder(trail.last?.path)
            }
        }
    }
    @Published var space: Space?
    @Published var scanning = false
    @Published var details = Count()
    @Published var progressPath = ""
    @Published var message = ""
    @Published var path = "/"
    @Published var live = false
    @Published var volumes: [URL] = []
    @Published var picked: Entry?
    weak var hovered: Entry?
    var selected: Entry? { list ? picked : hovered }
    var folder: Entry? { trail.last }
    private var scan: DiskScan?
    private var watch: ChangeStream?
    private var local: DirectoryWatch?
    private func watchFolder(_ path: String?) {
        local = nil
        guard let path = path else { return }
        local = DirectoryWatch(path) { [weak self] in
            guard let self = self, let folder = self.folder, folder.path == path else { return }
            self.record([path])
        }
    }
    private let queue = DispatchQueue(label:"MikeView.scan",qos:.userInitiated)
    private var pending = Set<String>()
    private var full = false, patching = false, scheduled = false, began = false
    var preview: String? { CommandLine.arguments.contains("--smoke-test") ? ProcessInfo.processInfo.environment["MIKEVIEW_FIXTURE"] : nil }
    var ru: Bool { language.ru }

    func launch() {
        guard !began else { return }
        began = true
        if preview != nil { setbuf(stdout,nil) }
        volumesChanged()
        start(preview ?? "/")
    }
    func volumesChanged() {
        volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys:nil,options:.skipHiddenVolumes) ?? [])
            .filter { $0.path.hasPrefix("/Volumes/") }
    }
    func start(_ request: String) {
        let root = URL(fileURLWithPath:request,isDirectory:true).resolvingSymlinksInPath().path
        scan?.cancel()
        let job = DiskScan()
        scan = job; watch = nil
        message = ""; panel = nil; path = root
        pending.removeAll(); full = false; patching = false
        scanning = true; details = Count(); progressPath = root
        picked = nil; hovered = nil; trail = []
        let old = snapshot
        snapshot = nil; space = nil
        watch = ChangeStream(root) { [weak self,weak job] paths,lost in
            guard let self = self, let job = job, self.scan === job else { return }
            self.record(paths,lost)
        }
        live = watch?.running == true
        if preview != nil { print("Preview watcher",live,root) }
        queue.async { [weak self] in
            withExtendedLifetime(old) {}
            let disk = Space(root)
            DispatchQueue.main.async { if self?.scan === job { self?.space = disk } }
            let result = Result { try job.run(root) { count, dir in
                DispatchQueue.main.async {
                    guard let self = self, self.scan === job, self.scanning else { return }
                    self.details = count; self.progressPath = dir
                }
            }}
            let finalSpace = Space(root)
            DispatchQueue.main.async {
                guard let self = self, self.scan === job else { return }
                self.space = finalSpace ?? disk
                self.scanning = false
                switch result {
                case .success(let s):
                    self.details = s.count
                    self.snapshot = s; self.trail = [s.root]
                    self.process()
                case .failure(let error):
                    self.watch = nil; self.scan = nil
                    if case ScanError.unreadable(let exclusion) = error {
                        self.message = self.language.reason(exclusion.reason) + " · " + exclusion.path
                    } else { self.message = self.language("Scan stopped","Сканирование остановлено") }
                }
            }
        }
    }
    func stop() {
        guard scanning else { return }
        scan?.cancel(); scan = nil; watch = nil; scanning = false
        message = language("Scan stopped","Сканирование остановлено")
    }
    func record(_ paths: [String], _ lost: Bool = false) {
        if preview != nil { print("Preview changes",paths.prefix(4),lost) }
        if lost || paths.count + pending.count > 50_000 {
            full = true; pending.removeAll()
        } else if !full { pending.formUnion(paths) }
        guard !scheduled, !scanning, !patching else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.16) { [weak self] in
            self?.scheduled = false; self?.process()
        }
    }
    private func process() {
        guard !scanning, !patching, !pending.isEmpty || full, let current = snapshot, let identity = scan else { return }
        let changed = pending, all = full
        pending = []; full = false; patching = true
        queue.async { [weak self] in
            let revised = current.excludingStale(changed,full:all)
            let space = Space(current.root.path)
            DispatchQueue.main.async {
                guard let self = self, self.scan === identity else { return }
                self.patching = false
                guard let s = revised else {
                    self.watch = nil; self.trail = []; self.snapshot = nil; self.space = nil
                    self.message = self.language("Folder unavailable","Папка недоступна"); return
                }
                if self.preview != nil { print("Snapshot after event",s.count.files) }
                if s.root !== current.root {
                    var route = [s.root]
                    for old in self.trail.dropFirst() {
                        guard let dir = route.last?.children.first(where: { $0.name == old.name && $0.identity == old.identity }) else { break }
                        route.append(dir)
                    }
                    if self.folder !== route.last { self.picked = nil; self.hovered = nil }
                    self.trail = route; self.snapshot = s; self.details = s.count
                }
                if self.space?.free != space?.free { self.space = space }
                self.process()
            }
        }
    }
    func check(_ e: Entry, warn: Bool = true) -> FileMeta? {
        let value = e.current()
        if value == nil || (!e.folder && (value?.logical != e.logical || value?.allocated != e.allocated)) {
            record([e.path])
            if value == nil && warn {
                message = language("File no longer available","Файл больше недоступен") + " · " + e.path
            }
        }
        return value
    }
    func reveal(_ e: Entry) {
        guard check(e) != nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:e.path,isDirectory:e.folder)])
    }
    func select(_ e: Entry, zoom: Bool = false) {
        if zoom || !e.leaf { self.zoom(e) } else { reveal(e) }
    }
    func zoom(_ e: Entry) {
        guard check(e) != nil else { return }
        let target = e.folder ? e.path : e.base
        guard let root = snapshot?.root else { return }
        var route = [root]
        if target != root.path {
            let suffix = target.dropFirst(root.path.count)
            for name in suffix.split(separator:"/") {
                guard let dir = route.last?.children.first(where: { $0.folder && $0.name == name }) else { return }
                route.append(dir)
            }
        }
        picked = nil; hovered = nil; trail = route
    }
    func up() { if trail.count > 1 { picked = nil; hovered = nil; trail.removeLast() } }
    func open() {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true; dialog.canChooseFiles = false
        dialog.canCreateDirectories = false; dialog.allowsMultipleSelection = false
        if dialog.runModal() == .OK, let url = dialog.url { start(url.path) }
    }
    func active() {
        volumesChanged()
        guard let folder = folder else { return }
        record([folder.path],!live)
    }
}
