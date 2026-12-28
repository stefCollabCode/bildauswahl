import AppKit
import CoreText

// Zeichnet eine Etappenkarte. Vorschau und Druck benutzen dieselben Funktionen.
// Alle Maße in Millimetern, Ursprung oben links auf der Druckfläche.

/// Die Karte einer Etappe auf einer Buchseite.
struct BookMap: Codable, Equatable, Sendable {
    var stage: UUID
    /// Linke obere Ecke des Infofelds; nil sucht den Platz selbst.
    var spot: CGPoint?
}

struct StageMap: Equatable, Sendable {
    let stage: Stage, scale: Double, format: BookFormat
    var spot: CGPoint?
    /// Alles, wovon der Kartenhintergrund abhängt.
    var key: String { "\(stage.id)|\(stage.start)|\(stage.goal)|\(scale)|\(format.id)|\(infoFrame)" }

    // MARK: Lage
    /// Millimeter je Welteinheit.
    var unit: Double { stage.box.meters*1000/scale }
    private var middle: CGPoint { CGPoint(x: format.trim.midX, y: format.trim.midY - 2) }
    func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: middle.x + (x - stage.box.midX)*unit, y: middle.y + (y - stage.box.midY)*unit) }
    /// Zoomstufe, bei der genug, aber nicht zu viele Einzelheiten in den Daten stecken.
    var zoom: Int { min(14, max(4, Int(log2(unit/75).rounded(.up)))) }
    var tiles: [TileKey] {
        let n = 1 << zoom, side = unit/Double(n), page = format.page
        let left = (page.minX - middle.x)/unit + stage.box.midX, top = (page.minY - middle.y)/unit + stage.box.midY
        let x0 = Int((left*Double(n)).rounded(.down)), y0 = max(0, Int((top*Double(n)).rounded(.down)))
        let x1 = Int((left*Double(n) + page.width/side).rounded(.down)), y1 = min(n - 1, Int((top*Double(n) + page.height/side).rounded(.down)))
        guard x0 <= x1, y0 <= y1 else { return [] }
        return (x0...x1).flatMap { x in (y0...y1).map { TileKey(z: zoom, x: x, y: $0) } }
    }
    private var route: CGPath {
        let path = CGMutablePath()
        for part in stage.track {
            for i in stride(from: 0, to: part.count - 1, by: 2) {
                let p = point(WorldBox.x(part[i + 1]), WorldBox.y(part[i])); if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
        return path
    }

    // MARK: Infofeld
    static let mm = 25.4/72
    private static let ink = NSColor(srgbRed: 0.13, green: 0.16, blue: 0.19, alpha: 1), accent = NSColor(srgbRed: 0.05, green: 0.36, blue: 0.90, alpha: 1)
    private static func font(_ size: Double, _ weight: NSFont.Weight, italic: Bool = false) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return italic ? NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? base : base
    }
    private static func string(_ s: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]) }
    /// Die Pfeile sind gezeichnete Schriftzeichen; der Zusatz verhindert, dass bunte Emojis daraus werden.
    static func values(_ f: StageFacts) -> [String] {
        [f.km, f.up.map { "↗\u{FE0E} " + StageFacts.whole($0) + " m" }, f.down.map { "↘\u{FE0E} " + StageFacts.whole($0) + " m" }, f.time].compactMap { $0 }
    }
    private static let padX = 5.0, padY = 4.0, widest = 120.0
    private var infoText: NSAttributedString {
        let text = NSMutableAttributedString(), style = NSMutableParagraphStyle(); style.lineBreakMode = .byWordWrapping; style.paragraphSpacing = 3.5
        text.append(Self.string("Etappe \(stage.number)", Self.font(11, .bold), Self.accent))
        if !stage.title.isEmpty { text.append(Self.string("\n" + stage.title, Self.font(16, .semibold), Self.ink)) }
        // Geschützte Leerzeichen halten Zahl und Einheit zusammen.
        text.append(Self.string("\n" + Self.values(stage.facts).map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: "\u{00A0}\u{00A0}  "), Self.font(11.5, .medium), Self.ink))
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        return text
    }
    /// Größe des Infofelds; sie richtet sich nach dem Text.
    var infoSize: CGSize {
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(infoText), CFRange(), nil, CGSize(width: Self.widest/Self.mm, height: 10000), nil)
        return CGSize(width: ceil(fit.width + 1)*Self.mm + 2*Self.padX, height: ceil(fit.height + 1)*Self.mm + 2*Self.padY)
    }
    /// Hier darf das Feld liegen: innerhalb der Schnittkante und über der Zeile mit Maßstab und Quelle.
    private func allowed(_ size: CGSize) -> CGRect {
        let area = format.trim.insetBy(dx: 6, dy: 6)
        return CGRect(x: area.minX, y: area.minY, width: max(0, area.width - size.width), height: max(0, area.height - 5 - size.height))
    }
    func clamped(_ p: CGPoint) -> CGPoint {
        let a = allowed(infoSize); return CGPoint(x: min(a.maxX, max(a.minX, p.x)), y: min(a.maxY, max(a.minY, p.y)))
    }
    enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }
    func corner(_ c: Corner) -> CGPoint {
        let a = allowed(infoSize)
        return CGPoint(x: c == .topLeft || c == .bottomLeft ? a.minX : a.maxX, y: c == .topLeft || c == .topRight ? a.minY : a.maxY)
    }
    /// Ohne eigene Wahl die Ecke, in der am wenigsten Strecke verdeckt wird.
    var infoFrame: CGRect {
        let size = infoSize
        if let spot { return CGRect(origin: clamped(spot), size: size) }
        let dots = stage.track.flatMap { part in stride(from: 0, to: part.count - 1, by: 2).map { point(WorldBox.x(part[$0 + 1]), WorldBox.y(part[$0])) } }
        let frames = Corner.allCases.map { CGRect(origin: corner($0), size: size) }
        return frames.enumerated().min { a, b in
            let m = a.element.insetBy(dx: -5, dy: -5), n = b.element.insetBy(dx: -5, dy: -5)
            return (dots.filter(m.contains).count, a.offset) < (dots.filter(n.contains).count, b.offset)
        }!.element
    }

    // MARK: Zeichnen
    /// `c` rechnet in Millimetern mit Ursprung oben links.
    func draw(_ c: CGContext, _ tiles: [TileKey: MapTile]) { drawMap(c, tiles); drawInfo(c, at: infoFrame.origin) }

    func drawInfo(_ c: CGContext, at origin: CGPoint) {
        let box = CGRect(origin: origin, size: infoSize)
        c.saveGState()
        // Schatten rechnet in Bildpunkten, deshalb mit dem Maßstab der Zeichenfläche.
        let k = abs(c.ctm.a) + abs(c.ctm.b)
        c.setShadow(offset: .zero, blur: 1.6*k, color: CGColor(gray: 0, alpha: 0.35))
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.addPath(CGPath(roundedRect: box, cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)); c.fillPath()
        c.restoreGState(); c.saveGState()
        c.translateBy(x: box.minX + Self.padX, y: box.maxY - Self.padY); c.scaleBy(x: Self.mm, y: -Self.mm); c.textMatrix = .identity
        let area = CGRect(x: 0, y: 0, width: (box.width - 2*Self.padX)/Self.mm + 0.5, height: (box.height - 2*Self.padY)/Self.mm)
        CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(infoText), CFRange(), CGPath(rect: area, transform: nil), nil), c)
        c.restoreGState()
    }

    private static func rgb(_ v: Int) -> CGColor { CGColor(srgbRed: Double(v >> 16 & 255)/255, green: Double(v >> 8 & 255)/255, blue: Double(v & 255)/255, alpha: 1) }
    private static let land = rgb(0xF7F4EC), sea = rgb(0xB5D6E6), deep = rgb(0x8DBBD1)

    /// Alles außer dem Infofeld. Namen halten Abstand dazu, damit keiner halb verdeckt ist.
    func drawMap(_ c: CGContext, _ tiles: [TileKey: MapTile]) {
        let side = unit/Double(1 << zoom), sorted = tiles.sorted { ($0.key.x, $0.key.y) < ($1.key.x, $1.key.y) }
        let placed = sorted.map { key, tile -> (CGAffineTransform, MapTile) in
            let o = point(Double(key.x)/Double(1 << zoom), Double(key.y)/Double(1 << zoom))
            return (CGAffineTransform(a: side, b: 0, c: 0, d: side, tx: o.x, ty: o.y), tile)
        }
        c.saveGState(); c.clip(to: format.page)
        c.setFillColor(Self.land); c.fill(format.page)
        func each(_ layer: String, _ body: (MapTile.Feature) -> Void) {
            for (t, tile) in placed { for f in tile.layers[layer] ?? [] { c.saveGState(); c.concatenate(t); c.addPath(f.path); c.restoreGState(); body(f); c.beginPath() } }
        }
        // Große Flächen sind in den Daten in Streifen zerschnitten. Ein hauchdünner Rand in derselben Farbe schließt die Fugen.
        func areas(_ layer: String, seam: Double = 0, _ color: (MapTile.Feature) -> CGColor?) {
            c.setLineJoin(.round); c.setLineWidth(max(seam, 0.01))
            each(layer) { f in if f.kind == .area, let color = color(f) { c.setFillColor(color); c.setStrokeColor(color); c.drawPath(using: seam > 0 ? .fillStroke : .fill) } }
        }
        areas("landcover", seam: 0.12) { f in
            switch f["class"] {
            case "wood": return Self.rgb(0xD5E3C3); case "grass": return Self.rgb(0xE6ECD3); case "wetland": return Self.rgb(0xDDE8DC)
            case "ice": return Self.rgb(0xF3FAFD); case "rock": return Self.rgb(0xE9E6DF); case "sand": return Self.rgb(0xF5EBCB); case "farmland": return Self.rgb(0xF3EFDA)
            default: return nil
            }
        }
        areas("landuse", seam: 0.12) { ["residential", "commercial", "industrial", "retail", "suburb", "quarter", "neighbourhood"].contains($0["class"]) ? Self.rgb(0xE8E0D6) : nil }
        areas("aeroway") { _ in Self.rgb(0xDEDBE0) }
        each("waterway") { f in
            guard f.kind == .line, f["brunnel"] != "tunnel" else { return }
            c.setLineCap(.round); c.setLineJoin(.round); c.setStrokeColor(Self.deep)
            c.setLineWidth(f["class"] == "river" ? 0.3 : 0.12); c.strokePath()
        }
        areas("water", seam: 0.06) { _ in Self.sea }

        // Erst alle Ränder, dann alle Füllungen, sonst schneiden sich Straßen an Kreuzungen.
        struct Road { let classes: Set<String>, width: Double, edge: Double, fill: CGColor, rim: CGColor }
        let fine = zoom >= 11
        let roads = [
            Road(classes: ["path", "track"], width: fine ? 0.1 : 0, edge: 0, fill: Self.rgb(0xCFC4AE), rim: Self.rgb(0xCFC4AE)),
            Road(classes: ["minor", "service", "busway"], width: fine ? 0.22 : 0.14, edge: 0.08, fill: Self.rgb(0xFFFFFF), rim: Self.rgb(0xCBC3B5)),
            Road(classes: ["tertiary"], width: 0.38, edge: 0.1, fill: Self.rgb(0xFFFFFF), rim: Self.rgb(0xB9AF9E)),
            Road(classes: ["secondary"], width: 0.5, edge: 0.1, fill: Self.rgb(0xFDF1B8), rim: Self.rgb(0xC2AE74)),
            Road(classes: ["primary"], width: 0.62, edge: 0.12, fill: Self.rgb(0xFBDD94), rim: Self.rgb(0xC29A52)),
            Road(classes: ["trunk", "motorway"], width: 0.8, edge: 0.13, fill: Self.rgb(0xF6BE7E), rim: Self.rgb(0xBC7F42)),
        ]
        func strokes(_ classes: Set<String>, _ width: Double, _ color: CGColor, tunnel: Bool, dash: [CGFloat] = []) {
            each("transportation") { f in
                guard f.kind == .line, classes.contains(f["class"]), (f["brunnel"] == "tunnel") == tunnel else { return }
                c.setLineCap(dash.isEmpty ? .round : .butt); c.setLineJoin(.round); c.setLineDash(phase: 0, lengths: dash)
                c.setLineWidth(width); c.setStrokeColor(color); c.strokePath()
            }
        }
        for road in roads where road.width > 0 { strokes(road.classes, road.width, road.rim, tunnel: true, dash: [0.7, 0.5]) }
        for road in roads where road.edge > 0 { strokes(road.classes, road.width + 2*road.edge, road.rim, tunnel: false) }
        for road in roads where road.width > 0 { strokes(road.classes, road.width, road.fill, tunnel: false) }
        strokes(["rail"], 0.22, Self.rgb(0x8F8A88), tunnel: false); strokes(["rail"], 0.18, Self.rgb(0xB8B3B0), tunnel: true, dash: [0.6, 0.6])
        strokes(["ferry"], 0.2, Self.rgb(0x5E93B0), tunnel: false, dash: [1.2, 0.8])
        each("boundary") { f in
            guard f.kind == .line, f["admin_level"] == "2", f["maritime"] != "1" else { return }
            c.setLineCap(.butt); c.setLineDash(phase: 0, lengths: [2.2, 0.8, 0.5, 0.8]); c.setLineWidth(0.4); c.setStrokeColor(Self.rgb(0x9A7FA0)); c.strokePath()
        }
        c.setLineDash(phase: 0, lengths: [])

        let route = route
        c.setLineCap(.round); c.setLineJoin(.round)
        c.addPath(route); c.setLineWidth(2.0); c.setStrokeColor(CGColor(gray: 1, alpha: 0.85)); c.strokePath()
        c.addPath(route); c.setLineWidth(1.05); c.setStrokeColor(Self.accent.cgColor); c.strokePath()
        var marks = [CGRect]()
        if let a = stage.first, let b = stage.last {
            let start = point(WorldBox.x(a.longitude), WorldBox.y(a.latitude)), goal = point(WorldBox.x(b.longitude), WorldBox.y(b.latitude))
            for (p, color) in [(goal, Self.accent.cgColor), (start, CGColor(gray: 1, alpha: 1))] {
                let dot = CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)
                c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: dot.insetBy(dx: -0.8, dy: -0.8))
                c.setFillColor(color); c.fillEllipse(in: dot); c.setStrokeColor(Self.accent.cgColor); c.setLineWidth(0.7); c.strokeEllipse(in: dot)
                marks.append(dot.insetBy(dx: -1, dy: -1))
            }
        }
        labels(c, placed, route, marks)
        drawFoot(c)
        c.restoreGState()
    }

    // MARK: Namen
    private struct Label { let text: String, size: Double, weight: NSFont.Weight, italic: Bool, color: NSColor, at: CGPoint, order: Double, dot: Bool; var end = false }

    private func labels(_ c: CGContext, _ placed: [(CGAffineTransform, MapTile)], _ route: CGPath, _ marks: [CGRect]) {
        let area = format.trim.insetBy(dx: 3, dy: 3), brown = NSColor(srgbRed: 0.42, green: 0.33, blue: 0.24, alpha: 1), blue = NSColor(srgbRed: 0.16, green: 0.42, blue: 0.56, alpha: 1)
        // Orte nah an der Strecke sind wichtiger als gleich große weiter weg.
        let near = route.copy(strokingWithWidth: 12, lineCap: .round, lineJoin: .round, miterLimit: 1)
        var all = [Label]()
        // Start und Ziel heißen auf der Karte immer so wie im Infofeld und kommen zuerst dran.
        for (spot, name) in [(stage.first, stage.start), (stage.last, stage.goal)] {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let spot, !name.isEmpty, !all.contains(where: { $0.text == name }) else { continue }
            all.append(Label(text: name, size: 12, weight: .bold, italic: false, color: Self.ink, at: point(WorldBox.x(spot.longitude), WorldBox.y(spot.latitude)), order: -20, dot: true, end: true))
        }
        for (t, tile) in placed {
            func add(_ layer: String, _ make: (MapTile.Feature, String, CGPoint) -> Label?) {
                for f in tile.layers[layer] ?? [] {
                    let name = f["name:latin"].isEmpty ? f["name"] : f["name:latin"], p = f.anchor.applying(t)
                    if !name.isEmpty, area.contains(p), let l = make(f, name, p) { all.append(l) }
                }
            }
            add("place") { f, name, p in
                let styles: [String: (Double, NSFont.Weight, Double)] = ["city": (14, .bold, 0), "town": (11, .semibold, 10), "village": (9, .medium, 20), "suburb": (7.5, .regular, 45), "hamlet": (7.5, .regular, 40), "island": (8, .regular, 35)]
                guard let (size, weight, order) = styles[f["class"]] else { return nil }
                let small = f["class"] == "hamlet" || f["class"] == "suburb" || f["class"] == "island"
                return Label(text: name, size: size, weight: weight, italic: f["class"] == "island", color: Self.ink, at: p, order: order + Double(min(f.rank, 30))/10 - (near.contains(p) ? 15 : 0), dot: !small || f["class"] == "hamlet")
            }
            add("water_name") { f, name, p in Label(text: name, size: f["class"] == "ocean" || f["class"] == "sea" ? 11 : 7.5, weight: .regular, italic: true, color: blue, at: p, order: 30, dot: false) }
            add("mountain_peak") { f, name, p in
                guard f["class"] == "peak" || f["class"] == "volcano" else { return nil }
                return Label(text: "▲ " + name + (Double(f["ele"]).map { " " + StageFacts.whole($0) } ?? ""), size: 6.5, weight: .regular, italic: false, color: brown, at: p, order: 50 + Double(min(f.rank, 30))/10, dot: false)
            }
        }
        all.sort { ($0.order, $0.text, $0.at.x) < ($1.order, $1.text, $1.at.x) }
        var taken = marks + [infoFrame.insetBy(dx: -1.5, dy: -1.5)] + feet, ends = [CGRect](), seen = [String: [CGPoint]](), quiet = 0
        for l in all {
            // Dieselbe Stelle steckt oft in zwei benachbarten Kacheln.
            if seen[l.text]?.contains(where: { hypot($0.x - l.at.x, $0.y - l.at.y) < 40 }) == true { continue }
            if l.order >= 50 { if quiet >= 14 { continue } }
            let font = Self.font(l.size, l.weight, italic: l.italic)
            let line = CTLineCreateWithAttributedString(Self.string(l.text, font, l.color))
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)*Self.mm, up = Double(font.capHeight)*Self.mm, h = l.size*Self.mm*1.05, gap = l.end ? 3.4 : l.dot ? 1.3 : 0
            // Rechts, links, oben, unten: die erste freie Stelle gewinnt.
            var options: [CGPoint] = l.dot ? [CGPoint(x: l.at.x + gap, y: l.at.y + up/2), CGPoint(x: l.at.x - gap - w, y: l.at.y + up/2), CGPoint(x: l.at.x - w/2, y: l.at.y - gap), CGPoint(x: l.at.x - w/2, y: l.at.y + gap + up)]
                : [CGPoint(x: l.at.x - w/2, y: l.at.y + up/2)]
            if l.end {
                // Bei Rundtouren liegen Start und Ziel aufeinander. Dann rückt ein Name am Rand nach innen oder eine Zeile weiter.
                let x = min(max(l.at.x - w/2, area.minX + 0.6), area.maxX - w - 0.6)
                for row in [0.0, 1] { options += [CGPoint(x: x, y: l.at.y - gap - row*(h + 1)), CGPoint(x: x, y: l.at.y + gap + up + row*(h + 1))] }
            }
            func box(_ p: CGPoint) -> CGRect { CGRect(x: p.x - 0.5, y: p.y - up - 0.6, width: w + 1, height: h + 0.8) }
            let free = options.filter { p in let b = box(p); return area.contains(b) && !taken.contains { $0.intersects(b) } }
            // Lieber neben der Strecke als darauf.
            guard let p = free.first(where: { !route.crosses(box($0)) }) ?? (l.order < 25 ? free.first : nil) ?? (l.end ? options.first { let b = box($0); return area.contains(b) && !ends.contains { $0.intersects(b) } } : nil) else { continue }
            if l.order >= 50 { quiet += 1 }
            seen[l.text, default: []].append(l.at); taken.append(box(p)); if l.end { ends.append(box(p)) }
            let covered = marks.contains { $0.contains(l.at) }
            if l.dot, !l.end, !covered {
                let r = l.size > 10 ? 0.65 : 0.45, dot = CGRect(x: l.at.x - r, y: l.at.y - r, width: 2*r, height: 2*r)
                c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: dot.insetBy(dx: -0.25, dy: -0.25)); c.setFillColor(Self.ink.cgColor); c.fillEllipse(in: dot)
                taken.append(dot.insetBy(dx: -0.4, dy: -0.4))
            }
            write(c, l.text, font, l.color, p, halo: true)
        }
    }
    private func write(_ c: CGContext, _ text: String, _ font: NSFont, _ color: NSColor, _ p: CGPoint, halo: Bool) {
        c.saveGState(); c.translateBy(x: p.x, y: p.y); c.scaleBy(x: Self.mm, y: -Self.mm); c.textMatrix = .identity
        if halo {
            // Heller Rand, damit der Name auch über Straßen lesbar bleibt.
            c.setLineJoin(.round); c.textPosition = .zero
            let style: [NSAttributedString.Key: Any] = [.font: font, .strokeWidth: 260/font.pointSize, .strokeColor: NSColor(white: 1, alpha: 0.9)]
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style)), c)
        }
        c.textPosition = .zero; CTLineDraw(CTLineCreateWithAttributedString(Self.string(text, font, color)), c)
        c.restoreGState()
    }

    // MARK: Maßstab und Quelle
    static let credit = "© OpenMapTiles  © OpenStreetMap-Mitwirkende · openstreetmap.org/copyright"
    /// Länge des Maßstabsbalkens in Kilometern, rund und zwischen 2 und 5 cm lang.
    var bar: Double { [0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000].last { $0*1_000_000/scale <= 50 } ?? 0.5 }
    private var footY: Double { format.trim.maxY - 5 }
    private static func wide(_ s: String, _ f: NSFont) -> Double { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(string(s, f, .black)), nil, nil, nil)*mm }
    private var footParts: (String, Double, Double) {
        let km = bar < 1 ? "500 m" : "\(Int(bar)) km", text = km + "  ·  Maßstab " + Tour.text(scale)
        return (text, Self.wide(text, Self.font(7, .medium)), Self.wide(Self.credit, Self.font(5.5, .regular)))
    }
    private var feet: [CGRect] {
        let (_, a, b) = footParts, t = format.trim
        return [CGRect(x: t.minX + 5, y: footY - 3.5, width: bar*1_000_000/scale + a + 4, height: 5), CGRect(x: t.maxX - 7 - b, y: footY - 3.5, width: b + 2, height: 5)]
    }
    private func drawFoot(_ c: CGContext) {
        let (text, _, wide) = footParts, t = format.trim, long = bar*1_000_000/scale, x = t.minX + 6
        for f in feet { c.setFillColor(CGColor(gray: 1, alpha: 0.75)); c.addPath(CGPath(roundedRect: f, cornerWidth: 0.8, cornerHeight: 0.8, transform: nil)); c.fillPath() }
        c.setStrokeColor(Self.ink.cgColor); c.setLineWidth(0.35); c.setLineCap(.butt); c.setLineJoin(.miter)
        c.move(to: CGPoint(x: x, y: footY - 1.8)); c.addLine(to: CGPoint(x: x, y: footY)); c.addLine(to: CGPoint(x: x + long, y: footY)); c.addLine(to: CGPoint(x: x + long, y: footY - 1.8)); c.strokePath()
        write(c, text, Self.font(7, .medium), Self.ink, CGPoint(x: x + long + 1.5, y: footY), halo: false)
        write(c, Self.credit, Self.font(5.5, .regular), Self.ink, CGPoint(x: t.maxX - 6 - wide, y: footY), halo: false)
    }

    /// Fertiges Bild der ganzen Druckfläche. `info: false` lässt das Infofeld weg, damit es sich in der Vorschau verschieben lässt.
    func image(_ tiles: [TileKey: MapTile], width: Int, info: Bool = true) -> CGImage? {
        let k = Double(width)/format.width, height = Int((format.height*k).rounded())
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: Double(height)); c.scaleBy(x: k, y: -Double(height)/format.height)
        if info { draw(c, tiles) } else { drawMap(c, tiles) }
        return c.makeImage()
    }
}

