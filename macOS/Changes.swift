import Foundation
import CoreServices
import Darwin

// Keep the event stream on the main queue. Install it before beginning the scan,
// so removing an item during a long scan cannot leave it on the final map.
final class ChangeStream {
    private var stream: FSEventStreamRef?
    private let handler: ([String],Bool) -> Void
    init(_ path: String, _ change: @escaping ([String],Bool) -> Void) {
        handler = change
        var context = FSEventStreamContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),
                                            retain:nil,release:nil,copyDescription:nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        stream = FSEventStreamCreate(nil,{ _,context,count,paths,flags,_ in
            guard let context = context else { return }
            let owner = Unmanaged<ChangeStream>.fromOpaque(context).takeUnretainedValue()
            let strings = paths.assumingMemoryBound(to:UnsafePointer<CChar>.self)
            var dirty = [String]()
            var lost = false
            for i in 0..<count {
                let f = flags[i]
                if f & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged |
                              kFSEventStreamEventFlagUnmount) != 0 { lost = true }
                let changes = UInt32(kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed |
                                     kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemCreated |
                                     kFSEventStreamEventFlagItemInodeMetaMod)
                if f & changes != 0 {
                    dirty.append(String(cString:strings[i]))
                    if dirty.count == 4096 { lost = true; break }
                }
            }
            if !dirty.isEmpty || lost { owner.handler(dirty,lost) }
        },&context,[path] as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.45,flags)
        if let s = stream {
            FSEventStreamSetDispatchQueue(s,DispatchQueue.main)
            if !FSEventStreamStart(s) {
                FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil
            }
        }
    }
    var running: Bool { stream != nil }
    deinit {
        if let s = stream {
            FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        }
    }
}

private final class Pending {
    var targets = [String:Pending]()
    var check = false, children = false
    func include(_ relative: Substring) {
        var node = self
        for part in relative.split(separator:"/") {
            let key = String(part)
            if let next = node.targets[key] { node = next }
            else { let child = Pending(); node.targets[key] = child; node = child }
        }
        node.check = true; node.children = true
    }
}
extension Snapshot {
    // Rebuild only affected ancestors. A previous frame can safely retain the old tree.
    // Brand-new names are picked up by Refresh, never guessed from a rename event.
    func excludingStale(_ changed: Set<String>, full: Bool = false) -> Snapshot? {
        let start = root.path
        let prefix = start == "/" ? "/" : start + "/"
        let data = "/System/Volumes/Data"
        let pending = Pending()
        pending.check = true
        let childCheck = Pending()
        childCheck.check = true
        for raw in changed {
            var path = raw
            if !start.hasPrefix(data+"/") && start != data && path.hasPrefix(data+"/") {
                path = String(path.dropFirst(data.count))
            }
            // Foundation commonly returns /var/... while FSEvents reports /private/var/...
            // Restrict alias translation to known system aliases and the chosen scan root.
            if path.hasPrefix("/private/") && (prefix.hasPrefix("/var/") || prefix.hasPrefix("/tmp/") || prefix.hasPrefix("/etc/")) {
                path = String(path.dropFirst("/private".count))
            } else if (start == "/" || start.hasPrefix("/private/")) &&
                        (path.hasPrefix("/var/") || path.hasPrefix("/tmp/") || path.hasPrefix("/etc/")) {
                path = "/private" + path
            }
            if path == start { pending.children = true }
            if path.hasPrefix(prefix) { pending.include(path.dropFirst(prefix.count)) }
        }
        var totals = count
        func subtract(_ e: Entry) {
            if e.folder {
                totals.folders -= 1
                e.children.forEach(subtract)
            } else {
                totals.files -= 1
                if e.sharing == .hardLink { totals.links -= 1 }
                if e.sharing == .clone { totals.clones -= 1 }
            }
        }
        func patch(_ e: Entry, _ pending: Pending?) -> Entry? {
            if full || pending?.check == true {
                guard let m = e.current() else { subtract(e); return nil }
                if !e.folder && (m.logical != e.logical || m.allocated != e.allocated) {
                    return Entry(e.base,e.name,m,e.sharing == .clone ? .unique : e.sharing)
                }
            }
            guard e.folder, full || pending?.children == true || pending?.targets.isEmpty == false else { return e }
            var children: [Entry]?
            for (i,c) in e.children.enumerated() {
                let target = pending?.targets[c.name] ?? (pending?.children == true ? childCheck : nil)
                let next = (full || target != nil) ? patch(c,target) : c
                if next !== c && children == nil { children = Array(e.children.prefix(i)) }
                if children != nil, let next = next { children?.append(next) }
            }
            guard let items = children else { return e }
            return Entry(e.base,e.name,e.identity,items)
        }
        guard let updated = patch(root,pending) else { return nil }
        return Snapshot(root:updated,skips:skips,count:totals,seconds:seconds)
    }
}

// File events can be delayed or coalesced. Also watch the displayed directory
// itself for unlinks and renames without polling its children.
final class DirectoryWatch {
    private let source: DispatchSourceFileSystemObject
    init?(_ path: String, onChange: @escaping () -> Void) {
        let fd = open(path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,
                    eventMask:[.write,.rename,.delete,.revoke],queue:.main)
        source = src
        src.setEventHandler(handler:onChange)
        src.setCancelHandler { close(fd) }
        src.resume()
    }
    deinit { source.cancel() }
}
