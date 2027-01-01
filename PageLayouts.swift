import SwiftUI

// Eigene Layouts und die Hintergrundfarbe der Buchseiten.

/// Ein selbst angelegtes Layout. Seiten merken sich ihr Layout selbst und ändern sich deshalb nicht, wenn es bearbeitet oder gelöscht wird.
struct PageLayout: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    /// Felder in Anteilen der sichtbaren Seite. Felder am Seitenrand reichen im Druck bis über die Schnittkante.
    var cells = [CGRect]()
    /// Fotos ganz zeigen, statt das Feld zu füllen und sie dafür anzuschneiden.
    var whole = false
    static let most = 9
    /// Nur beim Cover: das Feld für Titel und Untertitel.
    var words: CGRect?

    func frames(_ format: BookFormat, aspects: [Double?]) -> [CGRect] {
        let trim = format.trim, page = format.page, near = 0.002
        return cells.enumerated().map { i, c in
            let left = c.minX < near ? page.minX : trim.minX + c.minX*trim.width, right = c.maxX > 1 - near ? page.maxX : trim.minX + c.maxX*trim.width
            let top = c.minY < near ? page.minY : trim.minY + c.minY*trim.height, bottom = c.maxY > 1 - near ? page.maxY : trim.minY + c.maxY*trim.height
            let box = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            guard whole, i < aspects.count, let a = aspects[i], a > 0 else { return box }
            let w = min(box.width, box.height*a), h = w/a
            return CGRect(x: box.midX - w/2, y: box.midY - h/2, width: w, height: h)
        }
    }
    /// Felder in Millimetern der sichtbaren Seite, so rechnet das Bearbeiten.
    func boxes(_ size: CGSize) -> [CGRect] { cells.map { CGRect(x: $0.minX*size.width, y: $0.minY*size.height, width: $0.width*size.width, height: $0.height*size.height) } }
    mutating func set(_ boxes: [CGRect], _ size: CGSize) { cells = boxes.map { CGRect(x: $0.minX/size.width, y: $0.minY/size.height, width: $0.width/size.width, height: $0.height/size.height) } }
    /// Übernimmt die Felder, die eine Seite gerade hat.
    init(id: UUID = UUID(), name: String, frames: [CGRect], format: BookFormat, whole: Bool = false) {
        self.id = id; self.name = name; self.whole = whole
        let trim = format.trim
        set(frames.prefix(Self.most).map { $0.intersection(trim).offsetBy(dx: -trim.minX, dy: -trim.minY) }.filter { $0.width > 1 && $0.height > 1 }, trim.size)
    }
    static func clean(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension BookTemplate {
    init(own: PageLayout) { self.init(id: "eigen", name: own.name, style: .own, cells: own.cells, own: own) }
}
extension BookSheet {
    mutating func use(_ t: BookTemplate) { template = t.id; own = t.own; span = nil }
    /// Ob der Ortsname im Foto steht statt darunter, weil dort kein Platz ist.
    func inside(_ i: Int, _ frames: [CGRect], _ format: BookFormat) -> Bool {
        if layout.style == .bleed { return true }
        guard own != nil, frames.indices.contains(i) else { return false }
        let slot = frames[i], strip = CGRect(x: slot.minX, y: slot.maxY + 0.1, width: slot.width, height: BookTemplate.gap - 0.2)
        return strip.maxY > format.trim.maxY - BookText.margin || frames.indices.contains { $0 != i && frames[$0].intersects(strip) }
    }
}

/// Verschieben und Ändern der Felder in Millimetern. Kanten rasten an Seitenrand, weißem Rand, Mitte und anderen Feldern ein.
enum LayoutGrid {
    static let least = 15.0, snap = 2.0
    struct Edges: Hashable { var left = false, right = false, top = false, bottom = false
        static let all = [Edges(left: true, top: true), Edges(top: true), Edges(right: true, top: true), Edges(right: true), Edges(right: true, bottom: true), Edges(bottom: true), Edges(left: true, bottom: true), Edges(left: true)]
    }
    struct Result: Equatable { var box: CGRect, x: Double?, y: Double? }
    private static func lines(_ length: Double, _ margin: Double, _ others: [(Double, Double)]) -> [Double] {
        [0, length, margin, length - margin, length/2] + others.flatMap { [$0.0, $0.1, $0.0 - BookTemplate.gap, $0.1 + BookTemplate.gap] }.filter { $0 >= 0 && $0 <= length }
    }
    /// Die kleinste Verschiebung, mit der eine der Kanten auf einer Linie liegt.
    private static func pull(_ edges: [Double], _ lines: [Double]) -> (by: Double, line: Double)? {
        edges.flatMap { e in lines.map { (by: $0 - e, line: $0) } }.filter { abs($0.by) <= snap }.min { abs($0.by) < abs($1.by) }
    }
    static func move(_ box: CGRect, _ dx: Double, _ dy: Double, others: [CGRect], page: CGSize, margin: Double) -> Result {
        var x = min(page.width - box.width, max(0, box.minX + dx)), y = min(page.height - box.height, max(0, box.minY + dy))
        let px = pull([x, x + box.width], lines(page.width, margin, others.map { ($0.minX, $0.maxX) })) , py = pull([y, y + box.height], lines(page.height, margin, others.map { ($0.minY, $0.maxY) }))
        let cx = pull([x + box.width/2], [page.width/2] + others.map { Double($0.midX) }), cy = pull([y + box.height/2], [page.height/2] + others.map { Double($0.midY) })
        func best(_ a: (by: Double, line: Double)?, _ b: (by: Double, line: Double)?) -> (by: Double, line: Double)? { [a, b].compactMap { $0 }.min { abs($0.by) < abs($1.by) } }
        var gx = best(px, cx), gy = best(py, cy)
        if let g = gx { if x + g.by >= -0.001, x + g.by + box.width <= page.width + 0.001 { x += g.by } else { gx = nil } }
        if let g = gy { if y + g.by >= -0.001, y + g.by + box.height <= page.height + 0.001 { y += g.by } else { gy = nil } }
        return Result(box: CGRect(x: x, y: y, width: box.width, height: box.height), x: gx?.line, y: gy?.line)
    }
    static func resize(_ box: CGRect, _ e: Edges, _ dx: Double, _ dy: Double, others: [CGRect], page: CGSize, margin: Double) -> Result {
        func side(_ value: Double, _ range: ClosedRange<Double>, _ lines: [Double]) -> (Double, Double?) {
            let v = min(range.upperBound, max(range.lowerBound, value))
            if let p = pull([v], lines), range.contains(p.line) { return (p.line, p.line) }
            return (v, nil)
        }
        let xs = lines(page.width, margin, others.map { ($0.minX, $0.maxX) }), ys = lines(page.height, margin, others.map { ($0.minY, $0.maxY) })
        var (l, r, t, b) = (Double(box.minX), Double(box.maxX), Double(box.minY), Double(box.maxY)), gx: Double?, gy: Double?
        if e.left { (l, gx) = side(l + dx, 0...max(0, r - least), xs) } else if e.right { (r, gx) = side(r + dx, min(page.width, l + least)...page.width, xs) }
        if e.top { (t, gy) = side(t + dy, 0...max(0, b - least), ys) } else if e.bottom { (b, gy) = side(b + dy, min(page.height, t + least)...page.height, ys) }
        return Result(box: CGRect(x: l, y: t, width: r - l, height: b - t), x: gx, y: gy)
    }
    /// Platz für ein neues Feld: die erste freie Stelle, zuerst in groß.
    static func room(_ boxes: [CGRect], page: CGSize, margin: Double) -> CGRect {
        let gap = BookTemplate.gap
        for k in [0.5, 1.0/3, 0.25] {
            let n = Int((1/k).rounded()), w = (page.width - 2*margin - Double(n - 1)*gap)*k, h = (page.height - 2*margin - Double(n - 1)*gap)*k
            for row in 0..<n { for column in 0..<n {
                let box = CGRect(x: margin + Double(column)*(w + gap), y: margin + Double(row)*(h + gap), width: w, height: h)
                if !boxes.contains(where: { $0.insetBy(dx: 0.5, dy: 0.5).intersects(box) }) { return box }
            } }
        }
        return CGRect(x: page.width/2 - 35, y: page.height/2 - 25, width: 70, height: 50)
    }
}

/// Alle eigenen Layouts, in einer Datei für alle Fotobücher.
@MainActor final class PageLayouts: ObservableObject {
    static let shared = PageLayouts()
    /// Eigene Layouts für das Cover, in einer eigenen Datei.
    static let covers = PageLayouts(name: "CoverLayouts.json")
    @Published private(set) var list = [PageLayout]()
    private let file: URL
    private var broken = false
    static let exactKey = "layoutsExact"
    init(root: URL? = nil, marks: UserDefaults = .standard, name: String = "Layouts.json") {
        file = (root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl")).appendingPathComponent(name)
        let pages = name == "Layouts.json"
        guard FileManager.default.fileExists(atPath: file.path) else { if pages { marks.set(true, forKey: Self.exactKey) }; return }
        do { list = try JSONDecoder().decode([PageLayout].self, from: Data(contentsOf: file)) } catch { broken = true; return }
        // Bis Version 1.5 war „Ganz zeigen“ voreingestellt, und die Felder lagen auf der Seite anders als gezogen. Das wird einmal berichtigt.
        if pages, !marks.bool(forKey: Self.exactKey), (try? set(list.map { var l = $0; l.whole = false; return l })) != nil { marks.set(true, forKey: Self.exactKey) }
    }
    private func set(_ next: [PageLayout]) throws {
        if broken { throw ReviewError("Die Datei mit deinen Layouts lässt sich nicht lesen. Damit nichts verloren geht, wird sie nicht überschrieben.") }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        list = next
    }
    func save(_ layout: PageLayout) throws {
        var next = list
        if let i = next.firstIndex(where: { $0.id == layout.id }) { next[i] = layout } else { next.append(layout) }
        try set(next)
    }
    func delete(_ id: UUID) throws { try set(list.filter { $0.id != id }) }
    var freeName: String { var n = 1; while list.contains(where: { $0.name == "Eigenes Layout \(n)" }) { n += 1 }; return "Eigenes Layout \(n)" }
}

// MARK: Hintergrundfarbe

/// Hintergrund der Seiten.
enum BookPaper {
    static let white = 0xFFFFFF
    /// Dunkel genug für weiße Schrift.
    static func dark(_ value: Int) -> Bool { Double(value >> 16 & 255)*0.299 + Double(value >> 8 & 255)*0.587 + Double(value & 255)*0.114 < 140 }
    static func value(_ color: Color) -> Int? {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func part(_ v: CGFloat) -> Int { Int((min(1, max(0, v))*255).rounded()) }
        return part(c.redComponent) << 16 | part(c.greenComponent) << 8 | part(c.blueComponent)
    }
}
extension BookLayout {
    /// Die Farbe einer Seite: ihre eigene, sonst die des Buchs.
    func paper(_ sheet: BookSheet) -> Int { sheet.paper ?? paper ?? BookPaper.white }
}
extension BookDesign {
    /// Färbt eine Seite oder, ohne Angabe, alle. Schwarze und weiße Schrift direkt auf dem Hintergrund wechselt mit, damit sie lesbar bleibt.
    /// `live` beim Ziehen im Farbwähler: Alles zusammen ist dann ein Schritt beim Rückgängigmachen.
    func setPaper(_ value: Int, _ page: UUID?, live: Bool = false) {
        let boxes = Dictionary(uniqueKeysWithValues: book.pages.filter { $0.map == nil && $0.hasText && (page == nil || $0.id == page) }.map { p in
            (p.id, zip(p.photos, frames(p)).filter { $0.0 != nil }.map(\.1))
        })
        paint(live ? "paper" + (page?.uuidString ?? "") : nil) { b in
            if page == nil { b.paper = value == BookPaper.white ? nil : value }
            for i in b.pages.indices where b.pages[i].map == nil && (page == nil || b.pages[i].id == page) {
                b.pages[i].paper = page == nil || value == b.paper ?? BookPaper.white ? nil : value
                if BookPaper.dark(value), b.pages[i].list?.ink == 0x262626 { b.pages[i].list?.ink = 0xFFFFFF } else if !BookPaper.dark(value), b.pages[i].list?.ink == 0xFFFFFF { b.pages[i].list?.ink = 0x262626 }
                guard let photos = boxes[b.pages[i].id], var texts = b.pages[i].texts else { continue }
                for t in texts.indices where texts[t].back == .none && !photos.contains(where: { $0.intersects(texts[t].frame(format)) }) {
                    if BookPaper.dark(value), texts[t].ink == 0x262626 { texts[t].ink = 0xFFFFFF } else if !BookPaper.dark(value), texts[t].ink == 0xFFFFFF { texts[t].ink = 0x262626 }
                }
                b.pages[i].texts = texts
            }
        }
    }
}

struct PaperRow: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet
    var body: some View {
        let now = design.book.paper(sheet), pages = design.book.pages.filter { $0.map == nil }
        VStack(alignment: .leading, spacing: 8) {
            ColorRows(title: "Hintergrundfarbe", chosen: now) { v, live in design.setPaper(v, sheet.id, live: live) }
            if pages.contains(where: { design.book.paper($0) != now }) { Button("Für alle Seiten übernehmen") { design.setPaper(now, nil) }.controlSize(.small).help("Auch neue Seiten bekommen dann diese Farbe. Karten und Cover bleiben, wie sie sind.") }
        }
    }
}

// MARK: Eigene Layouts

struct OwnLayouts: View {
    @ObservedObject var design: BookDesign
    /// Entweder eine Seite oder das Cover.
    private let sheet: BookSheet?, cover: BookCover?, shape: CoverShape?
    @ObservedObject private var layouts: PageLayouts
    init(design: BookDesign, sheet: BookSheet) { self.design = design; self.sheet = sheet; cover = nil; shape = nil; layouts = .shared }
    init(design: BookDesign, cover: BookCover, shape: CoverShape) { self.design = design; sheet = nil; self.cover = cover; self.shape = shape; layouts = .covers }
    private var used: PageLayout? { cover?.own ?? sheet?.own }
    private func apply(_ own: PageLayout, _ crops: [String: BookPhoto] = [:]) { if cover != nil { design.applyCover(own, crops: crops) } else { design.apply(BookTemplate(own: own), crops: crops) } }
    private var fresh: PageLayout? {
        if let cover, let shape { return cover.layout(layouts.freeName, shape) }
        return sheet.map { PageLayout(name: layouts.freeName, frames: design.frames($0), format: design.format) }
    }
    /// Mit den Fotos dieser Seite, so wie sie danach aussieht.
    @ViewBuilder private func icon(_ own: PageLayout) -> some View {
        if let shape, let cover { SmallCover(design: design, cover: with(own, cover), shape: shape, width: 108, sample: true) }
        else if let sheet { SmallPage(design: design, sheet: BookDesign.trial(sheet, BookTemplate(own: own)), width: 108) }
    }
    private func with(_ own: PageLayout, _ cover: BookCover) -> BookCover { var next = cover; next.use(own); return next }
    @State private var editing: PageLayout?
    @State private var doomed: PageLayout?
    @State private var message: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelPart("Eigene Layouts")
            if !layouts.list.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(114), spacing: 10), count: 2), alignment: .leading, spacing: 10) {
                    ForEach(layouts.list) { own in
                        let on = used == own
                        Button { apply(own) } label: {
                            icon(own).overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray.opacity(0.5), lineWidth: on ? 3 : 1) }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help(own.name + (own.cells.count == 1 ? ", 1 Foto" : ", \(own.cells.count) Fotos")).accessibilityLabel(own.name).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            HStack {
                Button { editing = fresh } label: { Label("Neues Layout …", systemImage: "plus") }.help(cover == nil ? "Beginnt mit den Feldern dieser Seite" : "Beginnt mit dem jetzigen Aussehen des Covers")
                if !layouts.list.isEmpty {
                    Menu("Verwalten") { ForEach(layouts.list) { own in Menu(own.name) { Button("Bearbeiten …") { editing = own }; Button("Löschen …") { doomed = own } } } }.fixedSize()
                }
            }.controlSize(.small)
        }
        .sheet(item: $editing, onDismiss: { design.leaveField() }) { own in
            LayoutEditor(design: design, sheet: sheet, cover: cover, shape: shape, layout: own, known: layouts.list.contains { $0.id == own.id }, save: { next, crops, use in
                try layouts.save(next)
                if use { apply(next, crops) }
                editing = nil
            }, close: { editing = nil })
        }
        .alert("„\(doomed?.name ?? "")“ löschen?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { own in
            Button("Löschen", role: .destructive) { do { try layouts.delete(own.id) } catch { message = error.localizedDescription } }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in Text(cover == nil ? "Seiten, die dieses Layout benutzen, bleiben, wie sie sind." : "Cover, die dieses Layout benutzen, bleiben, wie sie sind.") }
        .alert("Das hat nicht geklappt", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} } message: { Text(message ?? "") }
    }
}

