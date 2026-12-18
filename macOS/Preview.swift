import AppKit

// Invoked by the build's graphical smoke test on a synthetic fixture only.
private var capturing = false
func capturePreview(_ browser: Browser, _ frame: Frame) {
    guard !capturing, let target = ProcessInfo.processInfo.environment["MIKEVIEW_PREVIEW"] else { return }
    capturing = true
    DispatchQueue.main.asyncAfter(deadline:.now()+0.75) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView, frame.tiles.count >= 20,
              browser.details.files >= 40, browser.space != nil else { exit(4) }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(5) }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        guard let data = bitmap.representation(using:.png,properties:[:]) else { exit(6) }
        do { try data.write(to:URL(fileURLWithPath:target)) } catch { exit(7) }
        print("PASS SwiftUI launched, \(browser.details.files) files and \(frame.tiles.count) tiles")
        exit(0)
    }
}
