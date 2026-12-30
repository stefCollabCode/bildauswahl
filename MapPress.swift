import AppKit
import CoreText

// Zeichnet eine Etappenkarte. Vorschau und Druck benutzen dieselben Funktionen.
// Alle Maße in Millimetern, Ursprung oben links auf der Druckfläche.

/// Die Karte einer Etappe auf einer Buchseite.
struct BookMap: Codable, Equatable, Sendable {
    var stage: UUID
    /// Linke obere Ecke des Infofelds; nil sucht den Platz selbst.
    var spot: CGPoint?
    /// `true` zeigt die Karte ohne Infofeld. Sein Platz bleibt gemerkt.
    var bare: Bool?
}

/// Schrift im Infofeld und Farbe der Route, für alle Karten eines Buchs gleich.
struct MapLettering: Codable, Equatable, Sendable {
    static let sizes: [Double] = [8, 9, 10, 11, 12, 13, 14, 16]
    var face = BookCover.Face.modern
    /// Eine Schriftfamilie dieses Macs. Fehlt sie, gilt `face`.
    var family: String?
    /// Größe von Nummer und Datum. Der Name der Etappe ist im selben Verhältnis größer.
    var points = 11.0
    /// Farbe von Name und Zahlen, nil ist fast Schwarz.
    var ink: Int?
    /// Farbe der Route, von Nummer und Datum im Infofeld und der Etappennummern auch in der Etappenliste. nil ist Blau.
    var route: Int?
    static let plainInk = 0x212930, plainRoute = 0x0D5CE6
    static func luma(_ v: Int) -> Double { Double(v >> 16 & 255)*0.299 + Double(v >> 8 & 255)*0.587 + Double(v & 255)*0.114 }
    /// Auf dem weißen Infofeld kaum zu lesen.
    var faint: Bool { [ink, route].contains { $0.map { Self.luma($0) > 185 } ?? false } }
    static func accent(_ route: Int?) -> NSColor { route.flatMap { NSColor(cgColor: BookText.color($0)) } ?? StageMap.accent }
    /// Schrift auf der Farbe der Route: weiß, auf hellen Farben dunkel.
    static func onAccent(_ route: Int?) -> NSColor { route.map { luma($0) > 160 } ?? false ? NSColor(white: 0.13, alpha: 1) : .white }
}

/// Alles, was zum Zeichnen einer Karte geladen sein muss.
struct MapData: Sendable { var tiles = [TileKey: MapTile](), heights: Heights? }

