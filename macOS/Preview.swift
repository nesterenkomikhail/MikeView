import AppKit

// Graphical regression test. The external fixture driver owns all test files.
// No live file is deleted by MikeView, including in test mode.
private var capturedFiles: Int?
private var snapshotInProgress = false
private func surface(_ v: NSView) -> Tracking.Surface? {
    if let hit = v as? Tracking.Surface { return hit }
    for child in v.subviews {
        if let hit = surface(child) { return hit }
    }
    return nil
}
func capturePreview(_ browser: Browser, _ frame: Frame) {
    guard !snapshotInProgress, let target = ProcessInfo.processInfo.environment["MIKEVIEW_PREVIEW"] else { return }
    snapshotInProgress = true
    DispatchQueue.main.asyncAfter(deadline:.now()+0.75) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView, frame.tiles.count >= 20,
              browser.details.files >= 40, browser.space != nil else { exit(4) }
        view.layoutSubtreeIfNeeded()
        guard let tracking = surface(view), let input = tracking.input,
              abs(tracking.bounds.width-frame.size.width) < 1,
              abs(tracking.bounds.height-frame.size.height) < 1 else { exit(8) }
        let visible = frame.tiles.filter { !$0.entry.folder && $0.rect.width > 20 && $0.rect.height > 20 }
        var checked = 0
        for tile in visible.prefix(32) {
            let p = CGPoint(x:tile.rect.midX,y:tile.rect.midY)
            if frame.hit(p)?.label == true { continue }
            input.move(p)
            guard browser.hovered === tile.entry, browser.hovered?.current()?.logical == tile.entry.logical else { exit(9) }
            checked += 1
        }
        guard checked >= 5 else { exit(10) }
        input.move(nil)
        if let before = capturedFiles {
            guard browser.details.files == before-1, frame.tiles.count == before-1,
                  !frame.tiles.contains(where: { $0.entry.name == "Remove during preview.mov" }) else { exit(11) }
            print("PASS SwiftUI map and file count after removal, \(frame.tiles.count) remaining tiles")
            exit(0)
        }
        guard frame.tiles.contains(where: { $0.entry.name == "Remove during preview.mov" }),
              frame.tiles.count == browser.details.files else { exit(12) }
        print("PASS SwiftUI launched, \(browser.details.files) files and \(frame.tiles.count) tiles, \(checked) pointer checks")
        capturedFiles = browser.details.files
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(5) }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        guard let data = bitmap.representation(using:.png,properties:[:]) else { exit(6) }
        snapshotInProgress = false
        do { try data.write(to:URL(fileURLWithPath:target),options:.atomic) } catch { exit(7) }
    }
}
