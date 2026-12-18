import Foundation
import Darwin

@main
struct Checks {
    static func main() throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("MikeView-\(UUID().uuidString)")
        try fm.createDirectory(at:home,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:home) }
        let root = home.resolvingSymlinksInPath().path
        let originals = ["Фотографии/IMG_0001.jpg": 3_155_391, "Ещё/IMG_0001.jpg":11_117,
                         "Видеозапись №1 🎬.mov":8_811_932, "A # % & B.pdf": 90_137,
                         "План.docx": 521, "empty":0, "Test.app/Contents/MacOS/Example":21_024]
        for (file,size) in originals {
            let url = home.appendingPathComponent(file)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(repeating:0xA7,count:size).write(to:url)
        }
        let doc = root + "/План.docx"
        try fm.linkItem(atPath:doc,toPath:root+"/link.docx")
        try fm.createSymbolicLink(atPath:root+"/loop",withDestinationPath:root)
        for directory in [".Trash",".Trashes",".DocumentRevisions-V100"] {
            try fm.createDirectory(atPath:root+"/"+directory,withIntermediateDirectories:true)
            try Data(repeating:9,count:16_001).write(to:home.appendingPathComponent(directory+"/deleted.jpg"))
        }
        let sparse = root+"/sparse.img"
        let fd = open(sparse,O_CREAT|O_RDWR,0o600)
        precondition(fd >= 0)
        precondition(ftruncate(fd,2_000_000_000_000) == 0)
        close(fd)
        let result = try DiskScan().run(root)
        let plain = try DiskScan(bulk:false).run(root)
        print("Read \(result.count.bulkFiles) files via getattrlistbulk, \(result.count.statFiles) via stat")
        precondition(result.count.bulkFiles == originals.count+2,"Metadata fast path not used")
        precondition(result.count.files == originals.count+2 && result.count.links == 1,"Duplicate accounting")
        precondition(result.skips.count == 4 && result.skips.filter{$0.reason == .trash}.count == 2)
        precondition(result.root.charge == plain.root.charge && result.root.logical == plain.root.logical)
        precondition(result.root.charge < 16_000_000 && result.root.logical > 2_000_000_000_000)
        func verify(_ item: Entry) {
            if item.folder { item.children.forEach(verify); return }
            guard let m = item.current() else { fatalError("File identity mismatch \(item.name)") }
            let relative = String(item.path.dropFirst(root.count+1))
            if let size = originals[relative] { precondition(item.logical == size,"Unexpected logical size for \(relative)") }
            precondition(m.logical == item.logical && m.allocated == item.allocated,"Mismatch with lstat \(relative)")
        }
        verify(result.root)
        print("PASS exact bytes, sparse 2 TB, Unicode, duplicate names, app, hard link, trash and symlink")
        let tileSize = CGSize(width:870,height:512)
        for scale: CGFloat in [1,2] {
            var options = MapOptions()
            options.labels = false
            let frame = Painter(tileSize,scale,options).draw(result.root)!
            precondition(frame.tiles.count >= 4)
            for tile in frame.tiles {
                let p = CGPoint(x:tile.rect.midX,y:tile.rect.midY)
                precondition(frame.hit(p)?.entry === tile.entry, "Hit testing mismatch")
                precondition(tile.entry.current() != nil && tile.entry.charge > 0)
            }
            precondition(frame.hit(CGPoint(x:-1,y:0)) == nil && frame.hit(CGPoint(x:870,y:1)) == nil)
        }
        print("PASS 1x and Retina map hit tests")
        let old = result.root.children.first{$0.name == "A # % & B.pdf"}!
        try fm.moveItem(atPath:old.path,toPath:root+"/renamed.pdf")
        precondition(old.current() == nil)
        try Data([1]).write(to:URL(fileURLWithPath:old.path))
        precondition(old.current() == nil,"Replaced file must not be revealed")
        let patched = result.excludingStale([old.path])!
        precondition(patched.count.files == result.count.files-1 && patched.root.charge == result.root.charge-old.charge)
        precondition(!patched.root.children.contains { $0.name == old.name })
        let movie = patched.root.children.first { $0.name.hasSuffix(".mov") }!
        var removed = false, noticed = false
        let local = DirectoryWatch(root) {
            let update = patched.excludingStale([root])!
            noticed = !update.root.children.contains { $0.name == movie.name } && update.root.charge < patched.root.charge
        }
        precondition(local != nil)
        let monitor = ChangeStream(root) { paths, lost in
            print("FSEvents received",paths.count,"changes, drop flag",lost)
            if paths.contains(where: { $0.hasSuffix(movie.name) }) {
                let updated = patched.excludingStale(Set(paths),full:lost)!
                removed = !updated.root.children.contains { $0.name == movie.name } && updated.root.charge < patched.root.charge
            }
        }
        precondition(monitor.running)
        try fm.removeItem(atPath:movie.path)
        let deadline = Date().addingTimeInterval(10)
        while (!removed || !noticed) && Date() < deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.1))
        }
        withExtendedLifetime(local) { precondition(noticed,"Missing directory unlink event") }
        withExtendedLifetime(monitor) { precondition(removed,"Live deletion event not applied") }
        print("PASS live removal via FSEvents and directory watch including parent totals")
        let nested = patched.root.children.first { $0.name == "Ещё" }!
        let photo = nested.children.first!
        try fm.removeItem(atPath:photo.path)
        let trimmed = patched.excludingStale(["/System/Volumes/Data" + photo.path, movie.path])!
        precondition(trimmed.root.charge == patched.root.charge - photo.charge - movie.charge)
        precondition(trimmed.root.children.first { $0.name == nested.name }?.children.count == 0)
        print("PASS nested photo removal under Data alias")
        let cancel = DiskScan()
        cancel.cancel()
        do { _ = try cancel.run(root); fatalError("Cancelled") } catch ScanError.stopped {}
        let room = Space(root)!
        precondition(room.used >= 0 && room.free + room.used == room.capacity)
        print("PASS removed and replaced files, cancellation, space from volume")
        let copies = root+"/copies"
        try fm.createDirectory(atPath:copies,withIntermediateDirectories:true)
        try Data(repeating:2,count:128_123).write(to:URL(fileURLWithPath:copies+"/a"))
        if clonefile(copies+"/a",copies+"/b",0) == 0 {
            let x = try DiskScan().run(copies)
            print("APFS clone pairs recognized: \(x.count.clones)")
            precondition(x.count.clones == 1 && x.root.charge == x.root.children[0].allocated, "Complete APFS clone")
        }
        let many = root+"/many"
        try fm.createDirectory(atPath:many,withIntermediateDirectories:true)
        for i in 0..<12000 {
            let f = open(many+"/photo_\(i).jpg",O_CREAT|O_WRONLY,0o600)
            precondition(f >= 0); close(f)
        }
        for bulk in [false,true,true,false] {
            let scan = try DiskScan(bulk:bulk).run(many)
            precondition(scan.count.files == 12000 && scan.skips.isEmpty)
            if bulk { precondition(scan.count.bulkFiles == 12000) }
            print("12,000 entries, bulk=\(bulk), \(scan.seconds) seconds")
        }
    }
}
