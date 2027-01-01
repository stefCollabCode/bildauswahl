import AppKit
import SwiftUI

// Seiten verschieben: mit der Maus am Griff unter der Seite oder mit den Knöpfen in der Leiste unter dem Buch.

extension BookLayout {
    /// Setzt Seiten, die hintereinander liegen, vor die Seite mit der Nummer `target`. Gezählt wird ab 0, so wie das Buch gerade ist.
    mutating func move(_ ids: [UUID], before target: Int) {
        guard let from = pages.firstIndex(where: { $0.id == ids.first }), from + ids.count <= pages.count, zip(ids, pages[from...]).allSatisfy({ $0 == $1.id }), (0...pages.count).contains(target), target < from || target > from + ids.count else { return }
        let taken = Array(pages[from..<from + ids.count])
        pages.removeSubrange(from..<from + ids.count)
        pages.insert(contentsOf: taken, at: target > from ? target - ids.count : target)
    }
}

extension BookDesign {
    func move(_ ids: [UUID], before target: Int) {
        change { $0.move(ids, before: target) }
        guard let first = ids.first, page.map({ !ids.contains($0) }) ?? true else { return }
        page = first; slot = nil; text = nil; swapping = nil
    }
}

extension BookDesign {
    /// Tauscht zwei Seiten. Alle anderen bleiben, wo sie sind.
    func exchange(_ a: UUID, _ b: UUID) {
        guard a != b, halves(a) == nil, halves(b) == nil, let i = book.pages.firstIndex(where: { $0.id == a }), let k = book.pages.firstIndex(where: { $0.id == b }) else { return }
        change { $0.pages.swapAt(i, k) }
        page = a; slot = nil; text = nil; swapping = nil
    }
}

/// Eine oder zwei Seiten, die gerade mit der Maus verschoben werden.
struct BookMove: Equatable {
    let ids: [UUID], from: Int
    /// Zeiger im Koordinatensystem „book“.
    var point = CGPoint.zero
    var goal: Goal?
    /// Eine Karte oder Etappenliste, direkt auf der Seite gegriffen, tauscht mit der Seite unter dem Zeiger.
    var swaps = false
    var onto: UUID?
    /// Wohin es geht, und der Strich, der das zeigt.
    struct Goal: Equatable { let index: Int, line: CGRect }
    static let line = 6.0

    /// `p` und der Strich zählen ab der linken oberen Ecke des ganzen Buchs. nil, wenn sich dort nichts ändern würde.
    /// Eine Doppelseite geht nur zwischen andere Doppelseiten. So bleibt jede Seite links oder rechts, wo sie war.
    static func goal(_ p: CGPoint, from: Int, double: Bool, count: Int, grid: BookGrid) -> Goal? {
        func far(_ r: CGRect) -> (Double, Double) { (hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)), hypot(r.midX - p.x, r.midY - p.y)) }
        func beam(_ r: CGRect, _ first: Bool, down: Bool) -> CGRect {
            down ? CGRect(x: r.minX, y: first ? r.minY - BookGrid.below/2 - line/2 : r.maxY + BookGrid.label + BookGrid.below/2 - line/2, width: r.width, height: line)
                : CGRect(x: (first ? r.minX : r.maxX) - line/2, y: r.minY, width: line, height: r.height)
        }
        if !double {
            guard let i = (0..<count).min(by: { far(grid.frame($0)) < far(grid.frame($1)) }) else { return nil }
            let r = grid.frame(i), first = p.x < r.midX, index = first ? i : i + 1
            return index == from || index == from + 1 ? nil : Goal(index: index, line: beam(r, first, down: false))
        }
        // Zuerst Seite 1, die allein liegt, dann jede Doppelseite mit ihrer linken Seite.
        let spreads = [0] + Array(stride(from: 1, to: count, by: 2))
        func box(_ i: Int) -> CGRect { let r = grid.frame(i); return i == 0 ? r : CGRect(x: r.minX, y: r.minY, width: r.width*2 + 1, height: r.height) }
        guard count > 1, let i = spreads.min(by: { far(box($0)) < far(box($1)) }) else { return nil }
        let r = box(i), down = grid.columns == 1
        // Vor Seite 1 und hinter eine einzelne letzte Seite passt keine Doppelseite.
        let first = i > 0 && (i + 2 > count || (down ? p.y < r.midY : p.x < r.midX)), index = first ? i : i == 0 ? 1 : i + 2
        return index == from || index == from + 2 ? nil : Goal(index: index, line: beam(r, first, down: down))
    }
}

extension BookZoom {
    /// Rechnet eine Stelle aus dem Koordinatensystem „book“ in das ganze Buch um.
    func inside(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - visible.minX + offset.x, y: p.y - visible.minY + offset.y) }
    /// So schnell rollt das Buch weiter, wenn beim Ziehen der Zeiger nah am oberen oder unteren Rand steht.
    static func pace(_ y: Double, _ area: CGRect) -> Double {
        let zone = min(60, area.height/4), up = area.minY + zone - y, down = y - area.maxY + zone
        return up > 0 ? -min(1, up/zone)*16 : down > 0 ? min(1, down/zone)*16 : 0
    }
}

