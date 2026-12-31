import AppKit
import SwiftUI

// Eigene Layouts für das Cover. Sie bestehen aus denselben Feldern wie die Layouts der Seiten, dazu kommt ein Feld für Titel und Untertitel.

extension CoverShape {
    /// Das ganze Cover, beschrieben wie eine Buchseite. So rechnen Felder, Beschnitt und Layoutfenster wie auf den Seiten.
    var canvas: BookFormat { BookFormat(id: "cover", name: "Cover", width: whole.width, height: whole.height, bleed: size.bleed, pages: 1...1, step: 1) }
    private var side: Double { size.width - size.bleed }
    /// Gespeichert zählen Felder von links: 0 bis 1 ist die Rückseite, 1 bis 2 der Buchrücken, 2 bis 3 die Vorderseite.
    /// So bleiben sie auf ihrer Seite, auch wenn der Rücken mit der Seitenzahl breiter wird.
    private func open(_ u: Double) -> Double { (u <= 1 ? u*side : u <= 2 ? side + (u - 1)*spine : side + spine + (u - 2)*side)/trim.width }
    private func fold(_ v: Double) -> Double { let x = v*trim.width; return x <= side ? x/side : x <= side + spine ? 1 + (x - side)/spine : 2 + (x - side - spine)/side }
    private func each(_ layout: PageLayout, _ body: (Double) -> Double) -> PageLayout {
        func map(_ c: CGRect) -> CGRect { let l = body(c.minX), r = body(c.maxX); return CGRect(x: l, y: c.minY, width: r - l, height: c.height) }
        var next = layout; next.cells = layout.cells.map(map); next.words = layout.words.map(map); return next
    }
    /// Aus der gespeicherten Form in Anteile des sichtbaren Covers.
    func opened(_ layout: PageLayout) -> PageLayout { each(layout, open) }
    /// Aus Anteilen des sichtbaren Covers in die gespeicherte Form.
    func folded(_ layout: PageLayout) -> PageLayout { each(layout, fold) }
    /// Linien, an denen Felder zusätzlich einrasten: Rücken, Falz und Rand von Vorder- und Rückseite. In Millimetern des sichtbaren Covers.
    var guides: [CGRect] {
        [middle, backFlat, frontFlat].map { $0.intersection(trim).offsetBy(dx: -trim.minX, dy: -trim.minY) }.flatMap { r in r.width > 60 ? [r, r.insetBy(dx: canvas.margin, dy: canvas.margin)] : [r] }
    }
    /// Platz für ein neues Feld, zuerst auf der Vorderseite.
    func room(_ boxes: [CGRect]) -> CGRect {
        let sides = [frontFlat, backFlat].map { $0.offsetBy(dx: -trim.minX, dy: -trim.minY) }
        let found = sides.map { s in LayoutGrid.room(boxes.map { $0.offsetBy(dx: -s.minX, dy: -s.minY) }, page: s.size, margin: canvas.margin).offsetBy(dx: s.minX, dy: s.minY) }
        return found.first { new in !boxes.contains { $0.insetBy(dx: 0.5, dy: 0.5).intersects(new) } } ?? found[0]
    }
}

