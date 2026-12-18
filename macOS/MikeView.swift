import SwiftUI
import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main
struct MikeView: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Browser()
    var body: some Scene {
        WindowGroup("MikeView") {
            MainPane(model:model).frame(minWidth:840,minHeight:520)
                .preferredColorScheme(model.appearance == 0 ? nil : (model.appearance == 1 ? .light : .dark))
                .environment(\.locale,Locale(identifier:model.ru ? "ru_RU" : "en_US"))
        }.commands { Menus(b:model) }
    }
}
struct Menus: Commands {
    @ObservedObject var b: Browser
    var t: Language { b.language }
    var body: some Commands {
        CommandGroup(replacing:.newItem) {
            Button(t("Open Folder…","Открыть папку…")) { b.open() }.keyboardShortcut("o")
            Menu(t("Scan Volume","Сканировать диск")) {
                Button(t("Startup Disk","Загрузочный диск")) { b.start("/") }
                ForEach(b.volumes,id:\.self) { url in Button(url.lastPathComponent) { b.start(url.path) } }
            }
            Button(t("Refresh","Обновить")) { b.start(b.path) }.keyboardShortcut("r")
            Button(t("Stop Scan","Остановить сканирование")) { b.stop() }.keyboardShortcut(".").disabled(!b.scanning)
            Divider()
            Button(t("Show in Finder","Показать в Finder")) { if let e = b.selected { b.reveal(e) } }.keyboardShortcut("j")
            Button(t("Drive Information…","Сведения о диске…")) { b.panel = .info }.keyboardShortcut("i")
            Button(t("Skipped…","Пропущено…")) { b.panel = .skipped }.disabled(b.snapshot == nil)
        }
        CommandGroup(before:.toolbar) {
            Button(t("Map","Карта")) { b.list = false }.keyboardShortcut("1")
            Button(t("List","Список")) { b.list = true }.keyboardShortcut("2")
            Divider()
            Toggle(t("Folder Labels","Названия папок"),isOn:$b.options.labels)
            Toggle(t("Colors by File Type","Цвета по типу файлов"),isOn:$b.options.colors)
            Menu(t("Highlight by Type","Выделить по типу")) {
                Button(t("All Types","Все типы")) { b.options.highlight = nil }.keyboardShortcut("0")
                ForEach(Kind.allCases,id:\.self) { k in Button(t.type(k)) { b.options.highlight = k } }
            }
            Picker(t("Relief","Рельеф"),selection:$b.options.relief) {
                Text(t("Flat","Плоский")).tag(0); Text(t("Soft","Слабый")).tag(1)
                Text(t("Normal","Обычный")).tag(2); Text(t("Strong","Сильный")).tag(3)
            }.pickerStyle(.menu)
            Picker(t("Appearance","Оформление"),selection:$b.appearance) {
                Text(t("System","Системное")).tag(0); Text(t("Light","Светлое")).tag(1); Text(t("Dark","Тёмное")).tag(2)
            }.pickerStyle(.menu)
            Picker(t("Language","Язык"),selection:$b.language.ru) {
                Text("English").tag(false); Text("Русский").tag(true)
            }.pickerStyle(.menu)
        }
        CommandMenu(t("Go","Переход")) {
            Button(t("Enclosing Folder","На уровень вверх")) { b.up() }.keyboardShortcut(.upArrow).disabled(b.trail.count < 2)
            Button(t("Scan Root","К корню сканирования")) { if let r = b.trail.first { b.zoom(r) } }.keyboardShortcut("/")
            Button(t("Zoom to Folder","Открыть папку на карте")) { if let e = b.selected { b.zoom(e) } }
        }
        CommandGroup(replacing:.help) {
            Button(t("Using MikeView","Как пользоваться MikeView")) { b.panel = .help }.keyboardShortcut("?",modifiers:[.command,.shift])
        }
    }
}
struct MainPane: View {
    @ObservedObject var model: Browser
    @State private var keys: Any?
    var t: Language { model.language }
    var body: some View {
        VStack(spacing:0) {
            Header(b:model)
            Divider()
            if !model.message.isEmpty {
                HStack {
                    Image(systemName:"exclamationmark.circle").foregroundColor(.orange)
                    Text(verbatim:model.message).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button { model.message = "" } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                }.padding(10).background(Color.orange.opacity(0.08))
            }
            if model.scanning { scanning }
            else if let folder = model.folder, model.list { FileRows(b:model,folder:folder).id(folder.id) }
            else if let folder = model.folder, folder.charge > 0 { DiskMap(browser:model,folder:folder) }
            else {
                VStack(spacing:14) {
                    Image(systemName:"folder").font(.system(size:36,weight:.light)).foregroundColor(.secondary)
                    if model.folder != nil {
                        Text(t("No allocated files in this folder.","В этой папке нет файлов, занимающих место."))
                        Button(t("Show List","Показать список")) { model.list = true }
                    } else { Button(t("Open Folder…","Открыть папку…")) { model.open() } }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .onDrop(of:[UTType.fileURL.identifier],isTargeted:nil) { providers in
            guard let first = providers.first else { return false }
            first.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil) { value,_ in
                guard let data = value as? Data, let url = URL(dataRepresentation:data,relativeTo:nil),
                      url.isFileURL, (try? url.resourceValues(forKeys:[.isDirectoryKey]))?.isDirectory == true else { return }
                DispatchQueue.main.async { model.start(url.path) }
            }
            return true
        }
        .sheet(item:$model.panel) { what in
            if what == .skipped { SkipView(b:model) } else { Information(b:model,help:what == .help) }
        }
        .onAppear {
            model.launch()
            if keys == nil {
                keys = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { e in
                    guard model.panel == nil, NSApp.keyWindow?.attachedSheet == nil, !(NSApp.keyWindow is NSPanel) else { return e }
                    if e.modifierFlags.contains(.command) && e.charactersIgnoringModifiers == "c", let picked = model.selected {
                        clipboard(picked.path); return nil
                    }
                    guard e.modifierFlags.intersection([.command,.option,.control]).isEmpty else { return e }
                    switch e.keyCode {
                    case 53 where model.scanning: model.stop()
                    case 48: model.list.toggle()
                    case 51: model.up()
                    case 36 where model.list: if let item = model.picked { model.select(item) }
                    default: return e
                    }
                    return nil
                }
            }
        }
        .onDisappear { if let k = keys { NSEvent.removeMonitor(k); keys = nil } }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in model.active() }
    }
    private var scanning: some View {
        VStack(spacing:16) {
            ProgressView().controlSize(.large)
            Text(t("Scanning","Сканирование")).font(.title2.weight(.semibold))
            Text(t("Files: ","Файлов: ") + String(model.details.files) + t("     Folders: ","     Папок: ") + String(model.details.folders))
                .monospacedDigit()
            Text(verbatim:model.progressPath).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth:580)
            Button(t("Stop","Остановить")) { model.stop() }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
private struct Header: View {
    @ObservedObject var b: Browser
    var t: Language { b.language }
    var body: some View {
        VStack(spacing:12) {
            HStack(spacing:12) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:36,height:36)
                VStack(alignment:.leading,spacing:1) {
                    Text("MikeView").font(.system(size:17,weight:.bold))
                    Text("2.0  BETA").font(.system(size:9,weight:.bold)).tracking(1).foregroundColor(.secondary)
                }
                Divider().frame(height:30)
                if let s = b.space {
                    HStack(spacing:9) {
                        Image(systemName:"internaldrive.fill").foregroundColor(.accentColor)
                        Text(verbatim:s.volume).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        Text(t("Used: ","Занято: ") + t.amount(s.used)).fixedSize()
                        Text(t("Free: ","Свободно: ") + t.amount(s.free)).foregroundColor(.secondary).fixedSize()
                    }.monospacedDigit().help(t("Capacity: ","Ёмкость: ") + t.amount(s.capacity))
                }
                Spacer(minLength:4)
                Button(t("Skipped: ","Пропущено: ") + String(b.details.skipped)) { b.panel = .skipped }
                    .buttonStyle(.borderless).disabled(b.snapshot == nil).fixedSize()
                Button { b.panel = .info } label: { Image(systemName:"info.circle").font(.title3) }
                    .buttonStyle(.plain).help(t("Drive Information","Сведения о диске"))
                Menu {
                    Button("English") { b.language.ru = false }
                    Button("Русский") { b.language.ru = true }
                } label: { Text(b.ru ? "RU" : "EN") }.fixedSize().help(t("Language","Язык"))
            }
            HStack(spacing:10) {
                Button { b.open() } label: { Image(systemName:"folder.badge.plus") }.help(t("Open Folder","Открыть папку"))
                Button { b.up() } label: { Image(systemName:"arrow.up") }.disabled(b.trail.count < 2).help(t("Up","Вверх"))
                Button { if b.scanning { b.stop() } else { b.start(b.path) } } label: {
                    Image(systemName:b.scanning ? "stop.fill" : "arrow.clockwise")
                }.help(b.scanning ? t("Stop","Стоп") : t("Refresh","Обновить"))
                let current = b.folder?.path ?? b.path
                Text(verbatim:current).font(.system(size:13,weight:.medium)).lineLimit(1)
                    .truncationMode(.middle).help(current).textSelection(.enabled)
                Spacer(minLength:0)
                if b.snapshot != nil {
                    Text(t("Files: ","Файлов: ") + String(b.details.files)).foregroundColor(.secondary).monospacedDigit()
                }
                Menu {
                    Button(t("All Types","Все типы")) { b.options.highlight = nil }
                    ForEach(Kind.allCases,id:\.self) { k in Button(t.type(k)) { b.options.highlight = k } }
                } label: {
                    HStack {
                        if let k = b.options.highlight { Circle().fill(k.color).frame(width:8,height:8) }
                        Text(b.options.highlight.map(t.type) ?? t("All Types","Все типы"))
                    }
                }.fixedSize().disabled(b.list)
                Picker("",selection:$b.list) {
                    Text(t("Map","Карта")).tag(false); Text(t("List","Список")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:142)
            }
        }.padding(.horizontal,16).padding(.vertical,12).background(.bar)
    }
}
