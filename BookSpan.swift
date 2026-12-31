import SwiftUI

// Ein Foto über zwei Seiten: Beide Seiten tragen dasselbe Foto und zeigen je eine Hälfte. Alles Weitere rechnet mit dem großen Feld, das über die Seite hinausreicht.

/// Merkmal einer Seite, deren Foto auf der Seite daneben weitergeht.
struct BookSpan: Codable, Equatable, Sendable {
    /// Die Seite mit der anderen Hälfte.
    var other: UUID
    var right: Bool
    /// Das Feld über beide Seiten, gemessen auf dieser Seite. In der Mitte stoßen die beschnittenen Seiten aneinander, dort überlappt der Beschnitt.
    func frame(_ format: BookFormat) -> CGRect {
        CGRect(x: right ? -format.trim.width : 0, y: 0, width: format.trim.width*2 + format.bleed*2, height: format.height)
    }
}

extension BookSheet {
    /// Der Teil eines Felds, der auf dieser Seite liegt, und der Ausschnitt des Fotos dazu.
    func seen(_ slot: CGRect, _ crop: CGRect, _ format: BookFormat) -> (slot: CGRect, crop: CGRect) {
        guard span != nil else { return (slot, crop) }
        let part = slot.intersection(format.page), x = crop.width/slot.width, y = crop.height/slot.height
        return (part, CGRect(x: crop.minX + (part.minX - slot.minX)*x, y: crop.minY + (part.minY - slot.minY)*y, width: part.width*x, height: part.height*y))
    }
}

extension BookLayout {
    /// Die Nummern beider Hälften, links zuerst, gezählt ab 0.
    func halves(_ id: UUID) -> (left: Int, right: Int)? {
        guard let i = pages.firstIndex(where: { $0.id == id }), let span = pages[i].span, let k = pages.firstIndex(where: { $0.id == span.other }) else { return nil }
        return span.right ? (k, i) : (i, k)
    }
    /// Hält nach jeder Änderung beide Hälften zusammen: gleiches Foto, nebeneinander, links auf einer linken Seite.
    mutating func mend(_ old: BookLayout) {
        guard pages.contains(where: { $0.span != nil }) else { return }
        let before = Dictionary(old.pages.map { ($0.id, $0.photos) }, uniquingKeysWith: { a, _ in a })
        for i in pages.indices {
            guard let span = pages[i].span else { continue }
            if let k = pages.firstIndex(where: { $0.id == span.other }) {
                if let its = pages[k].span, its.other == pages[i].id, its.right != span.right {
                    guard !span.right else { continue }
                    // Die geänderte Hälfte gibt vor, was beide zeigen.
                    let changed = before[pages[k].id].map { $0 != pages[k].photos } ?? false
                    var photo = pages[changed ? k : i].photos.first ?? nil
                    photo?.shape = nil
                    pages[i].photos = [photo]; pages[k].photos = [photo]
                } else {
                    // Die andere Seite hat ein neues Layout und das Foto behalten. Hier bleibt eine leere Seite mit ihren Texten.
                    var rest = BookSheet.blank(); rest.id = pages[i].id; rest.texts = pages[i].texts; rest.paper = pages[i].paper; rest.repeats = pages[i].repeats
                    pages[i] = rest
                }
            } else { pages[i].use(BookTemplate.whole(1)); pages[i].fill() }
        }
        let good = pages.allSatisfy { p in guard p.span != nil else { return true }; return halves(p.id).map { $0.left % 2 == 1 && $0.right == $0.left + 1 } ?? false }
        guard !good else { return }
        var rest = pages, result = [BookSheet]()
        while !rest.isEmpty {
            let page = rest.removeFirst()
            guard let span = page.span, let k = rest.firstIndex(where: { $0.id == span.other }) else { result.append(page); continue }
            let other = rest.remove(at: k)
            // Links liegen die Seiten mit ungerader Nummer. Sonst rückt die nächste Seite davor, vor Karten und Texten eine leere.
            if result.count % 2 == 0 { result.append(rest.first.map { $0.span == nil && !$0.fixed } == true ? rest.removeFirst() : .blank()) }
            result += span.right ? [other, page] : [page, other]
        }
        if pages.count % 2 == 0, result.count % 2 == 1 { result.append(.blank()) }
        pages = result
    }
}

