import AppKit
import SwiftUI

// Zoom beim Bearbeiten des Fotobuchs, bedient wie in der Vorschau.

/// Rechnet aus, wo jede Doppelseite liegt. So ist die Lage auch für Seiten genau bekannt, die gerade nicht gezeichnet sind.
struct BookGrid: Equatable {
    /// Breite einer Seite und sichtbarer Platz.
    var width = 300.0, room = CGSize.zero
    /// Höhe durch Breite einer Seite und des ganzen Covers. Ohne Cover nil.
    var page = 0.77, cover: Double?
    /// Anzahl der Doppelseiten.
    var spreads = 0
    /// Rand um alles, Abstand nebeneinander, Platz für die Seitenzahl und Abstand untereinander.
    static let edge = 24.0, side = 28.0, label = 33.0, below = 22.0

    var need: Double { width*2 + 2 + 2*Self.edge }
    var count: Int { spreads + (cover == nil ? 0 : 1) }
    var columns: Int { max(1, Int((room.width - 2*Self.edge + Self.side)/(width*2 + 2 + Self.side))) }
    private var rows: Int { (count + columns - 1)/columns }
    private var high: Double { width*page + Self.label }
    private var first: Double { max(cover.map { (width*2 + 1)*$0 + Self.label } ?? 0, cover == nil || (columns > 1 && spreads > 0) ? high : 0) }
    private func top(_ row: Int) -> Double { Self.edge + (row == 0 ? 0 : first + Self.below + Double(row - 1)*(high + Self.below)) }
    var size: CGSize { CGSize(width: max(need, room.width), height: count == 0 ? 0 : top(rows - 1) + (rows == 1 ? first : high) + Self.edge) }
    /// Linke obere Ecke der n-ten Doppelseite, das Cover zählt mit.
    func origin(_ n: Int) -> CGPoint {
        let c = Double(columns), wide = (size.width - 2*Self.edge - Self.side*(c - 1))/c
        return CGPoint(x: Self.edge + Double(n % columns)*(wide + Self.side) + (wide - width*2 - 1)/2, y: top(n/columns))
    }
    /// Lage einer Seite, nil steht für das Cover.
    func frame(_ i: Int?) -> CGRect {
        guard let i else { return CGRect(origin: origin(0), size: CGSize(width: width*2 + 1, height: (width*2 + 1)*(cover ?? 0))) }
        // Seite 1 liegt rechts.
        let o = origin((i + 1)/2 + (cover == nil ? 0 : 1))
        return CGRect(x: o.x + Double((i + 1) % 2)*(width + 1), y: o.y, width: width, height: width*page)
    }
    /// Welche Doppelseiten gezeichnet werden: die sichtbaren und etwas Vorrat darüber und darunter.
    func shown(from y: Double) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let low = y - room.height*0.5, high = y + room.height*1.5
        let a = (0..<rows).last { top($0) <= low } ?? 0, b = (0..<rows).last { top($0) < high } ?? 0
        return min(a, b)*columns..<min(count, (b + 1)*columns)
    }
    /// So weit ist verschoben, wenn das Buch nicht über seine Ränder hinaus geschoben wird.
    func keep(_ p: CGPoint) -> CGPoint { CGPoint(x: max(0, min(size.width - room.width, p.x)), y: max(0, min(size.height - room.height, p.y))) }
}

/// Auf welcher Seite man gerade ist. Meldet sich nur, wenn sich das ändert, damit beim Scrollen nicht alles neu gezeichnet wird.
@MainActor final class BookPlace: ObservableObject {
    /// Die Seite in der Mitte des Fensters.
    fileprivate(set) var middle: UUID?
    /// Seiten, die zum guten Teil zu sehen sind.
    fileprivate(set) var seen = Set<UUID>()
    /// Merkt sich den neuen Stand. Gemeldet wird er nur, wenn sich an der angezeigten Seite etwas ändert.
    fileprivate func update(_ seen: Set<UUID>, _ middle: UUID?, chosen: UUID?) {
        func page(_ seen: Set<UUID>, _ middle: UUID?) -> UUID? { chosen.flatMap { seen.contains($0) ? $0 : nil } ?? middle }
        let on = chosen.map { self.seen.contains($0) != seen.contains($0) } ?? false
        if on || page(self.seen, self.middle) != page(seen, middle) { objectWillChange.send() }
        self.seen = seen; self.middle = middle
    }
    /// Die gewählte Seite, solange sie zu sehen ist, sonst die in der Mitte.
    func page(_ design: BookDesign) -> UUID? { design.page.flatMap { seen.contains($0) ? $0 : nil } ?? middle ?? design.page }
    func title(_ design: BookDesign) -> String {
        let n = design.book.pages.count, all = n == 1 ? "1 Seite" : "\(n) Seiten", page = page(design)
        if n == 0 { return "Seitenzahl" }
        if page == BookCover.id { return "Cover, " + all }
        return design.book.pages.firstIndex { $0.id == page }.map { "Seite \($0 + 1) von \(n)" } ?? all
    }
}

