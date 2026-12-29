import AppKit
import CoreImage

// Aussehen der Karten: Farben je Stil, dazu Schatten und Höhenlinien aus Höhendaten.

enum MapStyle: String, Codable, CaseIterable, Sendable {
    case terrain, simple
    var title: String { self == .terrain ? "Gelände" : "Vereinfacht" }
    /// Ob dafür Höhendaten nötig sind.
    var hilly: Bool { self == .terrain }
}

/// Farben eines Stils. Bei Straßen steht zuerst die Füllung, dann der Rand.
struct MapLook: Sendable {
    var land = 0xF1EDDF, sea = 0xA9CFE2, river = 0x7FB2CC
    var cover = ["wood": 0xC5D9AE, "grass": 0xDDE6C2, "wetland": 0xD3E1D2, "ice": 0xF4FAFD, "rock": 0xE2DDD2, "sand": 0xF2E6C0, "farmland": 0xEFEACF]
    var built = 0xE8E0D6, aero: Int? = 0xDEDBE0
    var path = 0xCFC4AE, minor = (0xFFFFFF, 0xCBC3B5), tertiary = (0xFFFFFF, 0xBDB5A8), secondary = (0xFFFFFF, 0xB3ACA0), primary = (0xFFFFFF, 0xA69F94), trunk = (0xFFFFFF, 0x958E84)
    var rail = 0x8F8A88, border = 0x9A7FA0, ink = 0x212930, water = 0x296B8F, halo = 0xFFFFFF, region = 0x5C6B4A
    /// Saum am Ufer und Höhenlinien; nil lässt sie weg.
    var shore: Int? = 0x5E9DBE, contours: Int? = 0xA9835A
    /// Ohne kleine Wege, Berge und kleine Orte, mit dünnen Straßen.
    var calm = false

    static func of(_ style: MapStyle) -> MapLook {
        var l = MapLook()
        if style == .simple {
            l.land = 0xF6F6F4; l.sea = 0xDCE5EA; l.river = 0xD3DEE4; l.cover = ["wood": 0xEEF0EB, "ice": 0xFFFFFF]; l.built = 0xEAE8E4; l.aero = nil
            l.tertiary = (0xD9D7D2, 0xD9D7D2); l.secondary = (0xD0CDC7, 0xD0CDC7); l.primary = (0xC4C0B9, 0xC4C0B9); l.trunk = (0xB8B3AB, 0xB8B3AB); l.rail = 0xD5D2CD; l.border = 0xB9B4BC
            l.ink = 0x33383D; l.water = 0x8FA5B1; l.halo = 0xF6F6F4; l.region = 0x9A9C96; l.shore = nil; l.contours = nil; l.calm = true
        }
        return l
    }
    static func rgb(_ v: Int, _ alpha: Double = 1) -> CGColor { CGColor(srgbRed: Double(v >> 16 & 255)/255, green: Double(v >> 8 & 255)/255, blue: Double(v & 255)/255, alpha: alpha) }
    static func ns(_ v: Int) -> NSColor { NSColor(srgbRed: Double(v >> 16 & 255)/255, green: Double(v >> 8 & 255)/255, blue: Double(v & 255)/255, alpha: 1) }
}