extension BookDesign {
    /// Die beiden Seiten, die hier nebeneinander liegen, wenn ein Foto über beide passt. Seite 1 liegt allein, Karten und Listen brauchen ihre Seite.
    func opening(_ id: UUID) -> (left: BookSheet, right: BookSheet)? {
        guard let i = book.pages.firstIndex(where: { $0.id == id }), i > 0 else { return nil }
        let l = i % 2 == 1 ? i : i - 1
        guard l + 1 < book.pages.count else { return nil }
        let left = book.pages[l], right = book.pages[l + 1]
        return [left, right].allSatisfy { $0.map == nil && $0.list == nil } ? (left, right) : nil
    }
    /// Beide Seiten mit einem Foto darüber. Genommen wird das erste Foto der gewählten Seite, sonst das der anderen.
    func spanned(_ id: UUID) -> (left: BookSheet, right: BookSheet)? {
        guard let (left, right) = opening(id) else { return nil }
        if left.span != nil, right.span != nil { return (left, right) }
        let mine = left.id == id ? left : right, other = left.id == id ? right : left
        let photo = (mine.photos + other.photos).compactMap { $0 }.first.map { BookPhoto(file: $0.file) }
        func half(_ sheet: BookSheet, _ other: UUID, _ right: Bool) -> BookSheet {
            var s = sheet; s.use(BookTemplate.all[0]); s.fill(); s.photos = [photo]; s.span = BookSpan(other: other, right: right); return s
        }
        return (half(left, right.id, false), half(right, left.id, true))
    }
    /// Fotos dieser beiden Seiten, die danach keinen Platz mehr haben.
    func spareAfterSpan(_ id: UUID) -> Int {
        guard let (left, right) = opening(id), left.span == nil else { return 0 }
        return max(0, (left.photos + right.photos).compactMap { $0 }.count - 1)
    }
    func span(_ id: UUID) {
        guard let (left, right) = spanned(id) else { return }
        change { b in for new in [left, right] { if let i = b.pages.firstIndex(where: { $0.id == new.id }) { b.pages[i] = new } } }
    }
    /// Beide Hälften eines Fotos über zwei Seiten, links zuerst; nil bei allen anderen Seiten.
    func halves(_ id: UUID) -> [UUID]? { book.halves(id).map { [book.pages[$0.left].id, book.pages[$0.right].id] } }
    /// Wohin die Pfeile unter dem Buch eine Seite bringen. Über ein Foto, das zwei Seiten füllt, springt eine einzelne Seite hinweg.
    func target(_ id: UUID?, _ step: Int) -> Int? {
        guard let id, let i = book.pages.firstIndex(where: { $0.id == id }) else { return nil }
        if let at = book.halves(id) { let to = step > 0 ? at.left + 4 : at.left - 2; return to >= 1 && to <= book.pages.count ? to : nil }
        var k = i + step
        while book.pages.indices.contains(k), book.pages[k].span != nil { k += step }
        return book.pages.indices.contains(k) ? k : nil
    }
}

/// Auswahl „Über beide Seiten“ bei den Layouts. Das Bildchen zeigt beide Seiten nebeneinander.
struct SpanChoice: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet
    var body: some View {
        if let (left, right) = design.spanned(sheet.id) {
            let on = sheet.span != nil, spare = design.spareAfterSpan(sheet.id)
            PanelPart("Über beide Seiten")
            Button { if !on { design.span(sheet.id) } } label: {
                HStack(spacing: 0) { SmallPage(design: design, sheet: left, width: 114); SmallPage(design: design, sheet: right, width: 114) }
                    .overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray.opacity(0.5), lineWidth: on ? 3 : 1) }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Ein Foto füllt beide Seiten").accessibilityLabel("Ein Foto über beide Seiten").accessibilityAddTraits(on ? .isSelected : [])
            if on { PanelNote("In der Mitte verschwindet im gebundenen Buch ein schmaler Streifen im Falz. Schiebe Gesichter mit „Ausschnitt ändern“ etwas zur Seite.") }
            else if spare > 0 { PanelNote(spare == 1 ? "Das andere Foto dieser beiden Seiten steht danach unter „Fotos“ bei den nicht platzierten." : "Die \(spare) anderen Fotos dieser beiden Seiten stehen danach unter „Fotos“ bei den nicht platzierten.") }
        }
    }
}