/// Merkt sich, welche Stelle beim Zoomen unter dem Mauszeiger stehen bleibt. Bewusst nicht beobachtet, damit nichts neu gezeichnet wird.
@MainActor final class BookZoom {
    /// Breite einer Seite in Punkten.
    static let least = 110.0, most = 1600.0
    private struct Hold { let page: UUID, u: Double, v: Double, at: CGPoint; var until: Date }
    private var hold: Hold?
    weak var pad: Pad?
    /// Breite, die gerade zu sehen ist. Während der Bewegung eilt sie der gezeichneten voraus.
    private(set) var width = 300.0
    /// Die Seiten, wie sie gerade wirklich gezeichnet sind.
    private(set) var grid = BookGrid()
    var resize: (Double) -> Void = { _ in }
    /// Zeichnet neu, wenn beim Scrollen andere Seiten ins Bild kommen.
    var refresh: () -> Void = {}
    /// Tasten mit ⌘ auf den Seiten. true heißt: erledigt.
    var shortcut: (String) -> Bool = { _ in false }
    /// Gesten über dem Foto, dessen Ausschnitt gerade gewählt wird. true heißt: Das Foto hat sich bewegt, nicht die Seiten.
    var photo: (PhotoGestures.Move, CGPoint) -> Bool = { _, _ in false }
    /// Die gewählte Seite.
    var chosen: () -> UUID? = { nil }
    /// Alle Seiten in ihrer Reihenfolge und das Cover.
    var ids: () -> [UUID] = { [] }
    /// Sichtbarer Bereich im Koordinatensystem „book“.
    var visible = CGRect.zero { didSet { look() } }
    let place = BookPlace()
    /// Wie weit die Seiten verschoben sind, und welche davon gezeichnet sind.
    private(set) var offset = CGPoint.zero
    private var drawn = 0..<0

    static func keep(_ width: Double) -> Double { min(most, max(least, width)) }
    /// Eine Doppelseite, so groß wie sie ganz ins Fenster passt.
    static func fit(_ size: CGSize, ratio: Double) -> Double { keep(min((size.width - 2*BookGrid.edge - 2)/2, (size.height - 2*BookGrid.edge - BookGrid.label - 1)*ratio)) }

