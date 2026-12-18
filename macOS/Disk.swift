import Foundation
import Darwin

struct Identity: Hashable {
    let device: dev_t
    let inode: UInt64
    init(_ dev: dev_t, _ number: UInt64) { device = dev; inode = number }
    init(_ s: stat) { self.init(s.st_dev, s.st_ino) }
}
struct Space {
    let volume: String
    let capacity: Int64
    let free: Int64
    var used: Int64 { capacity - free }
    init?(_ path: String) {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let v = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeNameKey])
        let root = v?.volume?.path ?? path
        volume = root == "/System/Volumes/Data" || root == "/" ? "/" : root
        guard let a = try? FileManager.default.attributesOfFileSystem(forPath: path),
              let all = (a[.systemSize] as? NSNumber)?.int64Value,
              let left = (a[.systemFreeSize] as? NSNumber)?.int64Value,
              all > 0, left >= 0, left <= all else { return nil }
        capacity = all
        free = left
    }
}
enum Reason: Int, CaseIterable {
    case denied, changed, busy, long, depth, error, symlink, otherVolume, special, cloud, duplicate, trash, history
    static func forError(_ code: Int32) -> Self {
        switch code {
        case EPERM, EACCES: return .denied
        case ENOENT, ENOTDIR, ESTALE: return .changed
        case EBUSY, EAGAIN: return .busy
        case ENAMETOOLONG: return .long
        case ELOOP: return .symlink
        default: return .error
        }
    }
}
struct Exclusion {
    let path: String
    let reason: Reason
    let code: Int32
    init(_ path: String, _ reason: Reason, _ code: Int32 = 0) {
        self.path = path; self.reason = reason; self.code = code
    }
}
enum Kind: Int, CaseIterable {
    case video, image, audio, document, other, archive, program, library, source, service
    var rgb: UInt32 {
        [0xF84D53,0xFF8A32,0xFACA29,0x83CC41,0x25B88A,0x15BBD6,0x3986F8,0x6256E7,0xAC59EB,0x949CA8][rawValue]
    }
    private static let types: [String:Kind] = {
        let groups: [String] = [
            "mp4 mov avi mkv webm m4v 3gp 3g2 wmv mpg mpeg mxf mts ts m2ts vob flv ogv divx asf m2v mpe m1v rmvb mjpeg h264 h265 hevc dav r3d braw dv qt",
            "jpg jpeg jfif jpe pjpeg png gif bmp tif tiff psd psb heic heif avif webp svg arw raw cr2 cr3 nef nrw dng orf raf rw2 pef srw jxl tga ico exr jp2 eps ai cdr indd idml afphoto afdesign xcf icns heifs heics pxm procreate",
            "mp3 wav wma flac aac ogg oga opus m4a ape aiff aif alac aifc amr mid midi ac3 dts m4b mp2 m4p dsf dff au caf wv aifc au ac3 snd",
            "pdf doc docx docm dot dotx xls xlsx xlsb xlsm ppt pptx pptm pps ppsx pot txt odt ods odp rtf csv tsv epub fb2 djvu md mobi azw azw3 pages numbers keynote one xps oxps eml msg pst ost key rtfd textbundle",
            "",
            "zip zipx rar 7z tar gz tgz bz bz2 xz lz lz4 zst txz cab iso vhd vhdx vmdk vdi img dmg bak tib tibx wim esd sparseimage sparsebundle xip cpio ipa",
            "exe com msi msix msixbundle msu msp appx appxbundle apk jar scr cpl run deb rpm appimage app pkg mpkg command xpc appex",
            "dll ocx ax lib pyd pdb so dylib a o obj class pyc node mui winmd wasm framework bundle dylib kext plugin",
            "c h cc cpp hpp cxx cs fs vb rs go java kt swift scala pas dpr py pyw pl rb php js mjs jsx tsx css scss html htm sql asm s ps1 psm1 cmd bat vbs sh lua r sln csproj vcxproj mm m swift metal xib storyboard xcconfig",
            "sys tmp temp log etl evtx evt dmp mdmp hdmp pf blf regtrans-ms log1 log2 cache chk sdb swap swp hiv efi cat inf plist crash ips trace asl ds_store vmem strings",
        ]
        var dict: [String:Kind] = [:]
        for (i, line) in groups.enumerated() {
            for ext in line.split(separator:" ") { dict[String(ext)] = Kind(rawValue:i) }
        }
        return dict
    }()
    static func type(_ name: String, _ executable: Bool) -> Self {
        if name == ".DS_Store" || name == "sleepimage" || name.hasPrefix("swapfile") ||
            name.hasPrefix("._") || name == "kernel" { return .service }
        if let dot = name.utf8.lastIndex(of: 46) {
            let suffix = name.utf8[name.utf8.index(after:dot)...]
            if suffix.count <= 24, let k = types[String(decoding:suffix,as:UTF8.self).lowercased()] { return k }
        }
        return executable ? .program : .other
    }
}
func joinPath(_ base: String, _ name: String) -> String {
    base == "/" ? "/" + name : (base.isEmpty ? name : base + "/" + name)
}
func exclusion(_ name: String, _ base: String) -> Reason? {
    switch name {
    case ".Trash", ".Trashes": return .trash
    case ".DocumentRevisions-V100", ".MobileBackups", ".TimeMachine", ".snapshots": return .history
    case "Data" where base == "/System/Volumes": return .duplicate
    default: return nil
    }
}
struct FileMeta {
    let id: Identity
    let logical: Int64
    let allocated: Int64
    let executable: Bool
    let links: UInt32
    let stream: UInt64
    init(_ s: stat, stream: UInt64 = 0) {
        self.init(id: Identity(s), logical: max(0,s.st_size), allocated: max(0,s.st_blocks) * 512,
                  executable: s.st_mode & 0o111 != 0, links: UInt32(s.st_nlink), stream: stream)
    }
    init(id: Identity, logical: Int64, allocated: Int64, executable: Bool, links: UInt32, stream: UInt64) {
        self.id = id; self.logical = logical; self.allocated = allocated
        self.executable = executable; self.links = links; self.stream = stream
    }
}
enum Sharing { case unique, hardLink, clone }
final class Entry: Identifiable {
    let base: String
    let name: String
    let identity: Identity
    let logical: Int64
    let allocated: Int64
    let charge: Int64
    let kind: Kind
    let sharing: Sharing
    let folder: Bool
    let package: Bool
    let children: [Entry]
    var path: String { joinPath(base, name) }
    var leaf: Bool { !folder || package }
    init(_ base: String, _ name: String, _ file: FileMeta, _ sharing: Sharing) {
        self.base = base; self.name = name; identity = file.id
        logical = file.logical; allocated = file.allocated; self.sharing = sharing
        charge = sharing == .unique ? file.allocated : 0
        kind = Kind.type(name, file.executable)
        folder = false; package = false; children = []
    }
    init(_ base: String, _ name: String, _ key: Identity, _ entries: [Entry]) {
        self.base = base; self.name = name; identity = key
        folder = true; sharing = .unique
        let lower = name.lowercased()
        package = !base.isEmpty && (lower.hasSuffix(".app") || lower.hasSuffix(".appex") || lower.hasSuffix(".xpc"))
        kind = package ? .program : .other
        var physical: Int64 = 0, length: Int64 = 0
        for e in entries {
            physical += e.charge
            if e.sharing != .hardLink {
                let (total,overflow) = length.addingReportingOverflow(e.logical)
                length = overflow ? Int64.max : total
            }
        }
        logical = length; allocated = physical; charge = physical
        children = entries.sorted { $0.charge > $1.charge }
    }
    // Never use the cached size or reveal a different file which reused this name.
    func current() -> FileMeta? {
        var s = stat()
        guard lstat(path, &s) == 0, Identity(s) == identity, s.st_flags & UInt32(SF_DATALESS) == 0,
              (s.st_mode & mode_t(S_IFMT)) == (folder ? mode_t(S_IFDIR) : mode_t(S_IFREG)) else { return nil }
        return FileMeta(s)
    }
}
struct Count {
    var files = 0, folders = 0, links = 0, clones = 0, bulkFiles = 0, statFiles = 0
    var skipped = 0
}
struct Snapshot {
    let root: Entry
    let skips: [Exclusion]
    let count: Count
    let seconds: Double
}
enum ScanError: Error { case stopped, unreadable(Exclusion) }