private extension CGPath {
    /// Ob die Linie durch das Rechteck läuft.
    func crosses(_ r: CGRect) -> Bool {
        guard boundingBox.intersects(r) else { return false }
        var last = CGPoint.zero, hit = false
        applyWithBlock { e in
            guard !hit else { return }
            let p = e.pointee.points[0]
            if e.pointee.type == .addLineToPoint { hit = r.cuts(last, p) }
            last = p
        }
        return hit
    }
}
private extension CGRect {
    /// Strecke schneidet Rechteck, nach Liang und Barsky.
    func cuts(_ a: CGPoint, _ b: CGPoint) -> Bool {
        var t0 = 0.0, t1 = 1.0; let dx = b.x - a.x, dy = b.y - a.y
        for (p, q) in [(-dx, a.x - minX), (dx, maxX - a.x), (-dy, a.y - minY), (dy, maxY - a.y)] {
            if p == 0 { if q < 0 { return false } } else { let r = q/p; if p < 0 { t0 = max(t0, r) } else { t1 = min(t1, r) }; if t0 > t1 { return false } }
        }
        return true
    }
}

extension BookSheet {
    /// Ganze Seite mit der Karte einer Etappe.
    static func card(_ stage: UUID) -> BookSheet { BookSheet(template: "voll1", photos: [], map: BookMap(stage: stage)) }
}

/// Karte samt geladener Kartendaten, bereit zum Drucken.
struct PreparedMap: Sendable {
    let map: StageMap, tiles: [TileKey: MapTile]
    static func all(_ book: BookLayout, _ maps: [UUID: StageMap], store: TileStore = .shared) async throws -> [UUID: PreparedMap] {
        var result = [UUID: PreparedMap]()
        for (i, page) in book.pages.enumerated() where page.map != nil {
            guard let map = maps[page.id] else { throw ReviewError("Die Etappe zur Karte auf Seite \(i + 1) gibt es nicht mehr, deshalb wurden keine Buchseiten erstellt. Entferne die Seite aus dem Fotobuch.") }
            result[page.id] = PreparedMap(map: map, tiles: try await store.tiles(map.tiles))
        }
        return result
    }
}