    /// Wird beim Zeichnen gefragt und merkt sich dabei den neuen Stand.
    func range(_ now: BookGrid) -> Range<Int> {
        grid = now; if lens == nil { width = now.width }
        drawn = now.shown(from: now.keep(offset).y); look(); return drawn
    }
    func frame(_ page: UUID, in grid: BookGrid) -> CGRect? {
        if page == BookCover.id { return grid.cover == nil ? nil : grid.frame(nil) }
        return ids().firstIndex(of: page).map { grid.frame($0) }
    }
    /// Lage aller Seiten im Koordinatensystem „book“.
    var pages: [UUID: CGRect] {
        var all = ids().enumerated().map { ($1, grid.frame($0)) }
        if grid.cover != nil { all.append((BookCover.id, grid.frame(nil))) }
        return Dictionary(all.map { ($0, $1.offsetBy(dx: visible.minX - offset.x, dy: visible.minY - offset.y)) }, uniquingKeysWith: { a, _ in a })
    }
    private var looks = false
    /// Schaut gleich nach dem Zeichnen, welche Seiten zu sehen sind.
    private func look() {
        guard !looks else { return }
        looks = true; DispatchQueue.main.async { [weak self] in self?.looks = false; self?.find() }
    }
    private func find() {
        let area = visible, all = pages, order = [BookCover.id] + ids()
        guard area.width > 0, area.height > 0 else { return }
        let seen = Set(all.filter { let r = $0.value.intersection(area); return !r.isNull && r.height >= min($0.value.height, area.height)/2 && r.width >= min($0.value.width, area.width)/3 }.keys)
        // Etwas links der Mitte: Liegen beide Seiten gleich nah, zählt die linke.
        let p = CGPoint(x: area.midX - 6, y: area.midY)
        let near = order.compactMap { id in all[id].map { (id, distance($0, p), hypot($0.midX - p.x, $0.midY - p.y)) } }.min { ($0.1, $0.2) < ($1.1, $1.2) }?.0
        place.update(seen, near, chosen: chosen())
    }
    private func distance(_ r: CGRect, _ p: CGPoint) -> Double { hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)) }
    /// `at` liegt im Koordinatensystem „book“. Mit `live` wird während der Bewegung nur das fertige Bild vergrößert, das bleibt flüssig.
    func scale(_ factor: Double, at p: CGPoint, live: Bool = true) {
        let next = Self.keep(width*factor)
        guard abs(next - width) > 0.01 else { return }
        calm = false; fresh = false
        if let h = hold, h.until > Date(), hypot(h.at.x - p.x, h.at.y - p.y) < 2 { hold?.until = Date().addingTimeInterval(1) }
        else {
            // Während der Bewegung zeigt das Bild eine andere Stelle als die Seiten darunter.
            let q = lens.map { CGPoint(x: $0.from.x + (p.x - $0.to.x)/$0.k, y: $0.from.y + (p.y - $0.to.y)/$0.k) } ?? p
            if let (page, r) = pages.min(by: { distance($0.value, q) < distance($1.value, q) }), r.width > 0, r.height > 0 {
                hold = Hold(page: page, u: (q.x - r.minX)/r.width, v: (q.y - r.minY)/r.height, at: p, until: Date().addingTimeInterval(1))
            }
        }
        width = next
        let k = next/grid.width
        guard live, k > 0.72, k < 1.9, look(k) else { commit(); return }
        rest?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.commit() }
        rest = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }
    /// Zoomt und rückt eine Stelle der Seite in die Mitte.
    func center(_ page: UUID, u: Double, v: Double, width next: Double) {
        hold = Hold(page: page, u: u, v: v, at: CGPoint(x: visible.midX, y: visible.midY), until: Date().addingTimeInterval(1))
        width = next; calm = false; fresh = false; commit()
    }
    /// Vergrößerung des fertigen Bildes: `from` liegt danach bei `to`.
    private(set) var lens: (k: Double, from: CGPoint, to: CGPoint)?
    private var rest: DispatchWorkItem?

    /// Verschiebung, bei der die festgehaltene Stelle in der neuen Breite wieder unter dem Zeiger liegt, und diese Stelle selbst.
    private func goal() -> (offset: CGPoint, spot: CGPoint)? {
        var next = grid; next.width = width
        guard let h = hold, let r = frame(h.page, in: next) else { return nil }
        let spot = CGPoint(x: r.minX + h.u*r.width, y: r.minY + h.v*r.height)
        return (next.keep(CGPoint(x: spot.x - h.at.x + visible.minX, y: spot.y - h.at.y + visible.minY)), spot)
    }
    /// Vergrößert nur das Bild und landet dabei genau dort, wo die Seiten nach dem Zeichnen liegen werden.
    private func look(_ k: Double) -> Bool {
        guard let h = hold, let r = frame(h.page, in: grid), let (then, spot) = goal(), let pad, let area = pad.enclosingScrollView, let layer = area.contentView.layer else { return false }
        let from = CGPoint(x: r.minX + h.u*r.width - offset.x + visible.minX, y: r.minY + h.v*r.height - offset.y + visible.minY)
        let to = CGPoint(x: spot.x - then.x + visible.minX, y: spot.y - then.y + visible.minY)
        lens = (k, from, to)
        // Vom Fenster in die Ebene, in der die Seiten liegen. Deren Nullpunkt ist der Ankerpunkt der Ebene.
        let clip = area.contentView
        func inside(_ p: CGPoint) -> CGPoint {
            let q = clip.convert(CGPoint(x: p.x - visible.minX + area.bounds.minX, y: p.y - visible.minY + area.contentInsets.top + area.bounds.minY), from: area), b = layer.bounds
            return CGPoint(x: q.x - b.minX - layer.anchorPoint.x*b.width, y: q.y - b.minY - layer.anchorPoint.y*b.height)
        }
        let a = inside(from), b = inside(to)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.sublayerTransform = CATransform3DMakeAffineTransform(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: b.x - a.x*k, ty: b.y - a.y*k))
        CATransaction.commit()
        return true
    }
    /// Zeichnet die Seiten in der neuen Größe und nimmt im selben Augenblick die Vergrößerung des Bildes zurück.
    func commit() {
        rest?.cancel(); rest = nil
        guard abs(width - grid.width) > 0.001 || lens != nil else { return }
        let then = goal()?.offset ?? offset, window = pad?.window?.contentView
        CATransaction.begin(); CATransaction.setDisableActions(true)
        lens = nil; grid.width = width; offset = then; busy = true
        resize(width)
        for _ in 0..<2 { window?.layoutSubtreeIfNeeded(); pad?.go(to: then) }
        busy = false; look(); pad?.enclosingScrollView?.contentView.layer?.sublayerTransform = CATransform3DIdentity
        CATransaction.commit()
        jump(to: then)
        hold?.until = Date().addingTimeInterval(0.5)
    }
    private var busy = false, jumps = 0
    /// Seit dem Öffnen wurde noch nichts verschoben oder vergrößert.
    private var calm = false
    /// Die neue Größe steht manchmal erst nach dem nächsten Zeichnen fest, deshalb wird noch einmal nachgerückt.
    private func jump(to p: @escaping @autoclosure () -> CGPoint) {
        jumps += 1; let mine = jumps
        for wait in [0.0, 0.05, 0.15] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.jumps == mine, self.lens == nil else { return }
            self.pad?.go(to: self.grid.keep(p()))
        } }
    }
    /// Die Seiten wurden verschoben.
    func scrolled(_ p: CGPoint) {
        guard !busy else { return }
        offset = p; look()
        if grid.shown(from: grid.keep(p).y) != drawn { refresh() }
    }
    /// Das Fenster oder eine Seitenleiste wurde breiter oder schmaler: Was in der Mitte war, bleibt dort.
    func resized(_ old: Double, _ new: Double) {
        guard lens == nil, grid.need > new else { return }
        if calm { middle(); return }
        let x = (grid.need > old ? offset.x : (grid.need - old)/2) + (old - new)/2, y = offset.y
        jump(to: CGPoint(x: x, y: y))
    }
    /// Rückt das Buch waagerecht in die Mitte, falls es breiter ist als das Fenster.
    func middle() { calm = true; jump(to: CGPoint(x: (self.grid.size.width - self.grid.room.width)/2, y: self.offset.y)) }
    /// Nach dem Öffnen eines Buchs: Solange niemand zoomt oder scrollt, ist die Doppelseite ganz zu sehen, auch wenn das Fenster seine Größe noch ändert.
    var fresh = false
    /// Die Seite, auf der man zuletzt war. nil zeigt den Anfang des Buchs.
    var first: UUID?
    func fill() {
        guard fresh, grid.room.width > 100, grid.room.height > 100 else { return }
        let next = Self.fit(grid.room, ratio: 1/grid.page)
        if abs(next - grid.width) > 0.5 { width = next; commit() }
        calm = true
        jump(to: CGPoint(x: (self.grid.size.width - self.grid.room.width)/2, y: self.first.flatMap { self.frame($0, in: self.grid) }.map { $0.midY + BookGrid.label/2 - self.grid.room.height/2 } ?? 0))
    }
    /// Schiebt so wenig wie möglich, bis die Seite samt Nachbarseite zu sehen ist. Passen nicht beide hinein, zählt die Seite.
    func reveal(_ page: UUID) {
        release()
        guard let r = frame(page, in: grid) else { return }
        func near(_ now: Double, _ a: Double, _ b: Double, _ room: Double) -> Double { b - a > room ? a : min(a, max(b - room, now)) }
        let wide = grid.need > grid.room.width
        let next = CGPoint(x: wide ? near(offset.x, r.minX - 12, r.maxX + 12, grid.room.width) : offset.x, y: near(offset.y, r.minY - 12, r.maxY + BookGrid.label + 12, grid.room.height))
        pad?.go(to: grid.keep(next)); jump(to: next)
    }
    /// Sobald man selbst scrollt, gilt die gemerkte Stelle nicht mehr.
    func release() { commit(); hold = nil; jumps += 1; calm = false; fresh = false }

    /// Liegt unsichtbar hinter den Seiten und fängt Spreizen und Scrollen mit ⌘ ab, bevor die Seiten sie sehen.
    final class Pad: NSView {
        weak var zoom: BookZoom?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop(); watch()
            if window != nil { monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel, .keyDown]) { [weak self] e in self.map { $0.take(e) } ?? e } }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; if let seen { NotificationCenter.default.removeObserver(seen) }; seen = nil }
        /// nil heißt: verbraucht.
        func take(_ e: NSEvent) -> NSEvent? {
            guard let zoom, e.window === window, let area = enclosingScrollView else { return e }
            if e.type == .keyDown {
                // Beim Schreiben, zum Beispiel im Textfeld, gehören Kopieren, Einfügen und Rückgängig dem Feld.
                let held = e.modifierFlags.intersection([.command, .shift, .option, .control])
                guard held.contains(.command), window?.attachedSheet == nil, var key = e.charactersIgnoringModifiers?.lowercased() else { return e }
                if held == [.command, .shift], key == "z" { key = "Z" } else if held != .command { return e }
                // Ist dort nichts markiert, kopiert ⌘C den ganzen Text samt Aussehen.
                if let field = window?.firstResponder as? NSText, key != "c" || field.selectedRange.length > 0 { return e }
                return zoom.shortcut(key) ? nil : e
            }
            let p = area.convert(e.locationInWindow, from: nil)
            guard area.bounds.contains(p) else { return e }
            let at = CGPoint(x: zoom.visible.minX + p.x, y: zoom.visible.minY + (area.isFlipped ? p.y : area.bounds.height - p.y))
            if e.type == .magnify { if zoom.photo(.zoom(1 + e.magnification), at) { return nil }; zoom.scale(1 + e.magnification, at: at); if e.phase == .ended || e.phase == .cancelled { zoom.commit() }; return nil }
            let move = PhotoGestures.Move(e)
            if zoom.photo(move, at) { return nil }
            // Ohne ⌘ blättert auch das Mausrad durch die Seiten.
            guard e.modifierFlags.contains(.command) else { zoom.release(); return e }
            if case .zoom(let factor) = move { zoom.scale(factor, at: at) }
            return nil
        }
        /// Verschiebt die Seiten. (0, 0) ist ganz oben links.
        func go(to p: CGPoint) {
            guard let area = enclosingScrollView else { return }
            let clip = area.contentView; var next = clip.bounds
            next.origin = CGPoint(x: p.x - area.contentInsets.left, y: p.y - area.contentInsets.top)
            clip.scroll(to: clip.constrainBoundsRect(next).origin); area.reflectScrolledClipView(clip)
            // Ändert das System nur den Rand oben, meldet es keine Verschiebung. Dann wäre die gemerkte Lage falsch.
            // Nur am Ziel: Beim Vergrößern ist die Fläche kurz noch zu klein, und dieser Zwischenstand zählt nicht.
            if abs(clip.bounds.minX - next.minX) < 1, abs(clip.bounds.minY - next.minY) < 1 { note(area) }
        }
        private func note(_ area: NSScrollView) { let o = area.contentView.bounds.origin; zoom?.scrolled(CGPoint(x: o.x + area.contentInsets.left, y: o.y + area.contentInsets.top)) }
        private func watch() {
            if let seen { NotificationCenter.default.removeObserver(seen) }; seen = nil
            guard window != nil, let area = enclosingScrollView else { return }
            area.contentView.postsBoundsChangedNotifications = true
            seen = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: area.contentView, queue: nil) { [weak self] _ in MainActor.assumeIsolated {
                guard let self, let area = self.enclosingScrollView else { return }
                self.note(area)
            } }
        }
        private var seen: NSObjectProtocol?
    }
}

struct BookZoomPad: NSViewRepresentable {
    let zoom: BookZoom
    func makeNSView(context: Context) -> BookZoom.Pad { let pad = BookZoom.Pad(); pad.zoom = zoom; zoom.pad = pad; return pad }
    func updateNSView(_ pad: BookZoom.Pad, context: Context) { pad.zoom = zoom; zoom.pad = pad }
    static func dismantleNSView(_ pad: BookZoom.Pad, coordinator: ()) { pad.stop() }
}

/// Lupen für die Seitengröße, dieselben wie in der Vorschau.
struct BookZoomButtons: View {
    let design: BookDesign
    var body: some View {
        Button { design.magnify?(0.8, false) } label: { Label("Verkleinern", systemImage: "minus.magnifyingglass") }.help("Seiten verkleinern (−). Mit 0 ist eine Doppelseite ganz zu sehen.")
        Button { design.magnify?(1.25, false) } label: { Label("Vergrößern", systemImage: "plus.magnifyingglass") }.help("Seiten vergrößern (+). Mit 0 ist eine Doppelseite ganz zu sehen.")
    }
}