// The kernel packs attributes at four-byte boundaries, even for 64-bit sizes.
// Respect the bitmap on every record. An absent field consumes no bytes.
private struct Packed {
    let p: UnsafeRawPointer
    let end: Int
    var offset = 4
    mutating func take<T>(_ t: T.Type) -> T? {
        guard offset <= end - MemoryLayout<T>.size else { return nil }
        defer { offset += MemoryLayout<T>.size }
        return p.loadUnaligned(fromByteOffset:offset, as:T.self)
    }
    mutating func decode(_ parent: dev_t) -> (String, FileMeta?, Reason?, Int32)? {
        guard let fields = take(attribute_set_t.self) else { return nil }
        let c = fields.commonattr, f = fields.fileattr
        let err = c & UInt32(ATTR_CMN_ERROR) == 0 ? 0 : (take(Int32.self) ?? EIO)
        let start = offset
        guard c & UInt32(ATTR_CMN_NAME) != 0, let ref = take(attrreference_t.self) else { return nil }
        let at = start + Int(ref.attr_dataoffset), n = Int(ref.attr_length)
        guard n > 1, at >= offset, at <= end - n, p.load(fromByteOffset:at+n-1, as:UInt8.self) == 0 else { return nil }
        let rawName = UnsafeRawBufferPointer(start:p.advanced(by:at), count:n-1)
        guard let name = String(bytes:rawName, encoding:.utf8), !name.utf8.contains(47),
              !name.utf8.contains(0), name != ".", name != ".." else { return nil }
        if err != 0 { return (name,nil,.forError(err),err) }
        let needed = UInt32(ATTR_CMN_OBJTYPE) | UInt32(ATTR_CMN_ACCESSMASK) | UInt32(ATTR_CMN_FLAGS) | UInt32(ATTR_CMN_FILEID)
        guard c & needed == needed, let type = take(UInt32.self), let mode = take(UInt32.self),
              let flags = take(UInt32.self), let inode = take(UInt64.self) else { return (name,nil,nil,0) }
        if flags & UInt32(SF_DATALESS) != 0 { return (name,nil,.cloud,0) }
        // Darwin vtype: VREG=1, VDIR=2, VLNK=5. Resolve directory mounts using fstatat.
        if type == 2 { return (name,nil,nil,0) }
        if type != 1 { return (name,nil,type == 5 ? .symlink : .special,0) }
        let needFile = UInt32(ATTR_FILE_LINKCOUNT) | UInt32(ATTR_FILE_ALLOCSIZE) | UInt32(ATTR_FILE_DATALENGTH)
        guard f & needFile == needFile, let links = take(UInt32.self), let used = take(Int64.self),
              let size = take(Int64.self), used >= 0, size >= 0, links != 0, inode != 0 else { return (name,nil,nil,0) }
        let stream = fields.forkattr & UInt32(ATTR_CMNEXT_CLONEID) != 0 ? (take(UInt64.self) ?? 0) : 0
        guard offset <= at else { return nil }
        let file = FileMeta(id:Identity(parent,inode), logical:size, allocated:used,
                            executable:mode & 0o111 != 0, links:links, stream:stream)
        return (name,file,nil,0)
    }
}