struct StageMap: Equatable, Sendable {
    let stage: Stage, scale: Double, format: BookFormat
    var spot: CGPoint?
    var style = MapStyle.terrain
    /// Karte ohne Infofeld.
    var bare = false
    var sign = MapLettering()
    private var accent: NSColor { MapLettering.accent(sign.route) }
    /// Fläche, die das Infofeld verdeckt.
    private var covered: [CGRect] { bare ? [] : [infoFrame] }
    /// Alles, wovon der Kartenhintergrund abhängt.
    var key: String { "\(stage.id)|\(stage.start)|\(stage.goal)|\(scale)|\(format.id)|\(bare ? "ohne" : "\(infoFrame)")|\(style)|\(sign.route ?? -1)|\(stage.whole.map { "\($0.stops)" } ?? "")" }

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
    private static let ink = NSColor(srgbRed: 0.13, green: 0.16, blue: 0.19, alpha: 1)
    /// Farbe von Route und Etappennummern, solange keine andere gewählt ist.
    static let accent = NSColor(srgbRed: 0.05, green: 0.36, blue: 0.90, alpha: 1)
    private static func font(_ size: Double, _ weight: NSFont.Weight, italic: Bool = false) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return italic ? NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? base : base
    }
    /// Schrift im Infofeld. `size` gilt bei der Grundgröße von 11 Punkt.
    private func font(_ size: Double, _ weight: NSFont.Weight) -> NSFont { BookCover.font(sign.family, sign.face, size*sign.points/11, weight) }
    private static func string(_ s: String, _ font: NSFont, _ color: NSColor, _ kern: Double = 0) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern]) }
    /// Die Pfeile sind gezeichnete Schriftzeichen; der Zusatz verhindert, dass bunte Emojis daraus werden.
    static func values(_ f: StageFacts) -> [String] {
        [f.km, f.up.map { "↗\u{FE0E} " + StageFacts.whole($0) + " m" }, f.down.map { "↘\u{FE0E} " + StageFacts.whole($0) + " m" }, f.time].compactMap { $0 }
    }
    private static let padX = 5.0, padY = 4.0, widest = 120.0
    private var head: String { stage.whole.map { $0.stops.count == 1 ? "1 Etappe" : "\($0.stops.count) Etappen" } ?? "Etappe \(stage.number)" }
    private var infoText: NSAttributedString {
        let text = NSMutableAttributedString(), style = NSMutableParagraphStyle(); style.lineBreakMode = .byWordWrapping; style.paragraphSpacing = 3.5
        let ink = sign.ink.flatMap { NSColor(cgColor: BookText.color($0)) } ?? Self.ink
        text.append(Self.string(head, font(11, .bold), accent))
        let title = stage.whole?.name ?? stage.title
        if !title.isEmpty { text.append(Self.string("\n" + title, font(16, .semibold), ink)) }
        // Geschützte Leerzeichen halten Zahl und Einheit zusammen.
        text.append(Self.string("\n" + Self.values(stage.facts).map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: "\u{00A0}\u{00A0}  "), font(11.5, .medium), ink))
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        return text
    }
    /// „12. August“, rechts neben der Nummer. Das Jahr steht schon vorne auf dem Buch.
    private static let day = { let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "d. MMMM"; return f }()
    private static let bare = { let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "d."; return f }()
    /// Bei der Übersichtskarte „3. – 21. August“ oder „28. Juli – 14. August“.
    var dates: String? { Self.span(stage.date, stage.whole?.until) }
    static func span(_ from: Date?, _ until: Date?) -> String? {
        guard let from else { return nil }
        guard let until, !Calendar.current.isDate(from, inSameDayAs: until) else { return day.string(from: from) }
        return (Calendar.current.isDate(from, equalTo: until, toGranularity: .month) ? bare : day).string(from: from) + " – " + day.string(from: until)
    }
    private var dateLine: CTLine? {
        dates.map { CTLineCreateWithAttributedString(Self.string($0, font(11, .medium), accent)) }
    }
    private static func wide(_ line: CTLine) -> Double { CTLineGetTypographicBounds(line, nil, nil, nil) }
    /// Größe des Infofelds; sie richtet sich nach dem Text.
    var infoSize: CGSize {
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(infoText), CFRange(), nil, CGSize(width: Self.widest/Self.mm, height: 10000), nil)
        // Zwischen Nummer und Datum bleibt immer Luft, auch wenn der Name der Etappe kurz ist.
        let top = dateLine.map { Self.wide(CTLineCreateWithAttributedString(Self.string(head, font(11, .bold), accent))) + 18 + Self.wide($0) } ?? 0
        return CGSize(width: ceil(max(fit.width, top) + 1)*Self.mm + 2*Self.padX, height: ceil(fit.height + 1)*Self.mm + 2*Self.padY)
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
    func draw(_ c: CGContext, _ data: MapData) { drawMap(c, data); if !bare { drawInfo(c, at: infoFrame.origin) } }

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
        let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(infoText), CFRange(), CGPath(rect: area, transform: nil), nil)
        CTFrameDraw(frame, c)
        if let line = dateLine {
            // Auf derselben Grundlinie wie „Etappe“.
            var start = CGPoint.zero; CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 1), &start)
            c.textPosition = CGPoint(x: (box.width - 2*Self.padX)/Self.mm - Self.wide(line), y: start.y); CTLineDraw(line, c)
        }
        c.restoreGState()
    }

    /// Alles außer dem Infofeld. Namen halten Abstand dazu, damit keiner halb verdeckt ist.
    func drawMap(_ c: CGContext, _ data: MapData) {
        let look = MapLook.of(style), rgb = { (v: Int) in MapLook.rgb(v) }
        let side = unit/Double(1 << zoom), sorted = data.tiles.sorted { ($0.key.x, $0.key.y) < ($1.key.x, $1.key.y) }
        let placed = sorted.map { key, tile -> (CGAffineTransform, MapTile) in
            let o = point(Double(key.x)/Double(1 << zoom), Double(key.y)/Double(1 << zoom))
            return (CGAffineTransform(a: side, b: 0, c: 0, d: side, tx: o.x, ty: o.y), tile)
        }
        c.saveGState(); c.clip(to: format.page)
        c.setFillColor(rgb(look.land)); c.fill(format.page)
        func each(_ layer: String, _ body: (MapTile.Feature) -> Void) {
            for (t, tile) in placed { for f in tile.layers[layer] ?? [] { c.saveGState(); c.concatenate(t); c.addPath(f.path); c.restoreGState(); body(f); c.beginPath() } }
        }
        // Große Flächen sind in den Daten in Streifen zerschnitten. Ein hauchdünner Rand in derselben Farbe schließt die Fugen.
        func areas(_ layer: String, seam: Double = 0, _ color: (MapTile.Feature) -> CGColor?) {
            c.setLineJoin(.round); c.setLineWidth(max(seam, 0.01))
            each(layer) { f in if f.kind == .area, let color = color(f) { c.setFillColor(color); c.setStrokeColor(color); c.drawPath(using: seam > 0 ? .fillStroke : .fill) } }
        }
        areas("landcover", seam: 0.12) { look.cover[$0["class"]].map(rgb) }
        areas("landuse", seam: 0.12) { ["residential", "commercial", "industrial", "retail", "suburb", "quarter", "neighbourhood"].contains($0["class"]) ? rgb(look.built) : nil }
        if let aero = look.aero { areas("aeroway") { _ in rgb(aero) } }
        // Dieselbe geglättete Fläche für Linien und Zahlen, damit die Zahlen genau auf den Linien sitzen.
        let field = look.contours != nil && contourStep != nil ? data.heights?.smoothed(2) : nil
        if let heights = data.heights { relief(c, heights, field, look.contours) }
        each("waterway") { f in
            guard f.kind == .line, f["brunnel"] != "tunnel", !look.calm || f["class"] == "river" else { return }
            c.setLineCap(.round); c.setLineJoin(.round); c.setStrokeColor(rgb(look.river))
            c.setLineWidth(f["class"] == "river" ? 0.3 : 0.12); c.strokePath()
        }
        areas("water", seam: 0.06) { _ in rgb(look.sea) }
        if let shore = look.shore { coast(c, placed, rgb(shore)) }

        // Erst alle Ränder, dann alle Füllungen, sonst schneiden sich Straßen an Kreuzungen.
        struct Road { let classes: Set<String>, width: Double, edge: Double, fill: CGColor, rim: CGColor }
        let fine = zoom >= 11 && !look.calm
        func road(_ classes: Set<String>, _ width: Double, _ edge: Double, _ color: (Int, Int)) -> Road { Road(classes: classes, width: look.calm ? width*0.6 : width, edge: look.calm ? 0 : edge, fill: rgb(color.0), rim: rgb(color.1)) }
        let roads = [
            road(["path", "track"], fine ? 0.1 : 0, 0, (look.path, look.path)), road(["minor", "service", "busway"], look.calm ? 0 : fine ? 0.22 : 0.14, 0.08, look.minor),
            road(["tertiary"], 0.38, 0.1, look.tertiary), road(["secondary"], 0.5, 0.1, look.secondary), road(["primary"], 0.62, 0.12, look.primary), road(["trunk", "motorway"], 0.8, 0.13, look.trunk),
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
        strokes(["rail"], 0.22, rgb(look.rail), tunnel: false); strokes(["rail"], 0.18, MapLook.rgb(look.rail, 0.6), tunnel: true, dash: [0.6, 0.6])
        strokes(["ferry"], 0.2, rgb(look.river), tunnel: false, dash: [1.2, 0.8])
        each("boundary") { f in
            guard f.kind == .line, f["admin_level"] == "2", f["maritime"] != "1" else { return }
            c.setLineCap(.butt); c.setLineDash(phase: 0, lengths: [2.2, 0.8, 0.5, 0.8]); c.setLineWidth(0.4); c.setStrokeColor(rgb(look.border)); c.strokePath()
        }
        c.setLineDash(phase: 0, lengths: [])

        let route = route
        c.setLineCap(.round); c.setLineJoin(.round)
        c.addPath(route); c.setLineWidth(2.0); c.setStrokeColor(CGColor(gray: 1, alpha: 0.85)); c.strokePath()
        c.addPath(route); c.setLineWidth(1.05); c.setStrokeColor(accent.cgColor); c.strokePath()
        var marks = [CGRect]()
        // Übersichtskarte: ein kleiner Punkt an jedem Etappenort.
        for p in (stage.whole?.stops ?? []).flatMap({ [$0.from, $0.to] }).map(spot) {
            let dot = CGRect(x: p.x - 0.8, y: p.y - 0.8, width: 1.6, height: 1.6)
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: dot.insetBy(dx: -0.45, dy: -0.45))
            c.fillEllipse(in: dot); c.setStrokeColor(accent.cgColor); c.setLineWidth(0.5); c.strokeEllipse(in: dot)
            marks.append(dot.insetBy(dx: -0.4, dy: -0.4))
        }
        if let a = stage.first, let b = stage.last {
            let start = point(WorldBox.x(a.longitude), WorldBox.y(a.latitude)), goal = point(WorldBox.x(b.longitude), WorldBox.y(b.latitude))
            for (p, color) in [(goal, accent.cgColor), (start, CGColor(gray: 1, alpha: 1))] {
                let dot = CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)
                c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: dot.insetBy(dx: -0.8, dy: -0.8))
                c.setFillColor(color); c.fillEllipse(in: dot); c.setStrokeColor(accent.cgColor); c.setLineWidth(0.7); c.strokeEllipse(in: dot)
                marks.append(dot.insetBy(dx: -1, dy: -1))
            }
        }
        marks += badges(c, marks)
        let taken = labels(c, placed, route, marks, look, data.heights)
        if let field { numbers(c, heightMarks(field, taken: taken, route: route, placed), look) }
        drawFoot(c)
        c.restoreGState()
    }

    private func spot(_ p: [Double]) -> CGPoint { point(WorldBox.x(p[1]), WorldBox.y(p[0])) }
    /// Nummern der Etappen in Kreisen in der Farbe der Route, jede in der Mitte ihrer Strecke. Liegt dort schon etwas, rückt sie daneben.
    private func badges(_ c: CGContext, _ marks: [CGRect]) -> [CGRect] {
        var boxes = [CGRect](), area = format.trim.insetBy(dx: 4, dy: 4); area.size.height -= 5
        let font = NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .bold)
        for stop in stage.whole?.stops ?? [] {
            let text = "\(stop.number)", wide = Self.wide(text, font), w = max(4.4, wide + 2), at = spot(stop.middle)
            func box(_ p: CGPoint) -> CGRect { CGRect(x: p.x - w/2, y: p.y - 2.2, width: w, height: 4.4) }
            var around = [CGPoint.zero]
            for r in [3.4, 5.0, 7.0] { for i in 0..<8 { let turn = Double(i)*Double.pi/4; around.append(CGPoint(x: cos(turn)*r, y: sin(turn)*r)) } }
            let frames = around.map { box(CGPoint(x: at.x + $0.x, y: at.y + $0.y)) }
            let full: [CGRect] = boxes + marks + covered
            func free(_ b: CGRect) -> Bool { let wide = b.insetBy(dx: -0.4, dy: -0.4); return area.contains(b) && !full.contains { $0.intersects(wide) } }
            let b: CGRect = frames.first(where: free) ?? frames[0]
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.addPath(CGPath(roundedRect: b.insetBy(dx: -0.4, dy: -0.4), cornerWidth: 2.6, cornerHeight: 2.6, transform: nil)); c.fillPath()
            c.setFillColor(accent.cgColor); c.addPath(CGPath(roundedRect: b, cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)); c.fillPath()
            write(c, text, font, MapLettering.onAccent(sign.route), CGPoint(x: b.midX - wide/2, y: b.midY + Double(font.capHeight)*Self.mm/2))
            boxes.append(b.insetBy(dx: -0.4, dy: -0.4))
        }
        return boxes
    }

    // MARK: Gelände
    /// Stufe der Höhendaten: etwa ein Punkt je 0,2 mm auf dem Papier.
    var heightZoom: Int { min(14, max(5, Int(log2(unit/(256*0.2)).rounded()))) }
    var heightTiles: [TileKey] {
        guard style.hilly else { return [] }
        let n = 1 << heightZoom, side = unit/Double(n), o = point(0, 0), p = format.page
        func range(_ from: Double, _ to: Double) -> ClosedRange<Int> { let a = min(n - 1, max(0, Int((from/side).rounded(.down)))); return a...min(n - 1, max(a, Int((to/side).rounded(.down)))) }
        let xs = range(p.minX - o.x, p.maxX - o.x), ys = range(p.minY - o.y, p.maxY - o.y)
        return xs.flatMap { x in ys.map { TileKey(z: heightZoom, x: x, y: $0) } }
    }
    /// Abstand der Höhenlinien in Metern; nil, wenn sie bei diesem Maßstab zu dicht lägen.
    var contourStep: Float? { scale <= 30_000 ? 20 : scale <= 60_000 ? 40 : scale <= 100_000 ? 100 : nil }
    /// Lage der Höhendaten auf dem Papier: linke obere Ecke und Millimeter je Punkt.
    private func ground(_ heights: Heights) -> (CGPoint, Double) { let n = Double(1 << heights.zoom); return (point(Double(heights.x0)/n, Double(heights.y0)/n), unit/n/256) }
    private func relief(_ c: CGContext, _ heights: Heights, _ field: Heights?, _ contours: Int?) {
        let (o, dot) = ground(heights), cell = dot*scale/1000
        let rect = CGRect(x: o.x, y: o.y, width: Double(heights.w)*dot, height: Double(heights.h)*dot)
        // Flache Maßstäbe überhöhen, sonst sieht man aus großer Entfernung keine Berge.
        let boost = min(3.2, max(1.3, pow(scale/25_000, 0.33)*1.3))
        if let shade = heights.smoothed(1).shade(cell: cell, boost: boost, dark: 0x3E4A5C, light: 0xFFFDF2) {
            c.saveGState(); c.interpolationQuality = .high; c.translateBy(x: rect.minX, y: rect.maxY); c.scaleBy(x: 1, y: -1); c.draw(shade, in: CGRect(origin: .zero, size: rect.size)); c.restoreGState()
        }
        if let color = contours, let field, let step = contourStep {
            let (thin, bold) = field.lines(step)
            for (path, width, alpha) in [(thin, 0.09, 0.55), (bold, 0.18, 0.7)] {
                c.saveGState(); c.translateBy(x: rect.minX, y: rect.minY); c.scaleBy(x: dot, y: dot); c.addPath(path); c.restoreGState()
                c.setLineWidth(width); c.setLineCap(.round); c.setStrokeColor(MapLook.rgb(color, alpha)); c.strokePath()
            }
        }
    }
    /// Höhenangabe an einer Höhenlinie. `angle` dreht sie in die Richtung der Linie, im Uhrzeigersinn.
    struct HeightMark { let meters: Int, at: CGPoint, angle: Double, box: CGRect }
    private static let markFont = NSFont.monospacedDigitSystemFont(ofSize: 5.5, weight: .medium)
    /// Sucht Stellen, an denen eine Linie gerade genug für ihre Zahl ist und nichts anderes steht. Dicke Linien zuerst.
    func heightMarks(_ field: Heights, taken: [CGRect], route: CGPath, _ placed: [(CGAffineTransform, MapTile)]) -> [HeightMark] {
        guard let step = contourStep else { return [] }
        let (o, dot) = ground(field), area = format.trim.insetBy(dx: 4, dy: 4), tall = Double(Self.markFont.capHeight)*Self.mm
        let (most, air) = scale <= 30_000 ? (14, 30.0) : scale <= 60_000 ? (12, 34.0) : (10, 38.0)
        func height(_ p: CGPoint) -> Double? { field.at((p.x - o.x)/dot - 0.5, (p.y - o.y)/dot - 0.5) }
        struct Spot { let level: Int, at: CGPoint, angle: Double, width: Double, bold: Bool, bend: Double }
        var spots = [Spot]()
        // Ein Raster von 1 mm reicht, um jede brauchbare Stelle zu finden.
        let grid = max(1, Int(1/dot))
        for y in stride(from: max(0, Int((area.minY - o.y)/dot)), to: min(field.h, Int((area.maxY - o.y)/dot)), by: grid) {
            for x in max(0, Int((area.minX - o.x)/dot))..<max(0, min(field.w - 1, Int((area.maxX - o.x)/dot))) {
                let a = field.m[y*field.w + x], b = field.m[y*field.w + x + 1], line = (max(a, b)/step).rounded(.down)
                guard line >= 1, min(a, b) < line*step, a != b else { continue }
                let level = line*step, at = CGPoint(x: o.x + (Double(x) + 0.5 + Double((level - a)/(b - a)))*dot, y: o.y + (Double(y) + 0.5)*dot)
                guard let l = height(CGPoint(x: at.x - 0.4, y: at.y)), let r = height(CGPoint(x: at.x + 0.4, y: at.y)), let u = height(CGPoint(x: at.x, y: at.y - 0.4)), let d = height(CGPoint(x: at.x, y: at.y + 0.4)) else { continue }
                let gx = (r - l)/0.8, gy = (d - u)/0.8, slope = hypot(gx, gy)
                // Im Steilhang lägen die Nachbarlinien unter der Zahl, im Flachen ist die Linie zu unruhig.
                guard slope > Double(step)/25, slope < Double(step)/1.1 else { continue }
                var angle = atan2(gx, -gy); if angle > .pi/2 { angle -= .pi } else if angle <= -.pi/2 { angle += .pi }
                let digits = StageFacts.whole(Double(level)), width = Self.wide(digits, Self.markFont), half = width/2 + 0.8
                var bend = 0.0
                for t in [-1, -0.5, 0.5, 1] {
                    guard let h = height(CGPoint(x: at.x + cos(angle)*half*t, y: at.y + sin(angle)*half*t)) else { bend = 9; break }
                    bend = max(bend, abs(h - Double(level))/slope)
                }
                if bend < 0.45 { spots.append(Spot(level: Int(level), at: at, angle: angle, width: width, bold: Int(line) % 5 == 0, bend: bend + abs(angle)*0.12)) }
            }
        }
        spots.sort { ($0.bold ? 0 : 1, $0.bend, $0.at.x, $0.at.y) < ($1.bold ? 0 : 1, $1.bend, $1.at.x, $1.at.y) }
        // Umrisse von Straßen und Gewässern schon in Millimetern, nur einmal umgerechnet.
        var streets = [CGPath](), lakes = [CGPath]()
        for (t, tile) in placed {
            var t = t
            for f in tile.layers["transportation"] ?? [] where f.kind == .line && !["path", "track", "ferry"].contains(f["class"]) { if let p = f.path.copy(using: &t) { streets.append(p) } }
            for f in tile.layers["water"] ?? [] where f.kind == .area { if let p = f.path.copy(using: &t) { lakes.append(p) } }
        }
        var marks = [HeightMark]()
        for s in spots {
            if marks.count >= most { break }
            if marks.contains(where: { hypot($0.at.x - s.at.x, $0.at.y - s.at.y) < air }) { continue }
            let w = s.width + 0.8, h = tall + 0.8, bw = abs(cos(s.angle))*w + abs(sin(s.angle))*h, bh = abs(sin(s.angle))*w + abs(cos(s.angle))*h
            let box = CGRect(x: s.at.x - bw/2, y: s.at.y - bh/2, width: bw, height: bh), wide = box.insetBy(dx: -1, dy: -1)
            if !area.contains(box) || taken.contains(where: { $0.intersects(wide) }) || route.crosses(wide) || streets.contains(where: { $0.crosses(box) }) { continue }
            if lakes.contains(where: { $0.crosses(box) || ($0.boundingBox.contains(s.at) && $0.contains(s.at)) }) { continue }
            marks.append(HeightMark(meters: s.level, at: s.at, angle: s.angle, box: box))
        }
        return marks
    }
    private func numbers(_ c: CGContext, _ marks: [HeightMark], _ look: MapLook) {
        for m in marks {
            let text = StageFacts.whole(Double(m.meters))
            c.saveGState(); c.translateBy(x: m.at.x, y: m.at.y); c.rotate(by: m.angle)
            write(c, text, Self.markFont, Self.brown, CGPoint(x: -Self.wide(text, Self.markFont)/2, y: Double(Self.markFont.capHeight)*Self.mm/2), halo: MapLook.ns(look.land))
            c.restoreGState()
        }
    }
    /// Höhe eines Bergs. Fehlt sie in den Kartendaten oder ist sie dort offensichtlich vertippt, kommt sie gerundet aus den Höhendaten: der höchste Punkt im Umkreis von 150 m.
    func summit(_ ele: String, _ p: CGPoint, _ heights: Heights?) -> String {
        let given = Double(ele), told = given.map { " " + StageFacts.whole($0) + "\u{00A0}m" } ?? ""
        guard let heights else { return told }
        let (o, dot) = ground(heights), r = max(1, Int((150_000/scale/dot).rounded())), x = Int((p.x - o.x)/dot), y = Int((p.y - o.y)/dot)
        guard x >= r, y >= r, x + r < heights.w, y + r < heights.h else { return told }
        let top = Double((y - r...y + r).flatMap { j in (x - r...x + r).map { heights.m[j*heights.w + $0] } }.max()!)
        if let given, abs(given - top) <= 200 { return told }
        return top >= 10 ? " ca. " + StageFacts.whole((top/10).rounded()*10) + "\u{00A0}m" : ""
    }
    /// Dunkler Saum innen am Ufer, wie mit dem Pinsel gezogen.
    private func coast(_ c: CGContext, _ placed: [(CGAffineTransform, MapTile)], _ color: CGColor) {
        let k = 8.0, w = Int(format.width*k), h = Int(format.height*k), gray = CGColorSpaceCreateDeviceGray()
        guard let m = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        m.setFillColor(gray: 0, alpha: 1); m.fill(CGRect(x: 0, y: 0, width: w, height: h)); m.translateBy(x: 0, y: Double(h)); m.scaleBy(x: k, y: -k)
        m.setFillColor(gray: 1, alpha: 1); m.setStrokeColor(gray: 1, alpha: 1); m.setLineWidth(0.06)
        for (t, tile) in placed { for f in tile.layers["water"] ?? [] where f.kind == .area { m.saveGState(); m.concatenate(t); m.addPath(f.path); m.restoreGState(); m.drawPath(using: .fillStroke) } }
        guard let water = m.makeImage() else { return }
        let ci = CIImage(cgImage: water), soft = ci.clampedToExtent().applyingGaussianBlur(sigma: 0.55*k).cropped(to: ci.extent)
        // Wasser × (1 − weich): am Ufer hell, zur Mitte hin null.
        let rim = soft.applyingFilter("CIColorInvert").applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": ci])
        guard let mask = CIContext(options: [.workingColorSpace: NSNull()]).createCGImage(rim, from: ci.extent, format: .L8, colorSpace: gray) else { return }
        c.saveGState(); c.translateBy(x: 0, y: format.height); c.scaleBy(x: 1, y: -1); let r = CGRect(x: 0, y: 0, width: format.width, height: format.height)
        c.clip(to: r, mask: mask); c.setFillColor(color); c.fill(r); c.restoreGState()
    }

    // MARK: Namen
    private struct Label { let text: String, size: Double, weight: NSFont.Weight, italic: Bool, color: NSColor, at: CGPoint, order: Double, dot: Bool; var end = false, water = false, small = false
        /// Abstand zwischen den Buchstaben in Punkt und mögliche Plätze, nur bei Landschaften.
        var kern = 0.0, spots = [CGPoint]()
        /// Etappenort auf der Übersichtskarte.
        var stop = false
    }
    /// Je kleiner der Maßstab, desto weniger Namen: `air` ist der Abstand in Millimetern, `big` lässt Weiler, Ortsteile und Inseln abseits der Strecke weg.
    private var thinning: (air: Double, peaks: Int, waters: Int, rivers: Int, big: Bool) {
        scale <= 60_000 ? (8, 10, 12, 8, false) : scale <= 125_000 ? (16, 8, 9, 7, true) : scale <= 250_000 ? (22, 6, 8, 6, true) : (28, 5, 7, 6, true)
    }

    private static let brown = NSColor(srgbRed: 0.42, green: 0.33, blue: 0.24, alpha: 1)
    /// Schreibt alle Namen und gibt zurück, welche Stellen danach belegt sind.
    private func labels(_ c: CGContext, _ placed: [(CGAffineTransform, MapTile)], _ route: CGPath, _ marks: [CGRect], _ look: MapLook, _ heights: Heights?) -> [CGRect] {
        let area = format.trim.insetBy(dx: 3, dy: 3), blue = MapLook.ns(look.water), ink = MapLook.ns(look.ink), halo = MapLook.ns(look.halo)
        // Orte nah an der Strecke sind wichtiger als gleich große weiter weg.
        let near = route.copy(strokingWithWidth: 12, lineCap: .round, lineJoin: .round, miterLimit: 1)
        var all = regions(placed, look)
        // Große Seen zuerst: Ausdehnung der Wasserfläche an dieser Stelle in Millimetern.
        let lakes = placed.flatMap { t, tile in (tile.layers["water"] ?? []).compactMap { f -> CGPath? in var t = t; return f.kind == .area ? f.path.copy(using: &t) : nil } }
        func reach(_ p: CGPoint) -> Double { lakes.filter { $0.boundingBox.contains(p) && $0.contains(p) }.map { max($0.boundingBox.width, $0.boundingBox.height) }.max() ?? 0 }
        // Start und Ziel heißen auf der Karte immer so wie im Infofeld und kommen zuerst dran.
        for (spot, name) in [(stage.first, stage.start), (stage.last, stage.goal)] {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let spot, !name.isEmpty, !all.contains(where: { $0.text == name }) else { continue }
            all.append(Label(text: name, size: 12, weight: .bold, italic: false, color: ink, at: point(WorldBox.x(spot.longitude), WorldBox.y(spot.latitude)), order: -20, dot: true, end: true))
        }
        // Je Ort ein Name: der häufigste, sonst der kürzeste. „Hovden“ sagt mehr als „Canyon-Runde von Hovden“.
        let stops = (stage.whole?.stops ?? []).flatMap { [($0.from, $0.start), ($0.to, $0.goal)] }.map { ($0.0, $0.1.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let often = Dictionary(stops.map { ($0.1, 1) }, uniquingKeysWith: +)
        for (at, name) in stops.sorted(by: { (-often[$0.1]!, $0.1.count, $0.1) < (-often[$1.1]!, $1.1.count, $1.1) }) {
            let p = spot(at)
            if !name.isEmpty, !all.contains(where: { $0.text == name || (($0.stop || $0.end) && hypot($0.at.x - p.x, $0.at.y - p.y) < 3) }) { all.append(Label(text: name, size: 9.5, weight: .semibold, italic: false, color: ink, at: p, order: -18, dot: true, stop: true)) }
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
                guard let (size, weight, order) = styles[f["class"]], !look.calm || order < 25 else { return nil }
                let small = f["class"] == "hamlet" || f["class"] == "suburb" || f["class"] == "island"
                return Label(text: name, size: size, weight: weight, italic: f["class"] == "island", color: ink, at: p, order: order + Double(min(f.rank, 30))/10 - (near.contains(p) ? 15 : 0), dot: !small || f["class"] == "hamlet", small: small)
            }
            add("water_name") { f, name, p in (look.calm && f["class"] == "lake" && !near.contains(p)) || (stage.whole != nil && ["strait", "bay"].contains(f["class"])) || (scale > 60_000 && ["strait", "bay"].contains(f["class"]) && reach(p) < 25) ? nil : Label(text: name, size: f["class"] == "ocean" || f["class"] == "sea" ? 11 : 7.5, weight: .regular, italic: true, color: blue, at: p, order: 30 + (f["class"] == "lake" ? 4 - min(4, reach(p)/10) : 4.5) - (near.contains(p) ? 2 : 0), dot: false, water: true) }
            add("mountain_peak") { f, name, p in
                guard !look.calm, f["class"] == "peak" || f["class"] == "volcano" else { return nil }
                return Label(text: "▲ " + name + summit(f["ele"], p, heights), size: 6.5, weight: .regular, italic: false, color: Self.brown, at: p, order: 50 + Double(min(f.rank, 30))/10, dot: false)
            }
        }
        all.sort { ($0.order, $0.text, $0.at.x) < ($1.order, $1.text, $1.at.x) }
        var taken = marks + covered.map { $0.insetBy(dx: -1.5, dy: -1.5) } + feet, ends = [CGRect](), seen = [String: [CGPoint]](), quiet = 0, waters = 0, set = [CGPoint]()
        let few = thinning
        func place(_ l: Label) {
            // Dieselbe Stelle steckt oft in zwei benachbarten Kacheln.
            if seen[l.text]?.contains(where: { hypot($0.x - l.at.x, $0.y - l.at.y) < 40 }) == true { return }
            if l.order >= 50, quiet >= few.peaks { return }
            if l.water, waters >= few.waters { return }
            // Orte an der Strecke dürfen dichter stehen als die übrigen.
            let close = near.contains(l.at)
            if !l.end, !close, few.big && l.small { return }
            let air = close ? few.air*0.4 : l.water ? few.air*0.5 : few.air
            if !l.end, !l.stop, l.spots.isEmpty, set.contains(where: { hypot($0.x - l.at.x, $0.y - l.at.y) < air }) { return }
            let font = Self.font(l.size, l.weight, italic: l.italic)
            let line = CTLineCreateWithAttributedString(Self.string(l.text, font, l.color, l.kern))
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)*Self.mm, up = Double(font.capHeight)*Self.mm, h = l.size*Self.mm*1.05, gap = l.end ? 3.4 : l.stop ? 2.2 : l.dot ? 1.3 : 0
            // Rechts, links, oben, unten: die erste freie Stelle gewinnt.
            var options: [CGPoint] = l.dot ? [CGPoint(x: l.at.x + gap, y: l.at.y + up/2), CGPoint(x: l.at.x - gap - w, y: l.at.y + up/2), CGPoint(x: l.at.x - w/2, y: l.at.y - gap), CGPoint(x: l.at.x - w/2, y: l.at.y + gap + up)]
                : [CGPoint(x: l.at.x - w/2, y: l.at.y + up/2)]
            if l.water { for (dx, dy) in [(0.0, -3.0), (0, 3), (-5, 0), (5, 0)] { options.append(CGPoint(x: options[0].x + dx, y: options[0].y + dy)) } }
            if !l.spots.isEmpty { options = l.spots.map { CGPoint(x: $0.x - w/2, y: $0.y + up/2) } }
            if l.end {
                // Bei Rundtouren liegen Start und Ziel aufeinander. Dann rückt ein Name am Rand nach innen oder eine Zeile weiter.
                let x = min(max(l.at.x - w/2, area.minX + 0.6), area.maxX - w - 0.6)
                for row in [0.0, 1] { options += [CGPoint(x: x, y: l.at.y - gap - row*(h + 1)), CGPoint(x: x, y: l.at.y + gap + up + row*(h + 1))] }
            }
            func box(_ p: CGPoint) -> CGRect { CGRect(x: p.x - 0.5, y: p.y - up - 0.6, width: w + 1, height: h + 0.8) }
            let free = options.filter { p in let b = box(p); return area.contains(b) && !taken.contains { $0.intersects(b) } }
            // Lieber neben der Strecke als darauf.
            guard let p = free.first(where: { !route.crosses(box($0)) }) ?? (l.order < 25 && l.spots.isEmpty ? free.first : nil) ?? (l.end ? options.first { let b = box($0); return area.contains(b) && !ends.contains { $0.intersects(b) } } : nil) else { return }
            if l.order >= 50 { quiet += 1 }; if l.water { waters += 1 }; if l.spots.isEmpty { set.append(l.at) }
            seen[l.text, default: []].append(l.at); taken.append(box(p)); if l.end { ends.append(box(p)) }
            let covered = marks.contains { $0.contains(l.at) }
            if l.dot, !l.end, !l.stop, !covered {
                let r = l.size > 10 ? 0.65 : 0.45, dot = CGRect(x: l.at.x - r, y: l.at.y - r, width: 2*r, height: 2*r)
                c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: dot.insetBy(dx: -0.25, dy: -0.25)); c.setFillColor(ink.cgColor); c.fillEllipse(in: dot)
                taken.append(dot.insetBy(dx: -0.4, dy: -0.4))
            }
            write(c, l.text, font, l.color, p, halo: halo, kern: l.kern)
        }
        // Berge sind am unwichtigsten, Flüsse kommen deshalb davor.
        for l in all where l.order < 50 { place(l) }
        for river in rivers(placed, taken: taken, route: route, near: look.calm ? near : nil, lakes: lakes, most: few.rivers) {
            for (letter, p, angle) in river.letters + river.letters.map({ ($0.0, $0.1, $0.2 + 10*Double.pi) }) {
                // Erst alle hellen Ränder, dann alle Buchstaben, sonst deckt ein Rand den Nachbarn zu.
                c.saveGState(); c.translateBy(x: p.x, y: p.y); c.rotate(by: angle)
                write(c, letter, Self.riverFont, blue, .zero, halo: angle < 5*Double.pi ? halo : nil); c.restoreGState()
            }
            taken += river.boxes
        }
        for l in all where l.order >= 50 { place(l) }
        return taken
    }
    /// Name einer Landschaft aus dem Namen ihres Schutzgebiets, sonst nil: „Hardangervidda nasjonalpark“ liegt auf der Hochebene Hardangervidda.
    static func region(_ name: String, _ kind: String) -> String? {
        for end in [" nasjonalpark", " landskapsvernområde"] where name.hasSuffix(end) {
            let short = String(name.dropLast(end.count))
            // Bei kleineren Schutzgebieten nur Hochflächen und Gebirge, keine Täler, Ufer oder Inseln.
            return kind == "national_park" || short.range(of: "(vidda|vidde|hei|heia|heio|heii|heiane|heiene|fjell|fjellet|fjella)( |$)", options: [.regularExpression, .caseInsensitive]) != nil ? short : nil
        }
        return kind == "national_park" ? name : nil
    }
    /// Hochebenen und Gebirge: weit gesperrte Großbuchstaben, die im sichtbaren Teil ihres Gebiets liegen.
    private func regions(_ placed: [(CGAffineTransform, MapTile)], _ look: MapLook) -> [Label] {
        var found = [String: (paths: [CGPath], park: Bool)]()
        for (t, tile) in placed { for f in tile.layers["park"] ?? [] where f.kind == .area {
            var t = t
            guard let name = Self.region(f["name:latin"].isEmpty ? f["name"] : f["name:latin"], f["class"]), !name.isEmpty, let path = f.path.copy(using: &t) else { continue }
            found[name, default: ([], false)].paths.append(path); if f["class"] == "national_park" { found[name]!.park = true }
        } }
        let area = format.trim.insetBy(dx: 6, dy: 6), step = 5.0
        var result = [(Label, Int)]()
        for (name, (paths, park)) in found {
            func inside(_ p: CGPoint) -> Bool { paths.contains { $0.boundingBox.contains(p) && $0.contains(p) } }
            let long = name.count > 18, text = name.uppercased(with: Locale(identifier: "nb")), size = long ? 7.5 : park ? 12.0 : 9, kern = long ? 1.5 : park ? 4.0 : 2.5
            let half = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(Self.string(text, Self.font(size, .medium), .black, kern)), nil, nil, nil)*Self.mm/2
            var hits = [CGPoint]()
            for y in stride(from: area.minY, through: area.maxY, by: step) { for x in stride(from: area.minX, through: area.maxX, by: step) where inside(CGPoint(x: x, y: y)) { hits.append(CGPoint(x: x, y: y)) } }
            guard hits.count >= 10 else { continue }
            let mid = CGPoint(x: hits.map(\.x).reduce(0, +)/Double(hits.count), y: hits.map(\.y).reduce(0, +)/Double(hits.count))
            // Der Name darf höchstens an den Enden etwas aus dem Gebiet ragen.
            let spots = hits.filter { p in [-0.75, 0.75].allSatisfy { inside(CGPoint(x: p.x + half*$0, y: p.y)) } }.sorted { hypot($0.x - mid.x, ($0.y - mid.y)*1.5) < hypot($1.x - mid.x, ($1.y - mid.y)*1.5) }
            guard let first = spots.first else { continue }
            result.append((Label(text: text, size: size, weight: .medium, italic: false, color: MapLook.ns(look.region), at: first, order: park ? 22 : 24, dot: false, kern: kern, spots: spots), hits.count + (park ? 100_000 : 0)))
        }
        return result.sorted { ($0.1, $0.0.text) > ($1.1, $1.0.text) }.prefix(scale <= 60_000 ? 1 : 3).map(\.0)
    }

    struct River { let name: String, letters: [(String, CGPoint, Double)], boxes: [CGRect] }
    private static let riverFont = font(7, .regular, italic: true)
    /// Flussnamen folgen dem Lauf des Flusses, die längsten zuerst. Mit `near` nur Flüsse an der Strecke.
    func rivers(_ placed: [(CGAffineTransform, MapTile)], taken: [CGRect], route: CGPath, near: CGPath?, lakes: [CGPath], most: Int) -> [River] {
        let area = format.trim.insetBy(dx: 4, dy: 4), kinds: Set<String> = scale <= 60_000 ? ["river", "stream", "canal"] : ["river", "canal"]
        var lines = [String: [[CGPoint]]]()
        for (t, tile) in placed { for f in tile.layers["waterway"] ?? [] where f.kind == .line && kinds.contains(f["class"]) && f["brunnel"] != "tunnel" {
            let name = f["name:latin"].isEmpty ? f["name"] : f["name:latin"]; if name.isEmpty { continue }
            var parts = [[CGPoint]](); f.path.applyWithBlock { e in let p = e.pointee.points[0].applying(t); if e.pointee.type == .moveToPoint { parts.append([p]) } else if e.pointee.type == .addLineToPoint, !parts.isEmpty { parts[parts.count - 1].append(p) } }
            lines[name, default: []] += parts
        } }
        func length(_ l: [CGPoint]) -> Double { zip(l, l.dropFirst()).reduce(0) { $0 + (area.contains($1.0) ? hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) : 0) } }
        let order = lines.map { ($0.key, $0.value, $0.value.map(length).reduce(0, +)) }.sorted { ($0.2, $1.0) > ($1.2, $0.0) }
        var used = taken, result = [River]()
        for (name, parts, _) in order {
            if result.count >= most { break }
            if let river = river(name, parts, area, used, route, near, lakes) {
                result.append(river)
                // Zwischen zwei Flussnamen bleibt Luft, auf Übersichtskarten mehr.
                let air = thinning.air*0.6; used += river.boxes.map { $0.insetBy(dx: -air, dy: -air) }
            }
        }
        return result
    }
    private func river(_ name: String, _ parts: [[CGPoint]], _ area: CGRect, _ taken: [CGRect], _ route: CGPath, _ near: CGPath?, _ lakes: [CGPath]) -> River? {
        let step = 0.5, up = Double(Self.riverFont.capHeight)*Self.mm, letters = name.map(String.init), widths = letters.map { Self.wide($0, Self.riverFont) + 0.12 }, wide = widths.reduce(0, +)
        var options = [(Double, River)]()
        for part in parts {
            // Gleichmäßige Punkte, danach geglättet, damit die Schrift nicht jede kleine Schleife mitmacht.
            var dots = [CGPoint](), rest = 0.0
            for (a, b) in zip(part, part.dropFirst()) {
                let d = hypot(b.x - a.x, b.y - a.y); var at = rest
                while at < d { dots.append(CGPoint(x: a.x + (b.x - a.x)*at/d, y: a.y + (b.y - a.y)*at/d)); at += step }
                rest = at - d
            }
            guard Double(dots.count)*step > wide + 1 else { continue }
            var soft = dots
            for _ in 0..<2 { let now = soft; for i in now.indices { let k = min(5, i, now.count - 1 - i), w = now[i - k...i + k]; soft[i] = CGPoint(x: w.map(\.x).reduce(0, +)/Double(w.count), y: w.map(\.y).reduce(0, +)/Double(w.count)) } }
            for from in stride(from: 0, to: soft.count, by: 3) {
                guard area.contains(soft[from]) else { continue }
                // So viele Punkte, wie der Name lang ist.
                var run = [soft[from]], along = [0.0], i = from + 1, off = 0.0
                while i < soft.count, along.last! < wide + 0.6 { along.append(along.last! + hypot(soft[i].x - run.last!.x, soft[i].y - run.last!.y)); run.append(soft[i]); off = max(off, hypot(soft[i].x - dots[i].x, soft[i].y - dots[i].y)); i += 1 }
                guard along.last! >= wide + 0.5, off < 1.3 else { continue }
                if run.last!.x < run[0].x { let all = along.last!; run.reverse(); along = along.reversed().map { all - $0 } }
                func at(_ s: Double) -> CGPoint { let k = max(1, along.firstIndex { $0 >= s } ?? along.count - 1), d = max(1e-6, along[k] - along[k - 1]), u = (s - along[k - 1])/d; return CGPoint(x: run[k - 1].x + (run[k].x - run[k - 1].x)*u, y: run[k - 1].y + (run[k].y - run[k - 1].y)*u) }
                var places = [(CGPoint, Double)](), s = 0.25
                for w in widths { let a = at(max(0, s + w/2 - 0.8)), b = at(min(along.last!, s + w/2 + 0.8)); places.append((at(s + w/2), atan2(b.y - a.y, b.x - a.x))); s += w }
                let turns = zip(places, places.dropFirst()).map { abs($1.1 - $0.1) }, low = places.map(\.1).min()!, high = places.map(\.1).max()!
                guard (turns.max() ?? 0) < 0.3, high - low < 0.9, max(abs(low), abs(high)) < 1.6 else { continue }
                for (n, shift) in [-0.75, 0.75 + up].enumerated() {
                    let set = zip(zip(letters, widths), places).map { l, p in (l.0, CGPoint(x: p.0.x - cos(p.1)*l.1/2 - sin(p.1)*shift, y: p.0.y - sin(p.1)*l.1/2 + cos(p.1)*shift), p.1) }
                    let boxes = zip(set, widths).map { l, w -> CGRect in let m = CGPoint(x: l.1.x + cos(l.2)*w/2 + sin(l.2)*up/2, y: l.1.y + sin(l.2)*w/2 - cos(l.2)*up/2), r = max(w, up)/2 + 0.45; return CGRect(x: m.x - r, y: m.y - r, width: 2*r, height: 2*r) }
                    options.append((high - low + off*0.4 + Double(n)*0.15 + max(abs(low), abs(high))*0.2, River(name: name, letters: set, boxes: boxes)))
                }
            }
        }
        return options.sorted { $0.0 < $1.0 }.first { _, r in
            r.boxes.allSatisfy { b in
                let m = CGPoint(x: b.midX, y: b.midY)
                return area.contains(b) && near?.contains(m) != false && !taken.contains { $0.intersects(b) } && !route.crosses(b) && !lakes.contains { $0.boundingBox.contains(m) && $0.contains(m) }
            }
        }?.1
    }
    private func write(_ c: CGContext, _ text: String, _ font: NSFont, _ color: NSColor, _ p: CGPoint, halo: NSColor? = nil, kern: Double = 0) {
        c.saveGState(); c.translateBy(x: p.x, y: p.y); c.scaleBy(x: Self.mm, y: -Self.mm); c.textMatrix = .identity
        if let halo {
            // Heller Rand, damit der Name auch über Straßen lesbar bleibt.
            c.setLineJoin(.round); c.textPosition = .zero
            let style: [NSAttributedString.Key: Any] = [.font: font, .kern: kern, .strokeWidth: 260/font.pointSize, .strokeColor: halo.withAlphaComponent(0.9)]
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style)), c)
        }
        c.textPosition = .zero; CTLineDraw(CTLineCreateWithAttributedString(Self.string(text, font, color, kern)), c)
        c.restoreGState()
    }

    // MARK: Maßstab und Quelle
    var credit: String { "© OpenMapTiles  © OpenStreetMap-Mitwirkende · openstreetmap.org/copyright" + (style.hilly ? " · Höhen: Mapzen, © Kartverket, Copernicus (EU-DEM), USGS" : "") }
    /// Länge des Maßstabsbalkens in Kilometern, rund und zwischen 2 und 5 cm lang.
    var bar: Double { [0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000].last { $0*1_000_000/scale <= 50 } ?? 0.5 }
    private var footY: Double { format.trim.maxY - 5 }
    private static func wide(_ s: String, _ f: NSFont) -> Double { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(string(s, f, .black)), nil, nil, nil)*mm }
    private var footParts: (String, Double, Double) {
        let km = bar < 1 ? "500 m" : "\(Int(bar)) km", text = km + "  ·  Maßstab " + Tour.text(scale)
        return (text, Self.wide(text, Self.font(7, .medium)), Self.wide(credit, Self.font(5.5, .regular)))
    }
    private var feet: [CGRect] {
        let (_, a, b) = footParts, t = format.trim
        return [CGRect(x: t.minX + 5, y: footY - 3.5, width: bar*1_000_000/scale + a + 4, height: 5), CGRect(x: t.maxX - 7 - b, y: footY - 3.5, width: b + 2, height: 5)]
    }
    private func drawFoot(_ c: CGContext) {
        let (text, _, wide) = footParts, t = format.trim, long = bar*1_000_000/scale, x = t.minX + 6
        // Kein Kasten dahinter, nur ein weicher heller Schein, damit die Schrift auf jedem Grund lesbar bleibt.
        let k = abs(c.ctm.a) + abs(c.ctm.b)
        c.saveGState(); defer { c.restoreGState() }
        c.setShadow(offset: .zero, blur: 0.9*k, color: CGColor(gray: 1, alpha: 0.9))
        c.setStrokeColor(Self.ink.cgColor); c.setLineWidth(0.35); c.setLineCap(.butt); c.setLineJoin(.miter)
        c.move(to: CGPoint(x: x, y: footY - 1.8)); c.addLine(to: CGPoint(x: x, y: footY)); c.addLine(to: CGPoint(x: x + long, y: footY)); c.addLine(to: CGPoint(x: x + long, y: footY - 1.8)); c.strokePath()
        write(c, text, Self.font(7, .medium), Self.ink, CGPoint(x: x + long + 1.5, y: footY))
        write(c, credit, Self.font(5.5, .regular), Self.ink, CGPoint(x: t.maxX - 6 - wide, y: footY))
    }

    /// Fertiges Bild der ganzen Druckfläche. `info: false` lässt das Infofeld weg, damit es sich in der Vorschau verschieben lässt.
    func image(_ data: MapData, width: Int, info: Bool = true) -> CGImage? {
        let k = Double(width)/format.width, height = Int((format.height*k).rounded())
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: Double(height)); c.scaleBy(x: k, y: -Double(height)/format.height)
        if info { draw(c, data) } else { drawMap(c, data) }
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
    let map: StageMap, data: MapData
    static func all(_ book: BookLayout, _ maps: [UUID: StageMap], only: ExportPages? = nil, store: TileStore = .shared) async throws -> [UUID: PreparedMap] {
        var result = [UUID: PreparedMap]()
        for (i, page) in book.pages.enumerated() where page.map != nil && only?.pages.contains(i) != false {
            guard let map = maps[page.id] else { throw ReviewError("Die Etappe zur Karte auf Seite \(i + 1) gibt es nicht mehr, deshalb wurden keine Buchseiten erstellt. Entferne die Seite aus dem Fotobuch.") }
            result[page.id] = PreparedMap(map: map, data: try await store.data(map))
        }
        return result
    }
}