extension BookCover {
    /// Ob ein Feld zur Vorderseite zählt. Ein durchgehendes gehört dazu, es zeigt das Titelfoto.
    private static func front(_ c: CGRect) -> Bool { c.maxX > 2.25 }
    /// Das Feld für das Titelfoto: beim eigenen Layout das größte auf der Vorderseite.
    var titleSlot: Int? {
        guard let own else { return hasFront ? 0 : nil }
        func area(_ i: Int) -> Double { let c = own.cells[i]; return max(0, min(3, c.maxX) - max(2, c.minX))*c.height }
        return own.cells.indices.filter { area($0) > 0.02 }.max { area($0) < area($1) }
    }
    /// Ob über dem Buchrücken ein Foto liegt.
    var photoOnSpine: Bool { own.map { own in own.cells.indices.contains { shown($0) != nil && own.cells[$0].minX < 1.3 && own.cells[$0].maxX > 1.7 } } ?? (style == .wrap && shown(0) != nil) }
    /// Ob der Titel zum größten Teil auf Fotos steht.
    var titleOnPhoto: Bool {
        guard let own else { return style.over && shown(0) != nil }
        guard let w = own.words, w.width > 0, w.height > 0 else { return false }
        return own.cells.indices.contains { i in let c = own.cells[i].intersection(w); return shown(i) != nil && !c.isNull && c.width*c.height > w.width*w.height/2 }
    }
    /// Wechselt zu einem eigenen Layout. Fotos bleiben auf ihrer Seite des Covers, überzählige bleiben gemerkt.
    mutating func use(_ next: PageLayout) {
        if let own, own.cells.count == next.cells.count { self.own = next; return }
        let old = photos.indices.compactMap { i in shown(i).map { (photo: $0, front: own.map { Self.front($0.cells[i]) } ?? (i == 0)) } }
        let hidden = photos.indices.compactMap { shown($0) == nil ? photos[$0] : nil }
        // Zuerst jedes Foto auf seine Seite, dann füllen die übrigen und die gemerkten die freien Felder.
        var fresh = [BookPhoto?](repeating: nil, count: next.cells.count), rest = [BookPhoto]()
        for one in old {
            if let i = next.cells.indices.first(where: { fresh[$0] == nil && Self.front(next.cells[$0]) == one.front }) { fresh[i] = one.photo } else { rest.append(one.photo) }
        }
        rest += hidden
        for i in fresh.indices where fresh[i] == nil && !rest.isEmpty { fresh[i] = rest.removeFirst() }
        fresh += rest
        while fresh.count < 2 { fresh.append(nil) }
        photos = fresh; own = next
    }
    /// Wechselt zu einem festen Aufbau. Vorne steht danach das Titelfoto, hinten das erste Foto der Rückseite.
    mutating func use(_ next: Style) {
        if let own {
            let up = titleSlot.flatMap { shown($0) == nil ? nil : $0 } ?? own.cells.indices.first { shown($0) != nil && Self.front(own.cells[$0]) }
            let down = own.cells.indices.first { $0 != up && shown($0) != nil && !Self.front(own.cells[$0]) }
            photos = [up.flatMap { photos[$0] }, down.flatMap { photos[$0] }] + photos.indices.filter { $0 != up && $0 != down }.compactMap { photos[$0] }
        }
        own = nil; style = next
    }
    /// Das jetzige Aussehen als Anfang für ein eigenes Layout, in der gespeicherten Form.
    func layout(_ name: String, _ shape: CoverShape) -> PageLayout {
        if var own { own.id = UUID(); own.name = name; return own }
        let frames = frames(shape), trim = shape.trim
        var next = PageLayout(name: name, frames: frames.keys.sorted().compactMap { frames[$0] }, format: shape.canvas)
        let box = titleBox(shape).offsetBy(dx: -trim.minX, dy: -trim.minY)
        next.words = CGRect(x: box.minX/trim.width, y: box.minY/trim.height, width: box.width/trim.width, height: box.height/trim.height)
        return shape.folded(next)
    }
}

extension BookDesign {
    /// Gibt dem Cover ein eigenes Layout, auf Wunsch mit Ausschnitten aus dem Layoutfenster.
    func applyCover(_ own: PageLayout, crops: [String: BookPhoto] = [:]) {
        setCover { cover in
            cover.use(own)
            for (i, key) in BookPhoto.keys(cover.photos).enumerated() { if let key, let new = crops[key] { cover.photos[i] = new } }
        }
        slot = nil
    }
}

extension BookPhoto {
    /// Ein Name für jedes Feld. Steht dasselbe Foto mehrmals da, bekommt jedes seinen eigenen.
    static func keys(_ photos: [BookPhoto?]) -> [String?] {
        var seen = [String: Int]()
        return photos.map { photo in photo.map { p in
            let n = seen[p.file, default: 0]; seen[p.file] = n + 1
            return n == 0 ? p.file : p.file + "\u{0}\(n)"
        } }
    }
}
