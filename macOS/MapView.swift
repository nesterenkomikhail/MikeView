import Combine
import SwiftUI
import AppKit

// SwiftUI on Monterey has no continuous hover coordinates. This transparent
// tracking surface only forwards pointer events, all drawing lives in SwiftUI.
struct Tracking: NSViewRepresentable {
    let move: (CGPoint?) -> Void
    let press: (CGPoint,Bool) -> Void
    let menu: (CGPoint) -> Void
    final class Surface: NSView {
        var input: Tracking?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited,.inVisibleRect],
                                           owner:self,userInfo:nil))
        }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with:event) }
        override func mouseMoved(with event: NSEvent) { input?.move(convert(event.locationInWindow,from:nil)) }
        override func mouseExited(with event: NSEvent) { input?.move(nil) }
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { rightMouseDown(with:event); return }
            input?.press(convert(event.locationInWindow,from:nil), event.modifierFlags.contains(.command))
        }
        override func rightMouseDown(with event: NSEvent) { input?.menu(convert(event.locationInWindow,from:nil)) }
    }
    func makeNSView(context: Context) -> Surface { let s = Surface(); s.input = self; return s }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
}
private struct Request: Equatable {
    // Keep the exact immutable folder alongside its layout. On older SwiftUI
    // versions an onChange closure can still capture the previous view value.
    let folder: Entry
    let size: CGSize
    let scale: CGFloat
    let options: MapOptions
    static func == (lhs: Request, rhs: Request) -> Bool {
        lhs.folder === rhs.folder && lhs.size == rhs.size && lhs.scale == rhs.scale && lhs.options == rhs.options
    }
}
private struct Tip {
    let tile: Tile
    let length: Int64
    let disk: Int64
    var point: CGPoint
}
private final class Chart: ObservableObject {
    @Published var frame: Frame?
    @Published var tip: Tip?
    private let queue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInitiated; return q
    }()
    private var request: Request?
    private var offset = 0
    private var checking = false

    // A provider or a mounted volume can miss individual file events. Validate a
    // bounded rotating sample of the visible map off the main thread as a backstop.
    func verifyVisible(_ browser: Browser) {
        guard !checking, let f = frame, !f.tiles.isEmpty else { return }
        let count = min(512,f.tiles.count)
        let first = offset % f.tiles.count
        offset = (first+count) % f.tiles.count
        checking = true
        let key = request
        DispatchQueue.global(qos:.utility).async { [weak self,weak browser] in
            var stale = [String]()
            for i in 0..<count {
                let item = f.tiles[(first+i) % f.tiles.count].entry
                if item.current() == nil { stale.append(item.path) }
            }
            let missing = stale
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.checking = false
                if self.request == key && !missing.isEmpty {
                    if browser?.preview != nil { print("Missing during visible tile check",missing.count) }
                    browser?.record(missing)
                }
            }
        }
    }
    private var folderPath = ""
    func render(_ request: Request) {
        let entry = request.folder
        guard request != self.request else { return }
        let previous = self.request
        self.request = request; queue.cancelAllOperations()
        // Keep a complete, internally consistent frame until its successor is ready.
        // Metadata changes in other directories otherwise make the whole disk blink.
        if previous?.size != request.size || previous?.options != request.options ||
            previous?.scale != request.scale || folderPath != entry.path {
            tip = nil; frame = nil
        }
        folderPath = entry.path
        guard request.size.width > 0 && request.size.height > 0 else { return }
        let task = BlockOperation()
        task.addExecutionBlock { [weak self,weak task] in
            guard let task = task, !task.isCancelled else { return }
            let painter = Painter(request.size,request.scale,request.options,stop:{ task.isCancelled })
            let frame = painter.draw(entry)
            if task.isCancelled { return }
            DispatchQueue.main.async {
                if let self = self, request == self.request {
                    if CommandLine.arguments.contains("--smoke-test") {
                        print("Drawing completed",frame?.tiles.count ?? 0)
                    }
                    self.frame = frame
                    self.tip = nil
                }
            }
        }
        queue.addOperation(task)
    }
    func clear() { queue.cancelAllOperations(); request = nil; frame = nil; tip = nil }
    func hover(_ p: CGPoint?, _ browser: Browser) {
        guard let point = p, let hit = frame?.hit(point) else { tip = nil; browser.hovered = nil; return }
        if tip?.tile.entry === hit.entry { tip?.point = point; return }
        guard let m = browser.check(hit.entry,warn:false) else { tip = nil; browser.hovered = nil; return }
        let e = hit.entry
        browser.hovered = e
        tip = Tip(tile:hit,length:e.folder ? e.logical : m.logical,disk:e.folder ? e.allocated : m.allocated,point:point)
    }
}
private struct FloatingTip: View {
    let tip: Tip
    let size: CGSize
    let lang: Language
    @State private var measured = CGSize(width:400,height:110)
    private func origin(_ p: CGFloat,_ length: CGFloat,_ maxValue: CGFloat) -> CGFloat {
        max(6,min(maxValue-length-6,p+length+22 < maxValue ? p+16 : p-length-12))
    }
    var body: some View {
        let e = tip.tile.entry
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Circle().fill(e.kind.color).frame(width:9,height:9)
                Text(e.leaf ? lang.type(e.kind) : lang("Folder","Папка")).foregroundColor(.white.opacity(0.78))
            }.font(.caption.weight(.medium))
            Text(verbatim:e.path).font(.system(size:13,weight:.semibold)).textSelection(.disabled)
                .lineLimit(12).truncationMode(.middle).fixedSize(horizontal:false,vertical:true)
            Text(lang("Size: ","Размер: ") + lang.amount(tip.length) + "  ·  " + lang.exact(tip.length))
            Text(lang("On disk: ","На диске: ") + lang.amount(tip.disk) + "  ·  " + lang.exact(tip.disk))
        }
        .font(.system(size:12).monospacedDigit()).foregroundColor(.white)
        .padding(.horizontal,14).padding(.vertical,11)
        .frame(width:min(size.width-16,410),alignment:.leading)
        .background(RoundedRectangle(cornerRadius:11).fill(Color(red:0.045,green:0.077,blue:0.13).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius:11).stroke(Color.white.opacity(0.27)))
        .shadow(color:.black.opacity(0.28),radius:9,y:4)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { measured = proxy.size }.onChange(of:proxy.size) { measured = $0 }
        })
        .offset(x:origin(tip.point.x,measured.width,size.width),y:origin(tip.point.y,measured.height,size.height))
        .allowsHitTesting(false)
    }
}
struct DiskMap: View {
    @ObservedObject var browser: Browser
    let folder: Entry
    @Environment(\.displayScale) private var scale
    @StateObject private var chart = Chart()
    private func menu(_ item: Entry) {
        let lang = browser.language
        let m = NSMenu()
        final class Action: NSObject {
            let handler: () -> Void
            init(_ run: @escaping () -> Void) { handler = run }
            @objc func run() { handler() }
        }
        var actions = [Action]()
        func add(_ label: String, _ run: @escaping () -> Void) {
            let a = Action(run); actions.append(a)
            m.addItem(withTitle:label,action:#selector(Action.run),keyEquivalent:"").target = a
        }
        add(lang("Show in Finder","Показать в Finder")) { browser.reveal(item) }
        add(lang("Zoom to folder","Перейти в папку")) { browser.zoom(item) }
        add(lang("Copy path","Копировать путь")) { clipboard(item.path) }
        withExtendedLifetime(actions) { _ = m.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil) }
    }
    var body: some View {
        GeometryReader { proxy in
            let key = Request(folder:folder,size:proxy.size,scale:scale,options:browser.options)
            ZStack(alignment:.topLeading) {
                Color(red:0.05,green:0.085,blue:0.14)
                if let frame = chart.frame {
                    Image(decorative:frame.image,scale:1).resizable().interpolation(.none)
                        .frame(width:frame.size.width,height:frame.size.height)
                    ForEach(frame.labels.indices,id:\.self) { i in
                        let label = frame.labels[i]
                        HStack(spacing:5) {
                            Image(systemName:"folder.fill").font(.caption2)
                            Text(verbatim:label.entry.name).lineLimit(1).truncationMode(.middle)
                        }.font(.system(size:12,weight:.medium)).foregroundColor(.white)
                            .padding(.horizontal,6).frame(width:label.rect.width,height:label.rect.height)
                            .background(Color.black.opacity(0.7)).cornerRadius(6)
                            .offset(x:label.rect.minX,y:label.rect.minY)
                    }
                    Tracking(move:{ chart.hover($0,browser) },press:{ p, zoom in
                        if let tile = chart.frame?.hit(p) { chart.hover(nil,browser); browser.select(tile.entry,zoom:zoom) }
                    },menu:{ p in if let t = chart.frame?.hit(p) { menu(t.entry) } })
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    if let tip = chart.tip {
                        let box = tip.tile.rect
                        Rectangle().strokeBorder(.white,lineWidth:1.75).frame(width:box.width,height:box.height)
                            .offset(x:box.minX,y:box.minY).allowsHitTesting(false)
                        FloatingTip(tip:tip,size:frame.size,lang:browser.language)
                    }
                } else {
                    ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
            .clipped()
            .onAppear { chart.render(key) }
            .onChange(of:key) {
                if browser.preview != nil { print("Redrawing map for",browser.details.files) }
                browser.hovered = nil
                chart.render($0)
            }
            .onChange(of:chart.frame?.tiles.count) { count in
                if let n = count, n > 0, browser.preview != nil, let frame = chart.frame {
                    print("Rendered",n,"tiles")
                    capturePreview(browser,frame)
                }
            }
            .onReceive(Timer.publish(every:3,on:.main,in:.common).autoconnect()) { _ in
                if NSApp.isActive || browser.preview != nil { chart.verifyVisible(browser) }
            }
            .onReceive(NotificationCenter.default.publisher(for:NSWindow.didResignKeyNotification)) { _ in chart.hover(nil,browser) }
            .onDisappear { browser.hovered = nil; chart.clear() }
        }
    }
}