private struct StreamKey: Hashable {
    let identity: Identity
    let size: Int64
    let allocation: Int64
}
final class DiskScan {
    private let gate = NSLock()
    private var stopped = false
    private var directories = Set<Identity>(), links = Set<Identity>()
    private var streams = Set<StreamKey>()
    private var devices = Set<dev_t>()
    private var skipped = [Exclusion]()
    private var count = Count()
    private var lastTime: TimeInterval = 0
    private var progress: (Count, String) -> Void = { _,_ in }
    private var bufferPool = [UnsafeMutableRawPointer]()
    private let capacity = 64 * 1024
    private let bulk: Bool
    private let folderFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    init(bulk: Bool = true) { self.bulk = bulk }
    deinit { for p in bufferPool { p.deallocate() } }
    func cancel() { gate.lock(); stopped = true; gate.unlock() }
    private func tick(_ path: String) throws {
        gate.lock(); let stop = stopped; gate.unlock()
        if stop { throw ScanError.stopped }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastTime > 0.18 {
            lastTime = now
            count.skipped = skipped.count
            progress(count, path)
        }
    }
    func run(_ path: String, onProgress: @escaping (Count,String) -> Void = { _,_ in }) throws -> Snapshot {
        progress = onProgress
        defer {
            progress = { _,_ in }
            streams.removeAll(); directories.removeAll(); links.removeAll(); skipped.removeAll()
            bufferPool.forEach { $0.deallocate() }; bufferPool.removeAll()
        }
        let start = ProcessInfo.processInfo.systemUptime
        try tick(path)
        for part in path.split(separator:"/") {
            if let why = exclusion(String(part),"") { throw ScanError.unreadable(Exclusion(path,why)) }
        }
        let fd = open(path, folderFlags)
        guard fd >= 0 else { let e = errno; throw ScanError.unreadable(Exclusion(path,.forError(e),e)) }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd,&s) == 0 else { let e = errno; throw ScanError.unreadable(Exclusion(path,.forError(e),e)) }
        if s.st_flags & UInt32(SF_DATALESS) != 0 { throw ScanError.unreadable(Exclusion(path,.cloud)) }
        devices.insert(s.st_dev)
        if path == "/" {
            var data = stat()
            if lstat("/System/Volumes/Data",&data) == 0 { devices.insert(data.st_dev) }
        }
        directories.insert(Identity(s))
        count.folders = 1
        let root = try read(fd, "", path, Identity(s), 0)
        try tick(path)
        count.skipped = skipped.count
        if root.children.isEmpty, let err = skipped.first(where: { $0.path == path }) { throw ScanError.unreadable(err) }
        return Snapshot(root:root,skips:skipped,count:count,seconds:ProcessInfo.processInfo.systemUptime-start)
    }
    private func sharing(_ m: FileMeta) -> Sharing {
        if m.links > 1, !links.insert(m.id).inserted { count.links += 1; return .hardLink }
        if m.stream > 0 && m.stream != UInt64.max && m.allocated > 0 {
            let k = StreamKey(identity:Identity(m.id.device,m.stream),size:m.logical,allocation:m.allocated)
            if !streams.insert(k).inserted { count.clones += 1; return .clone }
        }
        return .unique
    }
    private func read(_ fd: Int32, _ base: String, _ name: String, _ key: Identity, _ depth: Int) throws -> Entry {
        let path = joinPath(base,name)
        try tick(path)
        var items = [Entry]()
        func fail(_ filename: String, _ e: Int32) {
            skipped.append(Exclusion(joinPath(path,filename),.forError(e),e))
        }
        func add(_ name: String, _ m: FileMeta) {
            count.files += 1
            items.append(Entry(path,name,m,sharing(m)))
        }
        func inspect(_ child: String) throws {
            var s = stat()
            guard fstatat(fd,child,&s,AT_SYMLINK_NOFOLLOW) == 0 else { fail(child,errno); return }
            let full = joinPath(path,child)
            if s.st_flags & UInt32(SF_DATALESS) != 0 { skipped.append(Exclusion(full,.cloud)); return }
            let type = s.st_mode & mode_t(S_IFMT)
            guard devices.contains(s.st_dev) else { skipped.append(Exclusion(full,.otherVolume)); return }
            if type == mode_t(S_IFREG) {
                count.statFiles += 1; add(child,FileMeta(s)); return
            }
            guard type == mode_t(S_IFDIR) else {
                skipped.append(Exclusion(full,type == mode_t(S_IFLNK) ? .symlink : .special)); return
            }
            if let why = exclusion(child,path) { skipped.append(Exclusion(full,why)); return }
            if depth >= 240 { skipped.append(Exclusion(full,.depth)); return }
            let sub = openat(fd,child,folderFlags)
            guard sub >= 0 else { fail(child,errno); return }
            defer { close(sub) }
            var real = stat()
            guard fstat(sub,&real) == 0, Identity(real) == Identity(s) else { fail(child,ESTALE); return }
            guard directories.insert(Identity(real)).inserted else { skipped.append(Exclusion(full,.duplicate)); return }
            count.folders += 1
            items.append(try read(sub,path,child,Identity(real),depth+1))
        }
        func fallback() throws {
            // Use an independent file description if a filesystem does not support bulk metadata.
            let fresh = openat(fd,".",folderFlags)
            guard fresh >= 0 else { let e = errno; skipped.append(Exclusion(path,.forError(e),e)); return }
            guard let dir = fdopendir(fresh) else { let e = errno; close(fresh); skipped.append(Exclusion(path,.forError(e),e)); return }
            defer { closedir(dir) }
            var index = 0
            while true {
                errno = 0
                guard let d = readdir(dir) else {
                    let e = errno
                    if e != 0 { skipped.append(Exclusion(path,.forError(e),e)) }
                    return
                }
                let length = Int(d.pointee.d_namlen)
                let child = withUnsafeBytes(of:&d.pointee.d_name) { String(bytes:$0.prefix(length),encoding:.utf8) }
                guard let child = child else { skipped.append(Exclusion(path,.error,EILSEQ)); continue }
                if child == "." || child == ".." { continue }
                index += 1
                if index & 255 == 0 { try tick(path) }
                try inspect(child)
            }
        }
        if bulk {
            let buf = bufferPool.popLast() ?? UnsafeMutableRawPointer.allocate(byteCount:capacity,alignment:8)
            defer { bufferPool.append(buf) }
            var a = attrlist()
            a.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            a.commonattr = UInt32(ATTR_CMN_RETURNED_ATTRS) | UInt32(ATTR_CMN_ERROR) | UInt32(ATTR_CMN_NAME)
            a.commonattr |= UInt32(ATTR_CMN_OBJTYPE) | UInt32(ATTR_CMN_ACCESSMASK) | UInt32(ATTR_CMN_FLAGS) | UInt32(ATTR_CMN_FILEID)
            a.fileattr = UInt32(ATTR_FILE_LINKCOUNT) | UInt32(ATTR_FILE_ALLOCSIZE) | UInt32(ATTR_FILE_DATALENGTH)
            a.forkattr = UInt32(ATTR_CMNEXT_CLONEID)
            var seen = false
            while true {
                let n = getattrlistbulk(fd,&a,buf,capacity,UInt64(FSOPT_ATTR_CMN_EXTENDED))
                if n == 0 { break }
                if n < 0 {
                    let e = errno
                    if e == EINTR { continue }
                    if !seen { try fallback() }
                    else { skipped.append(Exclusion(path,.forError(e),e)) }
                    break
                }
                seen = true
                var pos = 0
                for _ in 0..<n {
                    guard pos <= capacity - 4 else { skipped.append(Exclusion(path,.error,EIO)); break }
                    let p = UnsafeRawPointer(buf.advanced(by:pos))
                    let length = Int(p.loadUnaligned(as:UInt32.self))
                    guard length >= 24, length <= capacity-pos else { skipped.append(Exclusion(path,.error,EIO)); break }
                    pos += length
                    var record = Packed(p:p,end:length)
                    guard let (filename,file,reason,e) = record.decode(key.device) else {
                        skipped.append(Exclusion(path,.error,EILSEQ)); continue
                    }
                    if let why = reason { skipped.append(Exclusion(joinPath(path,filename),why,e)) }
                    else if let file = file { count.bulkFiles += 1; add(filename,file) }
                    else { try inspect(filename) }
                }
                try tick(path)
            }
        } else { try fallback() }
        return Entry(base,name,key,items)
    }
}