/// Liegt unsichtbar hinter der Seite im Layoutfenster und fängt Spreizen und Scrollen ab.
struct PhotoGestures: NSViewRepresentable {
    enum Move: Equatable {
        case zoom(Double), shift(CGSize)
        /// Das Mausrad zoomt immer, nach vorn gedreht wird es größer. Zwei Finger auf dem Trackpad schieben und zoomen nur mit ⌘.
        init(_ e: NSEvent) {
            let k = e.hasPreciseScrollingDeltas ? 1.0 : 10, x = Double(e.scrollingDeltaX)*k, y = Double(e.scrollingDeltaY)*k
            // Nur Trackpad und Magic Mouse melden Anfang und Ende einer Bewegung.
            if e.phase.isEmpty, e.momentumPhase.isEmpty, y != 0 { self = .zoom(exp(max(-40, min(40, e.isDirectionInvertedFromDevice ? -y : y))*0.005)) }
            else { self = e.modifierFlags.contains(.command) ? .zoom(exp(y*0.005)) : .shift(CGSize(width: x, height: y)) }
        }
    }
    /// Die Stelle zählt ab der linken oberen Ecke. true heißt: erledigt.
    let move: (Move, CGPoint) -> Bool, escape: () -> Bool
    func makeNSView(context: Context) -> Pad { let pad = Pad(); pad.move = move; pad.escape = escape; return pad }
    func updateNSView(_ pad: Pad, context: Context) { pad.move = move; pad.escape = escape }
    static func dismantleNSView(_ pad: Pad, coordinator: ()) { pad.stop() }
    final class Pad: NSView {
        var move: (Move, CGPoint) -> Bool = { _, _ in false }, escape: () -> Bool = { false }
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            if window != nil { monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel, .keyDown]) { [weak self] e in self.map { $0.take(e) } ?? e } }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        /// nil heißt: verbraucht.
        func take(_ e: NSEvent) -> NSEvent? {
            guard e.window === window else { return e }
            // Escape beendet zuerst das Verschieben und schließt nicht gleich das Fenster.
            if e.type == .keyDown { return e.keyCode == 53 && escape() ? nil : e }
            let p = convert(e.locationInWindow, from: nil)
            guard bounds.contains(p) else { return e }
            if e.type == .magnify { return move(.zoom(1 + e.magnification), p) ? nil : e }
            return move(Move(e), p) ? nil : e
        }
    }
}