/// Führt das Ziehen am Griff. Steht der Zeiger nah am Rand, rollt das Buch weiter.
@MainActor final class BookMover: ObservableObject {
    @Published private(set) var moving: BookMove?
    private var timer: Timer?
    private var pace = 0.0
    func drag(_ ids: [UUID], from: Int, to p: CGPoint, _ zoom: BookZoom, swaps: Bool = false) {
        if moving == nil { moving = BookMove(ids: ids, from: from, swaps: swaps) }
        moving?.point = p; aim(zoom); roll(BookZoom.pace(p.y, zoom.visible), zoom)
    }
    func drop(_ design: BookDesign, _ zoom: BookZoom) {
        aim(zoom)
        if let moving, let goal = moving.goal { design.move(moving.ids, before: goal.index) }
        if let moving, let onto = moving.onto { design.exchange(moving.ids[0], onto) }
        cancel()
    }
    func cancel() { stop(); if moving != nil { moving = nil } }
    /// Sucht die Stelle unter dem Zeiger. Neben dem Buch losgelassen ändert sich nichts.
    private func aim(_ zoom: BookZoom) {
        guard let now = moving else { return }
        if now.swaps {
            moving?.onto = zoom.visible.contains(now.point) ? zoom.pages.first { $0.key != BookCover.id && $0.key != now.ids[0] && $0.value.contains(now.point) }?.key : nil
            return
        }
        moving?.goal = zoom.visible.contains(now.point) ? BookMove.goal(zoom.inside(now.point), from: now.from, double: now.ids.count == 2, count: zoom.ids().count, grid: zoom.grid) : nil
    }
    private func roll(_ pace: Double, _ zoom: BookZoom) {
        self.pace = pace
        guard pace != 0 else { stop(); return }
        guard timer == nil else { return }
        zoom.release()
        let next = Timer(timeInterval: 1.0/60, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            let old = zoom.offset
            zoom.pad?.go(to: zoom.grid.keep(CGPoint(x: old.x, y: old.y + self.pace)))
            if zoom.offset != old { self.aim(zoom) }
        } }
        timer = next; RunLoop.main.add(next, forMode: .common)
    }
    private func stop() { timer?.invalidate(); timer = nil }
}

/// Griff unter einer Seite oder in der Mitte unter einer Doppelseite.
struct PageGrip: View {
    let title: String, double: Bool, on: Bool
    static let height = 26.0
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            if double { Image(systemName: "rectangle.split.2x1") }
            if !title.isEmpty { Text(title).monospacedDigit().lineLimit(1).fixedSize() }
        }
        .font(.callout.weight(.medium)).foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 9).frame(height: Self.height)
        .background(on ? Color.accentColor : Color(nsColor: .controlBackgroundColor), in: Capsule())
        .overlay { Capsule().strokeBorder(.gray.opacity(0.45), lineWidth: on ? 0 : 1) }
        .contentShape(Capsule()).onHover { ($0 ? NSCursor.openHand : NSCursor.arrow).set() }
        .help(double ? "Ziehen verschiebt die ganze Doppelseite. Alle anderen Seiten bleiben links oder rechts, wo sie sind." : "Ziehen verschiebt diese Seite")
    }
}

/// Knöpfe zum Verschieben der gewählten Seite, immer an derselben Stelle unter dem Buch.
struct PageMoveButtons: View {
    @ObservedObject var design: BookDesign
    var named = true
    var body: some View {
        let i = design.book.pages.firstIndex { $0.id == design.page }
        HStack(spacing: 6) {
            if named { Text("Seite verschieben").font(.body.weight(.medium)).fixedSize().foregroundStyle(i == nil ? .secondary : .primary) }
            button("arrow.left", "Seite nach vorn", -1, design.target(design.page, -1) != nil)
            button("arrow.right", "Seite nach hinten", 1, design.target(design.page, 1) != nil)
        }.controlSize(.large)
    }
    private func button(_ icon: String, _ name: String, _ step: Int, _ can: Bool) -> some View {
        Button { design.movePage(step) } label: { Image(systemName: icon).font(.body.weight(.bold)).frame(width: 26) }
            .disabled(!can).help(design.current == nil ? "Klicke zuerst auf eine Seite" : name).accessibilityLabel(name)
    }
}

/// Löscht die gewählte Seite oder das Cover. Liegt bei allem, was ganze Seiten betrifft, mit Abstand zu den Pfeilen.
struct PageDeleteButton: View {
    @ObservedObject var design: BookDesign
    @ObservedObject var place: BookPlace
    /// Nur was markiert und auch zu sehen ist. Nach dem Scrollen verschwände sonst unbemerkt eine andere Seite.
    static func target(_ design: BookDesign, _ place: BookPlace) -> UUID? { design.page.flatMap { place.seen.contains($0) && design.book.has($0) ? $0 : nil } }
    var named = true
    var body: some View {
        let cover = design.page == BookCover.id, i = design.book.pages.firstIndex { $0.id == design.page }, can = Self.target(design, place) != nil
        let name = cover ? "Cover löschen" : "Seite löschen"
        Button { if cover { design.removeCover() } else { design.deletePage() } } label: {
            if named { Label(name, systemImage: "trash").font(.body.weight(.medium)) } else { Image(systemName: "trash").font(.body.weight(.medium)) }
        }
        .controlSize(.large).fixedSize().disabled(!can).accessibilityLabel(name)
        .help(!can ? "Klicke zuerst auf eine Seite" : cover ? "Cover löschen. Seine Fotos stehen danach unter „Nicht platziert“." : (design.page.flatMap(design.halves) == nil ? "Seite \((i ?? 0) + 1) löschen. Ihre Fotos bleiben im Fotobuch." : "Beide Seiten löschen, über die dieses Foto reicht. Das Foto bleibt im Fotobuch."))
    }
}