/// Höhen über dem Meer für einen Ausschnitt aus zusammenhängenden Kacheln.
struct Heights: Sendable {
    let zoom: Int, x0: Int, y0: Int, w: Int, h: Int
    var m: [Float]
    init?(_ tiles: [TileKey: Data]) {
        guard let a = tiles.keys.first else { return nil }
        zoom = a.z; x0 = tiles.keys.map(\.x).min()!; y0 = tiles.keys.map(\.y).min()!
        w = (tiles.keys.map(\.x).max()! - x0 + 1)*256; h = (tiles.keys.map(\.y).max()! - y0 + 1)*256; m = Array(repeating: 0, count: w*h)
        for (k, d) in tiles {
            guard let one = Self.read(d) else { return nil }
            for y in 0..<256 { for x in 0..<256 { m[((k.y - y0)*256 + y)*w + (k.x - x0)*256 + x] = one[y*256 + x] } }
        }
    }
    /// Eine Kachel ist ein PNG, in dessen Farben die Höhe steckt: Rot × 256 + Grün + Blau ÷ 256 − 32768 Meter. nil, wenn sie beschädigt ist.
    static func read(_ data: Data) -> [Float]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == 256, image.height == 256,
              image.bitsPerComponent == 8, image.bitsPerPixel >= 24, let raw = image.dataProvider?.data as Data? else { return nil }
        let step = image.bitsPerPixel/8, row = image.bytesPerRow, bytes = [UInt8](raw)
        guard bytes.count >= 255*row + 256*step else { return nil }
        var m = [Float](); m.reserveCapacity(256*256)
        for y in 0..<256 { for x in 0..<256 { let p = y*row + x*step; m.append(Float(bytes[p])*256 + Float(bytes[p + 1]) + Float(bytes[p + 2])/256 - 32768) } }
        return m
    }
    /// Höhe zwischen den Messpunkten, nil außerhalb.
    func at(_ x: Double, _ y: Double) -> Double? {
        guard x >= 0, y >= 0, x < Double(w - 1), y < Double(h - 1) else { return nil }
        let i = Int(x), j = Int(y), u = x - Double(i), v = y - Double(j), k = j*w + i
        return (Double(m[k])*(1 - u) + Double(m[k + 1])*u)*(1 - v) + (Double(m[k + w])*(1 - u) + Double(m[k + w + 1])*u)*v
    }
    /// Leicht geglättet, damit weder Raster noch Messfehler zu sehen sind.
    func smoothed(_ times: Int) -> Heights {
        var r = self
        for _ in 0..<times {
            var n = r.m
            for y in 1..<h-1 { for x in 1..<w-1 { let i = y*w + x; n[i] = (4*r.m[i] + 2*(r.m[i-1] + r.m[i+1] + r.m[i-w] + r.m[i+w]) + r.m[i-w-1] + r.m[i-w+1] + r.m[i+w-1] + r.m[i+w+1])/16 } }
            r.m = n
        }
        return r
    }
    /// Schatten und Licht aus Nordwesten, dazu etwas von den Seiten, damit kein Tal zuläuft. `cell` = Meter je Punkt.
    func shade(cell: Double, boost: Double, dark: Int, light: Int) -> CGImage? {
        var px = [UInt8](repeating: 0, count: w*h*4)
        func part(_ v: Int, _ s: Int) -> Double { Double(v >> s & 255) }
        let suns = [(315.0, 0.6), (270.0, 0.2), (0.0, 0.2)].map { (az, k) -> (Double, Double, Double) in (sin(az * .pi/180), cos(az * .pi/180), k) }, alt = 45.0 * .pi/180
        for y in 1..<h-1 { for x in 1..<w-1 {
            let i = y*w + x, dx = Double(m[i+1] - m[i-1])/(2*cell)*boost, dy = Double(m[i+w] - m[i-w])/(2*cell)*boost, len = (dx*dx + dy*dy + 1).squareRoot()
            var s = 0.0
            for (e, n, k) in suns { s += k*(-dx*e*cos(alt) + dy*n*cos(alt) + sin(alt))/len }
            // Läuft weich aus, damit auch steile Hänge noch Zeichnung haben.
            let d = s - sin(alt), a = d < 0 ? 0.68*(1 - exp(d*1.7)) : min(0.55, d*1.5), c = d < 0 ? dark : light
            px[i*4] = UInt8(part(c, 16)*a); px[i*4+1] = UInt8(part(c, 8)*a); px[i*4+2] = UInt8(part(c, 0)*a); px[i*4+3] = UInt8(255*a)
        } }
        return CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
    /// Höhenlinien in Kachelpunkten, getrennt nach dünnen und dicken.
    func lines(_ step: Float) -> (CGPath, CGPath) {
        let thin = CGMutablePath(), bold = CGMutablePath()
        for y in 0..<h-1 { for x in 0..<w-1 {
            let a = m[y*w+x], b = m[y*w+x+1], c = m[(y+1)*w+x+1], d = m[(y+1)*w+x], lo = min(a, b, c, d), hi = max(a, b, c, d)
            guard hi > lo, hi > 1 else { continue }
            var l = max(step, (lo/step).rounded(.down)*step + step)
            while l <= hi {
                var p = [CGPoint](); let X = Double(x) + 0.5, Y = Double(y) + 0.5
                func cut(_ u: Float, _ v: Float) -> Double? { (u < l) != (v < l) ? Double((l - u)/(v - u)) : nil }
                if let t = cut(a, b) { p.append(CGPoint(x: X + t, y: Y)) }; if let t = cut(b, c) { p.append(CGPoint(x: X + 1, y: Y + t)) }
                if let t = cut(d, c) { p.append(CGPoint(x: X + t, y: Y + 1)) }; if let t = cut(a, d) { p.append(CGPoint(x: X, y: Y + t)) }
                let path = Int((l/step).rounded()) % 5 == 0 ? bold : thin
                for i in stride(from: 0, to: p.count - 1, by: 2) { path.move(to: p[i]); path.addLine(to: p[i+1]) }
                l += step
            }
        } }
        return (thin, bold)
    }
}