/// Fenster zum Anlegen und Bearbeiten eines Layouts. Die Felder zeigen die Fotos der gewählten Seite.
struct LayoutEditor: View {
    @ObservedObject var design: BookDesign
    /// Entweder eine Seite oder das Cover.
    let sheet: BookSheet?, cover: BookCover?, shape: CoverShape?, known: Bool
    /// Layout, gewählte Ausschnitte und ob beides gleich für diese Seite gelten soll.
    let save: (PageLayout, [String: BookPhoto], Bool) throws -> Void, close: () -> Void
    @State private var layout: PageLayout
    @State private var chosen: Int?
    @State private var start: CGRect?
    @State private var guide: LayoutGrid.Result?
    @State private var message: String?
    /// Fotos, deren Ausschnitt in diesem Fenster geändert wurde.
    @State private var cropped = [String: BookPhoto]()
    /// Ziehen verschiebt das Foto in seinem Feld statt das Feld.
    @State private var hand = false
    @State private var pulled: BookPhoto?
    private var wide: Double { shape == nil ? 560 : 800 }
    /// Unter dieser Nummer ist das Feld für den Titel gewählt.
    private static let title = -1
    init(design: BookDesign, sheet: BookSheet?, cover: BookCover? = nil, shape: CoverShape? = nil, layout: PageLayout, known: Bool, chosen: Int? = nil, hand: Bool = false, save: @escaping (PageLayout, [String: BookPhoto], Bool) throws -> Void, close: @escaping () -> Void) {
        let layout = shape?.opened(layout) ?? layout
        self.design = design; self.sheet = sheet; self.cover = cover; self.shape = shape; self.known = known; self.save = save; self.close = close
        _layout = State(initialValue: layout); _chosen = State(initialValue: chosen ?? (layout.cells.isEmpty ? nil : 0)); _hand = State(initialValue: hand)
    }
    private var format: BookFormat { shape?.canvas ?? design.format }
    private var size: CGSize { format.trim.size }
    /// Das Cover, wie es mit diesem Layout wäre.
    private var trial: BookCover? { guard var cover, let shape else { return nil }; cover.use(shape.folded(layout)); return cover }
    private var titleBox: CGRect? { layout.words.map { CGRect(x: $0.minX*size.width, y: $0.minY*size.height, width: $0.width*size.width, height: $0.height*size.height) } }
    private var k: Double { wide/size.width }
    /// Die Fotos, wie sie in diesem Layout auf der Seite stehen werden.
    private var placed: [BookPhoto?] { trial.map { Array($0.photos.prefix(layout.cells.count)) } ?? sheet.map { BookDesign.trial($0, BookTemplate(own: layout)).photos } ?? [] }
    private var photos: [BookPhoto?] { let placed = placed; return zip(placed, BookPhoto.keys(placed)).map { photo, key in key.flatMap { cropped[$0] } ?? photo } }
    private func adjust(_ i: Int, _ body: (inout BookPhoto) -> Void) {
        let photos = photos
        guard photos.indices.contains(i), var photo = photos[i], let key = BookPhoto.keys(photos)[i] else { return }
        body(&photo); photo.tidy(); cropped[key] = photo
    }
    private func change(_ i: Int, _ body: (CGRect, [CGRect]) -> LayoutGrid.Result) {
        var boxes = layout.boxes(size)
        if i == Self.title, let box = titleBox {
            if start == nil { start = box }
            let result = body(start!, boxes + (shape?.guides ?? []))
            layout.words = CGRect(x: result.box.minX/size.width, y: result.box.minY/size.height, width: result.box.width/size.width, height: result.box.height/size.height); guide = result
            return
        }
        guard boxes.indices.contains(i) else { return }
        if start == nil { start = boxes[i] }
        let result = body(start!, boxes.indices.filter { $0 != i }.map { boxes[$0] } + (shape?.guides ?? []))
        boxes[i] = result.box; layout.set(boxes, size); guide = result
    }
    var body: some View {
        let name = PageLayout.clean(layout.name)
        VStack(alignment: .leading, spacing: 14) {
            Text(shape == nil ? (known ? "Layout bearbeiten" : "Neues Layout") : known ? "Coverlayout bearbeiten" : "Neues Coverlayout").font(.title2.bold())
            TextField("Name", text: $layout.name, prompt: Text("zum Beispiel Drei kleine rechts")).textFieldStyle(.roundedBorder)
            if let shape { sides(shape) }
            page
            HStack {
                Button { var boxes = layout.boxes(size); boxes.append(shape?.room(boxes) ?? LayoutGrid.room(boxes, page: size, margin: format.margin)); layout.set(boxes, size); chosen = boxes.count - 1 } label: { Label("Feld hinzufügen", systemImage: "plus") }.disabled(layout.cells.count >= PageLayout.most)
                Button { if let i = chosen, layout.cells.indices.contains(i) { layout.cells.remove(at: i); chosen = layout.cells.isEmpty ? nil : min(i, layout.cells.count - 1) } } label: { Label("Feld löschen", systemImage: "trash") }.disabled(chosen == nil || chosen == Self.title).help(chosen == Self.title ? "Das Feld für den Titel bleibt immer da. Ohne Titel und Untertitel ist es leer." : "")
                Spacer()
                if shape == nil { Picker("Fotos", selection: $layout.whole) { Text("Feld füllen").tag(false); Text("Ganz zeigen").tag(true) }.pickerStyle(.segmented).fixedSize()
                    .help("„Feld füllen“ nutzt das Feld genau so, wie du es ziehst. „Ganz zeigen“ schneidet nichts ab, dafür bleibt im Feld oft Rand frei.") }
            }
            Text(hand ? "Ziehe jetzt das Foto in seinem Feld. Ein Doppelklick oder Escape beendet das." : "Ausschnitt wählen: Auf dem Foto zwei Finger spreizen zum Zoomen, mit zwei Fingern schieben. Mit der Maus: Mausrad zum Zoomen, Doppelklick und dann ziehen zum Verschieben.")
                .font(.callout).foregroundStyle(hand ? Color.orange : .primary).fixedSize(horizontal: false, vertical: true).frame(minHeight: 34, alignment: .topLeading)
            Text("Ziehe ein Feld an seinen Platz und an den blauen Punkten auf die richtige Größe. Es rastet am \(shape == nil ? "Seitenrand" : "Rand, am Buchrücken"), in der Mitte und an anderen Feldern ein. Felder am \(shape == nil ? "Seitenrand" : "Rand") werden randlos gedruckt." + (shape == nil ? "" : " Das Feld „Titel“ gehört dem Titel und Untertitel; ihren Text und die Schrift änderst du rechts neben dem Buch.") + (other ? " „Nur sichern“ ändert \(shape == nil ? "keine Seite" : "das Cover nicht"), auch keinen Ausschnitt." : known ? " Andere \(shape == nil ? "Seiten" : "Bücher"), die dieses Layout schon benutzen, bleiben, wie sie sind." : "")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let message { Label(message, systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                if other { Button("Nur sichern") { finish(false) }.disabled(name.isEmpty || bare).help("Das Layout ändert sich nur in der Auswahl") }
                Button("Sichern und verwenden") { finish(true) }.keyboardShortcut(.defaultAction).disabled(name.isEmpty || bare).help(shape == nil ? "Gilt gleich für die markierte Seite" : "Gilt gleich für dieses Cover")
            }
        }.padding(24).frame(width: wide + 48).onChange(of: chosen) { _, _ in hand = false }
    }
    /// Eine Seite braucht mindestens ein Feld, das Cover kommt auch nur mit dem Titel aus.
    private var bare: Bool { shape == nil && layout.cells.isEmpty }
    /// Ein vorhandenes Layout, das die markierte Seite oder das Cover noch nicht hat.
    private var other: Bool { known && (cover?.own ?? sheet?.own)?.id != layout.id }
    /// Sagt über dem Cover, was wo ist.
    private func sides(_ shape: CoverShape) -> some View {
        HStack(spacing: 0) {
            Text("Rückseite").frame(maxWidth: .infinity)
            Text("Buchrücken").fixedSize().frame(width: shape.spine*k)
            Text("Vorderseite").frame(maxWidth: .infinity)
        }.font(.callout).foregroundStyle(.secondary).frame(width: wide)
    }
    /// Buchrücken und Falz als Hilfe, dazu Titel und Untertitel, wie sie gedruckt werden.
    @ViewBuilder private func extras(_ shape: CoverShape, _ cover: BookCover) -> some View {
        let b = shape.size.bleed, tall = size.height*k
        Path { p in for x in [shape.middle.minX, shape.middle.maxX] { p.move(to: CGPoint(x: (x - b)*k, y: 0)); p.addLine(to: CGPoint(x: (x - b)*k, y: tall)) } }
            .stroke(.gray, style: StrokeStyle(lineWidth: 1, dash: [4])).allowsHitTesting(false)
        Path { p in for x in [shape.backFlat.maxX, shape.frontFlat.minX] { p.move(to: CGPoint(x: (x - b)*k, y: 0)); p.addLine(to: CGPoint(x: (x - b)*k, y: tall)) } }
            .stroke(.gray.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [2])).allowsHitTesting(false)
        Canvas { context, area in
            context.withCGContext { c in c.translateBy(x: 0, y: area.height); c.scaleBy(x: k, y: -k); cover.drawText(c, shape) }
        }.frame(width: shape.whole.width*k, height: shape.whole.height*k).offset(x: -b*k, y: -b*k).allowsHitTesting(false).accessibilityHidden(true)
        if let box = titleBox, !hand { titleField(box) }
    }
    private func titleField(_ box: CGRect) -> some View {
        let on = chosen == Self.title
        return Rectangle().strokeBorder(on ? Color.accentColor : .orange, style: StrokeStyle(lineWidth: on ? 2 : 1.5, dash: on ? [] : [5]))
            .overlay(alignment: .topLeading) { Text("Titel").font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3).background(on ? Color.accentColor : .orange, in: Capsule()).padding(6) }
            .frame(width: box.width*k, height: box.height*k).contentShape(Rectangle()).offset(x: box.minX*k, y: box.minY*k)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("layout")).onChanged { v in
                chosen = Self.title
                if start == nil, hypot(v.translation.width, v.translation.height) < 3 { return }
                change(Self.title) { LayoutGrid.move($0, v.translation.width/k, v.translation.height/k, others: $1, page: size, margin: format.margin) }
            }.onEnded { _ in start = nil; guide = nil })
            .accessibilityElement().accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityLabel("Feld für Titel und Untertitel").accessibilityAction { chosen = Self.title }
    }
    private func finish(_ use: Bool) {
        var next = layout; next.name = PageLayout.clean(layout.name)
        if let shape { next = shape.folded(next) }
        do { try save(next, cropped, use) } catch { message = error.localizedDescription }
    }
    /// Spreizen und das Mausrad zoomen das Foto unter dem Mauszeiger, zwei Finger schieben es in seinem Feld.
    private func gesture(_ move: PhotoGestures.Move, at p: CGPoint) -> Bool {
        let boxes = layout.boxes(size), at = CGPoint(x: p.x/k, y: p.y/k)
        // Ein Foto, das gerade verschoben wird, geht vor. Sonst zählt das oberste Feld.
        guard let i = hand ? chosen : boxes.lastIndex(where: { $0.contains(at) }), let photo = photos.indices.contains(i) ? photos[i] : nil else { return false }
        let r = shown(photos)[i]; guard r.width > 0, r.height > 0 else { return false }
        if chosen != i { chosen = i }
        let image = design.aspect(photo.file) ?? r.width/r.height
        adjust(i) { p in
            switch move {
            case .zoom(let factor): p.zoom(by: factor, at: CGPoint(x: min(1, max(0, (at.x - r.minX)/r.width)), y: min(1, max(0, (at.y - r.minY)/r.height))), image: image, slot: r.width/r.height)
            case .shift(let way): p.pull(from: p, by: way, size: CGSize(width: r.width*k, height: r.height*k), image: image)
            }
        }
        return true
    }
    /// Wo die Fotos auf der sichtbaren Seite liegen, in Millimetern.
    private func shown(_ photos: [BookPhoto?]) -> [CGRect] {
        layout.frames(format, aspects: layout.cells.indices.map { i in i < photos.count ? photos[i].flatMap { design.aspect($0.file) } : nil }).map { $0.offsetBy(dx: -format.bleed, dy: -format.bleed) }
    }
    private var page: some View {
        let boxes = layout.boxes(size), photos = photos, shown = shown(photos)
        return ZStack(alignment: .topLeading) {
            Color(cgColor: cover?.cgColor ?? BookText.color(sheet.map(design.book.paper) ?? BookPaper.white)).onTapGesture { chosen = nil }
            // Der übliche weiße Rand als Hilfe.
            Rectangle().stroke(.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3])).padding(format.margin*k).allowsHitTesting(false)
            ForEach(boxes.indices, id: \.self) { i in field(i, boxes[i], shown[i]) }
            if let shape, let trial { extras(shape, trial) }
            if hand, let i = chosen, boxes.indices.contains(i), let photo = photos.indices.contains(i) ? photos[i] : nil { rest(photo, shown[i]) }
            if !hand, let i = chosen, let box = i == Self.title ? titleBox : boxes.indices.contains(i) ? boxes[i] : nil { ForEach(LayoutGrid.Edges.all, id: \.self) { handle(i, $0, box) } }
            if start != nil, let guide {
                if let x = guide.x { Rectangle().fill(.orange).frame(width: 1, height: size.height*k).offset(x: min(wide - 1, x*k)).allowsHitTesting(false) }
                if let y = guide.y { Rectangle().fill(.orange).frame(width: wide, height: 1).offset(y: min(size.height*k - 1, y*k)).allowsHitTesting(false) }
            }
        }.frame(width: wide, height: size.height*k, alignment: .topLeading).clipped().background { PhotoGestures(move: gesture, escape: { if hand { hand = false; return true }; return false }) }.coordinateSpace(name: "layout").overlay { Rectangle().strokeBorder(.gray.opacity(0.5)).allowsHitTesting(false) }.environment(\.colorScheme, .light)
    }
    private func field(_ i: Int, _ box: CGRect, _ shown: CGRect) -> some View {
        let on = chosen == i, photo = photos.indices.contains(i) ? photos[i] : nil
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(.gray.opacity(0.22))
            if let photo {
                CroppedPhoto(url: design.url(photo.file), crop: photo.crop(image: design.aspect(photo.file) ?? shown.width/shown.height, slot: shown.width/shown.height), size: CGSize(width: shown.width*k, height: shown.height*k)).id(photo.file)
                    .offset(x: (shown.minX - box.minX)*k, y: (shown.minY - box.minY)*k)
            }
            Text("\(i + 1)").font(.callout.bold()).foregroundStyle(.white).frame(width: 24, height: 24).background(.black.opacity(0.55), in: Circle()).padding(8)
        }.frame(width: box.width*k, height: box.height*k, alignment: .topLeading).clipped()
            .overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray, lineWidth: on ? 2 : 1) }
            .contentShape(Rectangle()).offset(x: box.minX*k, y: box.minY*k)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("layout")).onChanged { v in
                if hand, chosen == i, let photo {
                    if pulled == nil { pulled = photo }
                    guard let from = pulled else { return }
                    adjust(i) { $0.pull(from: from, by: v.translation, size: CGSize(width: shown.width*k, height: shown.height*k), image: design.aspect(photo.file) ?? shown.width/shown.height) }
                    return
                }
                chosen = i
                if start == nil, hypot(v.translation.width, v.translation.height) < 3 { return }
                change(i) { LayoutGrid.move($0, v.translation.width/k, v.translation.height/k, others: $1, page: size, margin: format.margin) }
            }.onEnded { _ in start = nil; guide = nil; pulled = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { if photo != nil { hand.toggle() } })
            // Dieselben Befehle für alle, die keine Gesten nutzen können oder wollen.
            .contextMenu { if let photo {
                Button("Foto größer") { chosen = i; adjust(i) { $0.zoom *= 1.1 } }.disabled(photo.zoom >= 3)
                Button("Foto kleiner") { chosen = i; adjust(i) { $0.zoom /= 1.1 } }.disabled(photo.zoom <= 1)
                Button(hand && on ? "Ausschnitt fertig" : "Ausschnitt verschieben") { let next = !(hand && on); chosen = i; DispatchQueue.main.async { hand = next } }
                Button("Ausschnitt zurücksetzen") { adjust(i) { $0.x = 0.5; $0.y = 0.5; $0.zoom = 1 } }.disabled(photo.x == 0.5 && photo.y == 0.5 && photo.zoom == 1)
            } }
            .accessibilityElement().accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityLabel("Feld \(i + 1)").accessibilityValue(photo.map { "Foto \(Int(($0.zoom*100).rounded())) Prozent" } ?? "leer").accessibilityAction { chosen = i }
            .accessibilityAdjustableAction { way in adjust(i) { $0.zoom *= way == .increment ? 1.1 : 1/1.1 } }
    }
    private func rest(_ photo: BookPhoto, _ shown: CGRect) -> some View {
        let slot = CGRect(x: shown.minX*k, y: shown.minY*k, width: shown.width*k, height: shown.height*k)
        return HiddenPart(url: design.url(photo.file), part: photo.crop(image: design.aspect(photo.file) ?? shown.width/shown.height, slot: shown.width/shown.height), slot: slot, seen: slot.intersection(CGRect(x: 0, y: 0, width: wide, height: size.height*k)))
    }
    private func handle(_ i: Int, _ e: LayoutGrid.Edges, _ box: CGRect) -> some View {
        let x = (e.left ? box.minX : e.right ? box.maxX : box.midX)*k, y = (e.top ? box.minY : e.bottom ? box.maxY : box.midY)*k
        return Circle().fill(.white).overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }.frame(width: 11, height: 11).frame(width: 22, height: 22).contentShape(Rectangle())
            .offset(x: min(wide - 6, max(6, x)) - 11, y: min(size.height*k - 6, max(6, y)) - 11)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("layout")).onChanged { v in
                change(i) { LayoutGrid.resize($0, e, v.translation.width/k, v.translation.height/k, others: $1, page: size, margin: format.margin) }
            }.onEnded { _ in start = nil; guide = nil }).accessibilityHidden(true)
    }
}
