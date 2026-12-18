import Foundation
import CoreGraphics

struct MapOptions: Hashable {
    var labels = true
    var colors = true
    var highlight: Kind? = nil
    var relief = 2
}

struct Tile {
    let entry: Entry
    let rect: CGRect
    var label: Bool { !entry.leaf }
}
struct Frame {
    let image: CGImage
    let size: CGSize
    let tiles: [Tile]
    let labels: [Tile]
    private let index: [Int32]
    init(_ image: CGImage, _ size: CGSize, _ tiles: [Tile], _ labels: [Tile], _ index: [Int32]) {
        self.image = image; self.size = size; self.tiles = tiles; self.labels = labels; self.index = index
    }
    // The pixel and identity arrays are written together. Never infer the tile
    // from a separately scaled or independently sorted list of files.
    func hit(_ p: CGPoint) -> Tile? {
        guard p.x >= 0 && p.y >= 0 && p.x < size.width && p.y < size.height else { return nil }
        if let t = labels.first(where: { $0.rect.contains(p) }) { return t }
        let x = min(image.width-1,Int(p.x * CGFloat(image.width)/size.width))
        let y = min(image.height-1,Int(p.y * CGFloat(image.height)/size.height))
        let i = Int(index[y * image.width + x])
        return i > 0 ? tiles[i-1] : nil
    }
}

final class Painter {
    private let width: Int, height: Int, size: CGSize, options: MapOptions
    private var pixels: [UInt32], ids: [Int32], tiles = [Tile](), labels = [Tile]()
    private let interrupted: () -> Bool
    init(_ size: CGSize, _ density: CGFloat, _ options: MapOptions, stop: @escaping () -> Bool = { false }) {
        self.size = size; self.options = options; interrupted = stop
        let scale = min(density, sqrt(5_000_000 / max(1,size.width * size.height)))
        width = max(1, Int((size.width * scale).rounded()))
        height = max(1, Int((size.height * scale).rounded()))
        pixels = Array(repeating:0xFF0D1726, count:width * height)
        ids = Array(repeating:0, count:width * height)
    }
    func draw(_ root: Entry) -> Frame? {
        guard root.charge > 0, size.width > 0, size.height > 0 else { return nil }
        pack(root, 0, 0, width, height, 0)
        if interrupted() { return nil }
        let data = pixels.withUnsafeBytes { Data($0) }
        let bits = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(data:data as CFData),
              let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:4*width,
                                  space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:bits),
                                  provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else { return nil }
        return Frame(image,size,tiles,labels,ids)
    }
    private func rect(_ x: Int,_ y: Int,_ w: Int,_ h: Int) -> CGRect {
        let sx = size.width / CGFloat(width), sy = size.height / CGFloat(height)
        return CGRect(x:CGFloat(x)*sx,y:CGFloat(y)*sy,width:CGFloat(w)*sx,height:CGFloat(h)*sy)
    }
    private func shade(_ item: Entry, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        tiles.append(Tile(entry:item,rect:rect(x,y,w,h)))
        let i = Int32(tiles.count)
        let rgb: UInt32 = options.colors ? item.kind.rgb : 0x94A2B6
        let r = Double(rgb >> 16), g = Double((rgb >> 8) & 255), b = Double(rgb & 255)
        let active = options.highlight == nil || options.highlight == item.kind
        let hash = UInt32(truncatingIfNeeded:item.identity.inode) &* 2_654_435_761
        let lum = (active ? 1.0 : 0.18) * (0.84 + Double(hash >> 24)/1600)
        let f = [0.0,0.38,0.72,1.08][options.relief]
        let u = 2.0 * f / Double(w), v = 2.0 * f / Double(h)
        for j in 0..<h {
            let ny = (Double(j)+0.5)*v - f
            let ys = 1 + ny*ny
            let base = (j+y)*width+x
            for k in 0..<w {
                let nx = (Double(k)+0.5)*u - f
                let l = max(0,(1.02 - 0.23*nx - 0.28*ny) / sqrt(ys + nx*nx))
                let line = (j == 0 && h > 4) || (k == 0 && w > 4)
                let light = (line ? 0.51 : 1.0)*lum*(0.23 + l*0.75)
                let glint = f > 0 ? max(0,l-0.91)*125*lum : 0
                let red = UInt32(min(255,r*light+glint)), green = UInt32(min(255,g*light+glint))
                let blue = UInt32(min(255,b*light+glint))
                pixels[base+k] = 0xff000000 | red << 16 | green << 8 | blue
                ids[base+k] = i
            }
        }
    }
    private func pack(_ folder: Entry, _ x0: Int, _ y0: Int, _ w0: Int, _ h0: Int, _ depth: Int) {
        let entries = folder.children
        var n = entries.count
        while n > 0 && entries[n-1].charge == 0 { n -= 1 }
        var x = Double(x0), y = Double(y0), w = Double(w0), h = Double(h0)
        let scale = w*h / Double(folder.charge)
        var i = 0
        while i < n && w > 0.00001 && h > 0.00001 {
            if interrupted() { return }
            let wide = w >= h, side = min(w,h), z = side*side
            var end = i, total = 0.0, score = Double.infinity
            let first = Double(entries[i].charge)*scale
            while end < n {
                let last = Double(entries[end].charge)*scale
                let sum = total + last, area = sum*sum
                let ratio = max(z*first/area,area/(z*last))
                if end > i && ratio > score { break }
                score = ratio; total = sum; end += 1
            }
            let thickness = end == n ? max(w,h) : total/side
            var pos = 0.0
            while i < end {
                let e = entries[i]
                let span = i+1 == end ? side-pos : Double(e.charge)*scale/thickness
                let a = wide ? x : x+pos, b = wide ? y+pos : y
                pos += span; i += 1
                var xx = max(x0,Int(a.rounded())), yy = max(y0,Int(b.rounded()))
                var wi = min(x0+w0,Int((a+(wide ? thickness:span)).rounded()))-xx
                var hi = min(y0+h0,Int((b+(wide ? span:thickness)).rounded()))-yy
                if wi < 1 || hi < 1 { continue }
                if e.leaf { shade(e,xx,yy,wi,hi); continue }
                let gap = depth == 0 ? 2 : 1
                if wi > 5*gap && hi > 5*gap { xx += gap; yy += gap; wi -= 2*gap; hi -= 2*gap }
                let box = rect(xx,yy,wi,hi)
                if options.labels && depth == 0 && box.width > 88 && box.height > 48 {
                    let len = min(box.width-14, min(220, CGFloat(e.name.count)*7.6+38))
                    labels.append(Tile(entry:e,rect:CGRect(x:box.minX+6,y:box.minY+6,width:len,height:23)))
                }
                pack(e,xx,yy,wi,hi,depth+1)
            }
            if wide { x += thickness; w -= thickness }
            else { y += thickness; h -= thickness }
        }
    }
}
