import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Fotobuch ohne Fenster: Formate, Vorlagen, Vorschlag, Zeichnen und Export der Seiten.
// Alle Maße in Millimetern, Ursprung oben links auf der Druckfläche.

/// Ein Buchformat. Vorlagen sind anteilig beschrieben, deshalb genügt für ein weiteres Format ein Eintrag in `all`.
struct BookFormat: Identifiable, Equatable, Sendable {
    let id: String, name: String
    /// Druckfläche einschließlich Beschnitt.
    let width: Double, height: Double
    /// Wird nach dem Druck rundherum abgeschnitten.
    let bleed: Double
    let pages: ClosedRange<Int>, step: Int
    /// Nächste Seitenzahl, die sich drucken lässt.
    func allowed(_ n: Int) -> Int {
        let n = min(pages.upperBound, max(pages.lowerBound, n))
        return pages.lowerBound + (n - pages.lowerBound + step - 1)/step*step
    }
    /// Sichtbarer weißer Rand bei Vorlagen mit Rand.
    var margin = 12.0
    /// Maße des Covers; ohne diese Angabe lässt sich für das Format keins gestalten.
    var cover: CoverSize?

    /// myposter hat je nach Einband andere Maße. Neue Formate deshalb immer an den Produktionsdaten prüfen.
    static let all = [BookFormat(id: "myposter-digital-a4-quer", name: "A4 quer, Hardcover · myposter", width: 273, height: 211, bleed: 3, pages: 24...156, step: 2, cover: .myposterA4),
                      BookFormat(id: "myposter-digital-20x20-soft", name: "20 × 20 cm, Softcover · myposter", width: 208, height: 211, bleed: 3, pages: 24...156, step: 2, cover: .myposterSquareSoft)]
    static func find(_ id: String) -> BookFormat? { all.first { $0.id == id } }

    var page: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    /// Was nach dem Beschnitt übrig bleibt.
    var trim: CGRect { page.insetBy(dx: bleed, dy: bleed) }
    var inner: CGRect { trim.insetBy(dx: margin, dy: margin) }
}

/// Aufteilung einer Seite in Bildfelder.
struct BookTemplate: Identifiable, Equatable, Sendable {
    /// `whole` zeigt Bilder unbeschnitten, `margin` lässt einen weißen Rand, `bleed` geht bis über die Schnittkante.
    /// `own` ist ein selbst angelegtes Layout, es steht dann in `own`.
    enum Style: Sendable { case whole, margin, bleed, own }
    let id: String, name: String, style: Style
    /// Anteile der Fläche; bei `whole` mit mehreren Fotos zählt nur die Anzahl.
    let cells: [CGRect]
    /// Feste Anordnung unbeschnittener Fotos: wie viele in jeder Zeile oder Spalte stehen. Ohne sie sucht die App die größte.
    enum Plan: Equatable, Sendable { case rows([Int]), columns([Int]) }
    var plan: Plan?
    var own: PageLayout?
    var count: Int { cells.count }

    static let gap = 6.0, bleedGap = 3.0
    private static func t(_ id: String, _ name: String, _ style: Style, _ cells: [[Double]]) -> BookTemplate {
        .init(id: id, name: name, style: style, cells: cells.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) })
    }
    /// In jedem Format 12 × 8 cm, so groß wie das Foto auf der Rückseite des Covers. Die Anteile gelten für A4 quer und dienen nur als Merkmal.
    private static let small = [[0.5 - 60.0/243, 0.5 - 40.0/181, 120.0/243, 80.0/181]]
    private static let smallSize = CGSize(width: 120, height: 80)
    private static let one = [[0.0, 0, 1, 1]], beside = [[0, 0, 0.5, 1], [0.5, 0, 0.5, 1]], third = 1.0/3
    private static let left3 = [[0, 0, 2*third, 1], [2*third, 0, third, 0.5], [2*third, 0.5, third, 0.5]]
    private static let quad = [[0, 0, 0.5, 0.5], [0.5, 0, 0.5, 0.5], [0, 0.5, 0.5, 0.5], [0.5, 0.5, 0.5, 0.5]]
    /// Zeilen mit so vielen gleich breiten Feldern, alle Zeilen gleich hoch.
    private static func lines(_ parts: [Int]) -> [[Double]] {
        let tall = 1/Double(parts.count)
        return parts.enumerated().flatMap { row, n in (0..<n).map { [Double($0)/Double(n), Double(row)*tall, 1/Double(n), tall] } }
    }
    private static let big5 = [[0, 0, 0.5, 1], [0.5, 0, 0.25, 0.5], [0.75, 0, 0.25, 0.5], [0.5, 0.5, 0.25, 0.5], [0.75, 0.5, 0.25, 0.5]]
    private static let big6 = [[0, 0, 2*third, 2*third], [2*third, 0, third, third], [2*third, third, third, third], [0, 2*third, third, third], [third, 2*third, third, third], [2*third, 2*third, third, third]]
    private static let big7 = [[0, 0, 0.5, 1]] + (0..<6).map { [0.5 + Double($0 % 2)*0.25, Double($0/2)*third, 0.25, third] }
    private static func w(_ id: String, _ name: String, _ plan: Plan) -> BookTemplate {
        let parts: [Int]; switch plan { case .rows(let p), .columns(let p): parts = p }
        return .init(id: id, name: name, style: .whole, cells: Array(repeating: CGRect(x: 0, y: 0, width: 1, height: 1), count: parts.reduce(0, +)), plan: plan)
    }
    static let all = [
        t("voll1", "Randlos", .bleed, one), t("rand1", "Mit Rand", .margin, one), t("ganz1", "Unbeschnitten", .whole, one),
        t("mitte1", "Klein in der Mitte", .whole, small),
        t("voll2", "Zwei randlos", .bleed, beside), t("rand2", "Zwei nebeneinander", .margin, beside),
        t("rand2u", "Zwei übereinander", .margin, [[0, 0, 1, 0.5], [0, 0.5, 1, 0.5]]),
        t("rand2g", "Groß und schmal", .margin, [[0, 0, 0.64, 1], [0.64, 0, 0.36, 1]]), t("ganz2", "Zwei unbeschnitten", .whole, beside),
        t("voll3", "Groß und zwei kleine, randlos", .bleed, left3), t("rand3", "Groß und zwei kleine", .margin, left3),
        t("rand3o", "Groß oben, zwei unten", .margin, [[0, 0, 1, 0.58], [0, 0.58, 0.5, 0.42], [0.5, 0.58, 0.5, 0.42]]), t("ganz3", "Drei unbeschnitten", .whole, left3),
        t("voll4", "Vier randlos", .bleed, quad), t("rand4", "Vier mit Rand", .margin, quad),
        t("rand4g", "Groß und drei kleine", .margin, [[0, 0, 0.7, 1], [0.7, 0, 0.3, third], [0.7, third, 0.3, third], [0.7, 2*third, 0.3, third]]), t("ganz4", "Vier unbeschnitten", .whole, quad),
        w("ganz2n", "Zwei ganze nebeneinander", .rows([2])), w("ganz2u", "Zwei ganze untereinander", .columns([2])),
        w("ganz3l", "Drei ganze, eins links", .columns([1, 2])), w("ganz3r", "Drei ganze, eins rechts", .columns([2, 1])),
        w("ganz3o", "Drei ganze, eins oben", .rows([1, 2])), w("ganz3p", "Drei ganze, eins unten", .rows([2, 1])),
        w("ganz3n", "Drei ganze nebeneinander", .rows([3])), w("ganz3u", "Drei ganze untereinander", .columns([3])),
        w("ganz4z", "Vier ganze in zwei Zeilen", .rows([2, 2])), w("ganz4s", "Vier ganze in zwei Spalten", .columns([2, 2])),
        w("ganz4l", "Vier ganze, eins links", .columns([1, 3])), w("ganz4r", "Vier ganze, eins rechts", .columns([3, 1])),
        w("ganz4o", "Vier ganze, eins oben", .rows([1, 3])), w("ganz4p", "Vier ganze, eins unten", .rows([3, 1])),
        w("ganz4n", "Vier ganze nebeneinander", .rows([4])),
        t("voll5", "Fünf randlos", .bleed, lines([2, 3])), t("rand5", "Zwei oben, drei unten", .margin, lines([2, 3])), t("rand5u", "Drei oben, zwei unten", .margin, lines([3, 2])),
        t("rand5g", "Groß und vier kleine", .margin, big5), t("ganz5", "Fünf unbeschnitten", .whole, lines([2, 3])),
        w("ganz5o", "Fünf ganze, zwei oben", .rows([2, 3])), w("ganz5p", "Fünf ganze, drei oben", .rows([3, 2])),
        w("ganz5l", "Fünf ganze, eins links", .columns([1, 2, 2])), w("ganz5r", "Fünf ganze, eins rechts", .columns([2, 2, 1])),
        w("ganz5m", "Fünf ganze, eins in der Mitte", .columns([2, 1, 2])), w("ganz5s", "Fünf ganze in zwei Spalten", .columns([2, 3])),
        t("voll6", "Sechs randlos", .bleed, lines([3, 3])), t("rand6", "Sechs in zwei Zeilen", .margin, lines([3, 3])), t("rand6d", "Sechs in drei Zeilen", .margin, lines([2, 2, 2])),
        t("rand6g", "Groß und fünf kleine", .margin, big6), t("ganz6", "Sechs unbeschnitten", .whole, lines([3, 3])),
        w("ganz6z", "Sechs ganze in zwei Zeilen", .rows([3, 3])), w("ganz6d", "Sechs ganze in drei Zeilen", .rows([2, 2, 2])),
        w("ganz6o", "Sechs ganze, zwei oben", .rows([2, 4])), w("ganz6p", "Sechs ganze, vier oben", .rows([4, 2])),
        w("ganz6l", "Sechs ganze, eins links", .columns([1, 2, 3])), w("ganz6r", "Sechs ganze, eins rechts", .columns([3, 2, 1])),
        t("voll7", "Sieben randlos", .bleed, lines([3, 4])), t("rand7", "Drei oben, vier unten", .margin, lines([3, 4])), t("rand7u", "Vier oben, drei unten", .margin, lines([4, 3])),
        t("rand7g", "Groß und sechs kleine", .margin, big7), t("ganz7", "Sieben unbeschnitten", .whole, lines([3, 4])),
        w("ganz7o", "Sieben ganze, drei oben", .rows([3, 4])), w("ganz7p", "Sieben ganze, vier oben", .rows([4, 3])),
        w("ganz7d", "Sieben ganze in drei Zeilen", .rows([2, 3, 2])), w("ganz7m", "Sieben ganze, eins in der Mitte", .columns([3, 1, 3])),
        w("ganz7l", "Sieben ganze, eins links", .columns([1, 3, 3])), w("ganz7r", "Sieben ganze, eins rechts", .columns([3, 3, 1])),
        t(empty, "Leere Seite", .margin, [])
    ]
    /// Kennung der Vorlage ohne Fotofeld.
    static let empty = "leer"
    static func find(_ id: String) -> BookTemplate? { all.first { $0.id == id } }
    /// Die Vorlage, die so viele Fotos ganz zeigt.
    static func whole(_ count: Int) -> BookTemplate { all.first { $0.style == .whole && $0.plan == nil && $0.count == count } ?? all[0] }

    /// Die Bildfelder auf der Seite. `aspects` ist Breite durch Höhe je Bild, leere Felder zählen als 3:2.
    /// Ortsnamen ändern daran nichts: Sie stehen im Abstand unter dem Foto, beim untersten im Seitenrand.
    /// Mit `height` werden die Felder zusammen nur so hoch, damit sie zur Seite daneben passen. Abstände und Mitte bleiben.
    func frames(_ format: BookFormat, aspects: [Double?], height: Double? = nil) -> [CGRect] {
        if let own { return own.frames(format, aspects: aspects) }
        let height = levels ? height.map { min($0, format.inner.height) } : nil
        if style == .whole {
            var room = format.inner
            if count == 1, cells[0].width < 1 { room = CGRect(x: room.midX - Self.smallSize.width/2, y: room.midY - Self.smallSize.height/2, width: Self.smallSize.width, height: Self.smallSize.height) }
            if let height { room = room.insetBy(dx: 0, dy: (room.height - height)/2) }
            let shapes = (0..<count).map { ($0 < aspects.count ? aspects[$0] : nil) ?? 1.5 }
            func groups(_ parts: [Int]) -> [[Double]] { var rest = shapes[...]; return parts.map { n in defer { rest = rest.dropFirst(n) }; return Array(rest.prefix(n)) } }
            switch plan {
            case .rows(let parts): return Self.rows(groups(parts), room) ?? Self.whole(shapes, in: format.inner, low: room)
            case .columns(let parts): return Self.columns(groups(parts), room) ?? Self.whole(shapes, in: format.inner, low: room)
            case nil: return Self.whole(shapes, in: count == 1 ? room : format.inner, low: room)
            }
        }
        var area = style == .bleed ? format.page : format.inner
        // Gleichmäßig kleiner, damit die Fotos denselben Ausschnitt behalten.
        if let height { let k = height/area.height; area = area.insetBy(dx: area.width*(1 - k)/2, dy: area.height*(1 - k)/2) }
        let half = (style == .bleed ? Self.bleedGap : Self.gap)/2
        return cells.map { cell in
            let left = area.minX + cell.minX*area.width + (cell.minX > 0.001 ? half : 0), right = area.minX + cell.maxX*area.width - (cell.maxX < 0.999 ? half : 0)
            let top = area.minY + cell.minY*area.height + (cell.minY > 0.001 ? half : 0), bottom = area.minY + cell.maxY*area.height - (cell.maxY < 0.999 ? half : 0)
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
    }

    /// Ob sich die Höhe an die Seite daneben anpassen darf. Randlose und eigene Layouts bleiben genau, wie sie sind, das kleine Foto in der Mitte auch.
    var levels: Bool { own == nil && (style == .margin || style == .whole && !(count == 1 && cells[0].width < 1)) }

    /// Sucht die Aufteilung in Zeilen oder Spalten, in der die unbeschnittenen Bilder am größten werden.
    /// Gezeichnet wird sie in `low`. So bleibt die Aufteilung gleich, auch wenn die Seite etwas niedriger wird.
    private static func whole(_ aspects: [Double], in area: CGRect, low: CGRect) -> [CGRect] {
        var best = [CGRect](), top = -1.0
        for cut in 0..<(1 << (aspects.count - 1)) {
            var groups = [[Double]]()
            for (i, a) in aspects.enumerated() {
                if i == 0 || cut & (1 << (i - 1)) != 0 { groups.append([a]) } else { groups[groups.count - 1].append(a) }
            }
            for arrange in [rows, columns] {
                guard let found = arrange(groups, area) else { continue }
                // Die Wurzel bevorzugt ausgeglichene Größen vor einem riesigen und lauter winzigen Bildern.
                let score = found.reduce(0) { $0 + ($1.width*$1.height).squareRoot() }
                if score > top + 0.001 { top = score; best = low == area ? found : arrange(groups, low) ?? found }
            }
        }
        return best
    }
    /// Alle Zeilen gleich breit, so breit wie möglich.
    private static func rows(_ groups: [[Double]], _ area: CGRect) -> [CGRect]? {
        let sums = groups.map { $0.reduce(0, +) }, gaps = groups.map { Double($0.count - 1)*gap }
        let fixed = Double(groups.count - 1)*gap
        let width = min(area.width, (area.height - fixed + zip(gaps, sums).reduce(0) { $0 + $1.0/$1.1 }) / sums.reduce(0) { $0 + 1/$1 })
        let heights = zip(gaps, sums).map { (width - $0)/$1 }
        guard heights.allSatisfy({ $0 > 0 }) else { return nil }
        var y = area.midY - (heights.reduce(0, +) + fixed)/2, result = [CGRect]()
        for (group, h) in zip(groups, heights) {
            var x = area.midX - width/2
            for a in group { result.append(CGRect(x: x, y: y, width: h*a, height: h)); x += h*a + gap }
            y += h + gap
        }
        return result
    }
    /// Alle Spalten gleich hoch, so hoch wie möglich.
    private static func columns(_ groups: [[Double]], _ area: CGRect) -> [CGRect]? {
        let sums = groups.map { $0.reduce(0) { $0 + 1/$1 } }, fixed = groups.map { Double($0.count - 1)*gap }
        let gaps = Double(groups.count - 1)*gap
        let height = min(area.height, (area.width - gaps + zip(fixed, sums).reduce(0) { $0 + $1.0/$1.1 }) / sums.reduce(0) { $0 + 1/$1 })
        let widths = zip(fixed, sums).map { (height - $0)/$1 }
        guard widths.allSatisfy({ $0 > 0 }) else { return nil }
        var x = area.midX - (widths.reduce(0, +) + gaps)/2, result = [CGRect]()
        for (group, w) in zip(groups, widths) {
            var y = area.midY - height/2
            for a in group { result.append(CGRect(x: x, y: y, width: w, height: w/a)); y += w/a + gap }
            x += w + gap
        }
        return result
    }
}

/// Ein Bild in einem Feld, mit Ausschnitt.
struct BookPhoto: Codable, Equatable, Sendable {
    /// Vollständiger Pfad, damit ein Buch Bilder aus mehreren Ordnern enthalten kann.
    var file: String
    static func url(_ file: String) -> URL { URL(fileURLWithPath: file, isDirectory: false) }
    /// Lage des Ausschnitts, 0 = links oder oben, 1 = rechts oder unten.
    var x = 0.5, y = 0.5
    var zoom = 1.0
    /// Breite durch Höhe des Ausschnitts, wenn er beim Tauschen gleich geblieben ist. nil heißt: Das Foto füllt sein Feld.
    var shape: Double?
    /// Bis zu diesem Unterschied gelten zwei Formen als gleich. Mittlere Felder sind wegen der Abstände etwas schmaler als äußere.
    static let alike = 0.08
    /// Anteil, der in einem Feld durch dessen Form wegfällt. So wenig wie `slight` fällt nicht auf.
    static func loss(_ image: Double, _ slot: CGRect) -> Double { let s = slot.width/slot.height; return 1 - min(s/image, image/s) }
    static let slight = 0.04
    /// Sichtbarer Teil des Bildes in Anteilen.
    func crop(image: Double, slot: Double) -> CGRect {
        let w = min(1, slot/image)/max(1, zoom), h = min(1, image/slot)/max(1, zoom)
        return CGRect(x: x*(1 - w), y: y*(1 - h), width: w, height: h)
    }
    static let fineZoom = 0.005
    /// Ein Klick auf Plus oder Minus ändert den Zoom um einen halben Prozentpunkt. Krumme Werte vom Schieberegler rasten dabei auf ganze Schritte ein.
    mutating func zoomFinely(_ steps: Double) { zoom = ((zoom/Self.fineZoom).rounded() + steps)*Self.fineZoom }
    mutating func tidy() { x = min(1, max(0, x)); y = min(1, max(0, y)); zoom = min(3, max(1, zoom)) }
    /// Zoomt so, dass die Stelle unter dem Mauszeiger stehen bleibt. `spot` liegt anteilig im Feld, `slot` ist dessen Form.
    mutating func zoom(by factor: Double, at spot: CGPoint, image: Double, slot: Double) {
        let old = crop(image: image, slot: slot), px = old.minX + spot.x*old.width, py = old.minY + spot.y*old.height
        zoom = min(3, max(1, zoom*factor))
        let new = crop(image: image, slot: slot)
        if new.width < 0.9999 { x = (px - spot.x*new.width)/(1 - new.width) }; if new.height < 0.9999 { y = (py - spot.y*new.height)/(1 - new.height) }
        tidy()
    }
    /// Schiebt das Foto in seinem Feld mit der Maus. `size` ist die Größe des Felds auf dem Bildschirm, `from` der Stand am Anfang.
    mutating func pull(from: BookPhoto, by way: CGSize, size: CGSize, image: Double) {
        let part = crop(image: image, slot: size.width/size.height)
        // Der verborgene Rest des Fotos bestimmt, wie weit eine Mausbewegung reicht.
        let restX = size.width/part.width - size.width, restY = size.height/part.height - size.height
        if restX > 0.5 { x = from.x - way.width/restX }; if restY > 0.5 { y = from.y - way.height/restY }
    }
}
struct BookSheet: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var template: String
    var photos: [BookPhoto?]
    /// Gesetzt, wenn die Seite eine Etappenkarte zeigt. Dann gibt es keine Fotofelder.
    var map: BookMap?
    /// Frei platzierte Texte; nil, wenn die Seite nie welche hatte.
    var texts: [BookText]?
    /// Gesetzt, wenn die Seite alle Etappen einer Tour auflistet. Ihre Vorlage ist dann die leere Seite.
    var list: StageList?
    /// Das selbst angelegte Layout dieser Seite.
    var own: PageLayout?
    /// Hintergrundfarbe; nil heißt wie im übrigen Buch.
    var paper: Int?
    /// Breite durch Höhe jedes Felds, wenn die Felder nach einem Tausch stehen geblieben sind. nil heißt: Sie richten sich nach den Fotos.
    var forms: [Double]?
    /// Ob gleiche Orte und Tage hier bei jedem Foto stehen; nil heißt wie im übrigen Buch.
    var repeats: Bool?
    /// Gesetzt, wenn das Foto dieser Seite über die Seite daneben weitergeht, siehe `BookSpan.swift`.
    var span: BookSpan?
    static func blank() -> BookSheet { BookSheet(template: BookTemplate.whole(1).id, photos: [nil]) }
    /// Mit Absicht leer. Solche Seiten räumt die App nicht weg und füllt sie nicht mit Fotos.
    var open: Bool { map == nil && template == BookTemplate.empty }
    /// Leere Felder. Ein Feld über zwei Seiten zählt nur links.
    var gaps: Int { span?.right == true ? 0 : photos.filter { $0 == nil }.count }
    /// Eine übrige Seite, die noch Fotos aufnehmen kann.
    var isBlank: Bool { map == nil && !open && !hasText && photos.allSatisfy { $0 == nil } }
    var layout: BookTemplate { own.map(BookTemplate.init(own:)) ?? BookTemplate.find(template) ?? BookTemplate.all[0] }
    /// Ob sich die Felder nach der Form der Fotos richten.
    var adapts: Bool { layout.style == .whole || own?.whole == true }
    /// Die Fotofelder. Ein Foto, das beim Tauschen seinen Ausschnitt behalten hat, liegt so groß wie möglich in der Mitte seines Felds.
    func slots(_ format: BookFormat, aspects: [Double?], height: Double? = nil) -> [CGRect] {
        if let span { return [span.frame(format)] }
        let shapes = photos.map { $0?.shape }, shown = aspects.enumerated().map { i, a in (i < shapes.count ? shapes[i] : nil) ?? a }
        let held = held
        return layout.frames(format, aspects: held ?? shown, height: height).enumerated().map { i, box in
            guard let s = held != nil ? (i < shown.count ? shown[i] : nil) : !adapts && i < shapes.count ? shapes[i] : nil, s > 0 else { return box }
            let w = min(box.width, box.height*s), h = w/s
            return CGRect(x: box.midX - w/2, y: box.midY - h/2, width: w, height: h)
        }
    }
    /// Oberkante und Unterkante aller Felder zusammen, nil ohne Fotos.
    func extent(_ format: BookFormat, aspects: [Double?]) -> (top: Double, bottom: Double)? {
        guard map == nil, photos.contains(where: { $0 != nil }) else { return nil }
        let shown = photos.indices.map { photos[$0]?.shape ?? (aspects.indices.contains($0) ? aspects[$0] : nil) }, boxes = layout.frames(format, aspects: held ?? shown)
        guard let top = boxes.map(\.minY).min(), let bottom = boxes.map(\.maxY).max() else { return nil }
        return (top, bottom)
    }
    /// Alle Fotos füllen ihr Feld wieder, und die Felder richten sich wieder nach den Fotos.
    mutating func fill() { forms = nil; for i in photos.indices { photos[i]?.shape = nil } }
    /// Nur wo sich die Felder gegenseitig verschieben können, müssen sie festgehalten werden. Ein einzelnes Foto darf die ganze Seite nutzen.
    private var movable: Bool { own == nil && layout.style == .whole && photos.count > 1 }
    var held: [Double]? { movable && forms?.count == photos.count ? forms : nil }
    private func natural(_ aspects: [Double?]) -> [Double] { photos.indices.map { i in photos[i]?.shape ?? (i < aspects.count ? aspects[i] : nil) ?? 1.5 } }
    /// Vor dem Tauschen: Die Felder bleiben, wie sie sind.
    mutating func hold(_ aspects: [Double?]) { if movable, held == nil { forms = natural(aspects) } }
    /// Nach dem Tauschen: Passen alle Fotos genau in ihre Felder, muss sich die Seite nichts merken.
    mutating func settle(_ aspects: [Double?]) { if held.map({ zip($0, natural(aspects)).allSatisfy { abs($0/$1 - 1) < 0.001 } }) ?? true { forms = nil } }
    /// Die Fotofelder und die Ortsnamen, die dabei stehen. `place` liefert den Ort eines Fotos.
    /// Das Land steht nur bei Fotos aus `countries`, denn in einem Reisebuch ist es fast immer dasselbe.
    /// Sind alle Fotos einer Seite am selben Ort, steht er nur einmal da, beim Foto unten rechts, außer mit `repeats`. Sind dort einzelne ausgeschaltet, steht er bei jedem übrigen.
    func placed(_ format: BookFormat, aspects: [Double?], height: Double? = nil, captions: Bool, own: [String: Bool]? = nil, countries: [String]?, repeats: Bool = false, place: (String) -> Place?) -> (frames: [CGRect], named: [Int: String]) {
        let used = photos.indices.filter { photos[$0] != nil }
        var texts = [Int: String]()
        if captions || own != nil { for i in used { if let file = photos[i]?.file, own?[file] ?? captions, let text = place(file)?.text(country: countries?.contains(file) ?? false), !text.isEmpty { texts[i] = text } } }
        let frames = slots(format, aspects: aspects, height: height)
        // Über zwei Seiten steht die Beschriftung nur einmal da, rechts unten.
        guard !texts.isEmpty, span?.right != false else { return (frames, [:]) }
        // Verglichen wird ohne Land. Ist es bei einem der Fotos eingeschaltet, steht es auch beim gemeinsamen Namen.
        let same = Set(used.map { photos[$0].flatMap { place($0.file) } })
        guard !repeats, used.count > 1, texts.count == used.count, same.count == 1, let text = texts.values.max(by: { $0.count < $1.count }) else { return (frames, texts) }
        return (frames, Self.last(used, frames).map { [$0: text] } ?? [:])
    }
    /// Das Feld unten rechts. Auf halbe Millimeter gerundet, damit Felder auf gleicher Höhe auch als gleich hoch gelten.
    static func last(_ used: [Int], _ frames: [CGRect]) -> Int? {
        used.filter { $0 < frames.count }.max { a, b in
            let x = (frames[a].maxY*2).rounded(), y = (frames[b].maxY*2).rounded()
            return x == y ? frames[a].maxX < frames[b].maxX : x < y
        }
    }
}
struct BookLayout: Codable, Equatable, Sendable {
    var version = 2
    var name = ""
    var created = Date()
    var format = BookFormat.all[0].id
    var captions = false
    /// Fotos, deren Ortsname anders als bei den übrigen ein- oder ausgeschaltet ist.
    var own: [String: Bool]?
    /// Ob irgendein Foto einen Ortsnamen zeigen soll.
    var labelled: Bool { captions || own?.values.contains(true) == true }
    func labels(_ file: String) -> Bool { own?[file] ?? captions }
    /// Eigene Bildunterschriften unter den Fotos, links neben dem Ortsnamen, ohne ihn rechts.
    var notes: [String: BookNote]?
    var noted: Bool { notes?.values.contains { $0.on && !$0.text.isEmpty } == true }
    /// Die Bildunterschrift eines Fotos, falls sie eingeschaltet ist.
    func note(_ file: String) -> String? { Self.note(file, notes) }
    static func note(_ file: String, _ notes: [String: BookNote]?) -> String? {
        guard let n = notes?[file], n.on else { return nil }
        let text = n.text.trimmingCharacters(in: .whitespacesAndNewlines); return text.isEmpty ? nil : text
    }
    /// Aufnahmedatum statt einer eigenen Bildunterschrift, bei allen Fotos und einzeln anders. Siehe `BookDates.swift`.
    var dated: Bool?, days: [String: Bool]?
    /// Gleiche Orte und Tage auf jeder Seite bei jedem Foto wiederholen.
    var repeats: Bool?
    /// Alle Bilder des Buchs in ihrer Reihenfolge, auch solche ohne Platz auf einer Seite.
    var album = [String]()
    var pages = [BookSheet]()
    var cover: BookCover?
    /// Fotos, bei denen zum Ort auch das Land steht.
    var countries: [String]?
    /// Schrift der Ortsnamen; nil heißt Grundschrift in 10 Punkt.
    var lettering: BookLettering?
    /// Schriftart und Farbe, die zuletzt für alle Texte gewählt wurden.
    var basis: BookBasis?
    /// Schrift und Farben der Karten; nil sind die Voreinstellungen.
    var signs: MapLettering?
    /// Hintergrundfarbe aller Seiten ohne eigene; nil heißt weiß.
    var paper: Int?
    /// Gewünschte Seitenzahl für den Vorschlag; nil richtet sich nach der Anzahl der Fotos.
    var wanted: Int?
    /// Hängt Bilder an, die noch fehlen, und liefert deren Anzahl.
    mutating func add(_ photos: [String]) -> Int {
        var known = Set(album); let fresh = photos.filter { known.insert($0).inserted }
        album += fresh; return fresh.count
    }
    var used: Set<String> { Set(pages.flatMap { $0.photos.compactMap { $0?.file } }) }
    /// Fotos, die schon einen Platz haben, innen oder sichtbar auf dem Cover. Ein Foto kann auch mehrere haben.
    var placed: Set<String> { used.union(front) }
    var front: Set<String> { Set((cover?.photos.indices).map(Array.init)?.compactMap { cover?.shown($0)?.file } ?? []) }
    /// Nimmt ein Foto von seiner Seite. Die übrigen Fotos rücken zusammen, damit kein leeres Feld bleibt.
    mutating func takeOut(_ page: UUID, _ slot: Int) {
        guard let i = pages.firstIndex(where: { $0.id == page }), pages[i].photos.indices.contains(slot) else { return }
        pages[i].photos[slot] = nil
        // Ein eigenes Layout behält sein leeres Feld.
        if pages[i].own != nil { return }
        let rest = pages[i].photos.compactMap { $0 }
        if !rest.isEmpty { pages[i].photos = rest; pages[i].forms = nil; pages[i].template = BookTemplate.whole(rest.count).id }
    }
    /// Alle Fotos, die gedruckt werden, auch die auf dem Cover.
    var printed: Set<String> { used.union(cover?.files ?? []) }
    /// Ein Foto auf einer Seite oder, mit `BookCover.id`, auf dem Cover.
    subscript(page: UUID, slot: Int) -> BookPhoto? {
        get {
            let photos = page == BookCover.id ? cover?.photos : pages.first { $0.id == page }?.photos
            return photos.flatMap { $0.indices.contains(slot) ? $0[slot] : nil }
        }
        set {
            if page == BookCover.id { if cover?.photos.indices.contains(slot) == true { cover?.photos[slot] = newValue } }
            else if let i = pages.firstIndex(where: { $0.id == page }), pages[i].photos.indices.contains(slot) { pages[i].photos[slot] = newValue }
        }
    }
    /// Bis zu diesem Anteil der Höhe werden zwei Seiten nebeneinander gleich hoch. Bei einer vollen Seite ist das je 1 cm oben und unten.
    static let near = 1.0/9
    /// Die Seite, die im aufgeschlagenen Buch daneben liegt. Seite 1 liegt allein rechts.
    func beside(_ page: UUID) -> BookSheet? {
        guard let i = pages.firstIndex(where: { $0.id == page }), i > 0 else { return nil }
        let k = i % 2 == 1 ? i + 1 : i - 1; return pages.indices.contains(k) ? pages[k] : nil
    }
    /// Höhe, auf die eine Seite kleiner wird, damit sie mit der Seite daneben oben und unten übereinstimmt. nil heißt: Sie bleibt, wie sie ist.
    func level(_ sheet: BookSheet, _ format: BookFormat, aspect: (String) -> Double?) -> Double? {
        guard sheet.layout.levels, let other = beside(sheet.id) else { return nil }
        func extent(_ s: BookSheet) -> (top: Double, bottom: Double)? { s.extent(format, aspects: s.photos.map { $0.flatMap { aspect($0.file) } }) }
        guard let mine = extent(sheet), let its = extent(other) else { return nil }
        let high = mine.bottom - mine.top, low = its.bottom - its.top
        // Felder eines eigenen Layouts können außerhalb der Mitte liegen. Dann würde gleiche Höhe nichts angleichen.
        guard high - low > 0.01, high - low <= high*Self.near, abs((its.top + its.bottom)/2 - format.inner.midY) < 0.5 else { return nil }
        return low
    }
    func slots(_ page: UUID) -> Int { page == BookCover.id ? cover?.photos.count ?? 0 : pages.first { $0.id == page }?.photos.count ?? 0 }
    func has(_ page: UUID) -> Bool { page == BookCover.id ? cover != nil : pages.contains { $0.id == page } }
    /// Setzt neue Fotoseiten ein und lässt vorhandene Karten- und Textseiten an ihrem Platz.
    static func keepMaps(_ old: [BookSheet], in fresh: [BookSheet]) -> [BookSheet] {
        var result = fresh
        for (i, page) in old.enumerated() where page.fixed { result.insert(page, at: min(i, result.count)) }
        return result
    }
    /// Noch keine Fotoseite, höchstens Karten und reine Textseiten.
    var bare: Bool { pages.allSatisfy(\.fixed) }
    /// Anzahl der Kartenseiten. Sie zählen zur Seitenzahl, nehmen aber keine Fotos auf.
    var cards: Int { pages.filter { $0.map != nil }.count }
    /// Karten und reine Textseiten zusammen.
    var kept: Int { pages.filter(\.fixed).count }
    var empty: Int { pages.filter { !$0.solo }.reduce(0) { $0 + $1.gaps } }

    /// Neue Seiten für übrige Fotos hinter `have` vorhandenen. Danach hat das Buch eine Seitenzahl, die sich drucken lässt.
    static func extra(_ files: [(String, Double)], after have: Int, format: BookFormat) -> [BookSheet] {
        let plain = suggest(files, format: format)
        guard !plain.isEmpty else { return [] }
        let over = (have + plain.count) % format.step, left = format.pages.upperBound - have
        var count = plain.count + (over == 0 ? 0 : format.step - over)
        // Reichen die Fotos dafür nicht, rücken sie zusammen, statt eine leere Seite zu lassen.
        if count > files.count, plain.count > over { count = plain.count - over }
        // Lieber mehr Fotos auf eine Seite als mehr Seiten, als das Format erlaubt.
        if count > left, left*most >= files.count { count = left }
        return count == plain.count ? plain : suggest(files, format: format, count: count)
    }
    /// Verteilt Bilder der Reihe nach auf Seiten. Die Felder richten sich nach den Fotos, damit nichts abgeschnitten wird.
    /// `count` legt die Seitenzahl fest. Dann bleiben bei zu vielen Fotos welche übrig, bei zu wenigen sind die letzten Seiten leer.
    static func suggest(_ files: [(String, Double)], format: BookFormat, count: Int? = nil) -> [BookSheet] {
        let rhythm = count.map { amounts(files.count, pages: $0) } ?? rhythm
        let files = count.map { Array(files.prefix($0*most)) } ?? files
        var next = 0, pages = [BookSheet]()
        while next < files.count {
            let group = Array(files[next..<min(files.count, next + rhythm[pages.count % rhythm.count])])
            // Felder nach Maß, damit nichts abgeschnitten wird. Randlos nur, wenn ein einzelnes Foto fast genau auf die Seite passt.
            let full = BookTemplate.all[0], fits = group.count == 1 && BookPhoto.loss(group[0].1, full.frames(format, aspects: [])[0]) <= BookPhoto.slight
            let best = fits ? full : BookTemplate.whole(group.count)
            pages.append(BookSheet(template: best.id, photos: group.map { BookPhoto(file: $0.0) }))
            next += group.count
        }
        if let count { while pages.count < count { pages.append(.blank()) } }
        return pages
    }
    /// So viele Fotos legt der Vorschlag höchstens auf eine Seite. Vorlagen für mehr Fotos wählst du selbst.
    static let most = 4
    static let rhythm = [1, 2, 3, 1, 4, 2]
    /// Wie viele Fotos auf welche Seite kommen: abwechslungsreich, aber über das Buch gleichmäßig verteilt.
    static func amounts(_ photos: Int, pages: Int) -> [Int] {
        guard photos > 0, pages > 0 else { return [1] }
        if photos <= pages { return Array(repeating: 1, count: photos) }
        var result = (0..<pages).map { rhythm[$0 % rhythm.count] }
        let goal = min(photos, pages*most)
        while true {
            let rest = goal - result.reduce(0, +)
            if rest == 0 { return result }
            let open = result.indices.filter { rest > 0 ? result[$0] < most : result[$0] > 1 }, n = min(abs(rest), open.count)
            for i in 0..<n { result[open[i*open.count/n]] += rest > 0 ? 1 : -1 }
        }
    }
}

extension BookLayout {
    /// Ältere Buchdateien kennen Name, Datum und Bilderliste noch nicht.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format); captions = try c.decode(Bool.self, forKey: .captions); pages = try c.decode([BookSheet].self, forKey: .pages)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""; created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        album = try c.decodeIfPresent([String].self, forKey: .album) ?? []
        cover = try c.decodeIfPresent(BookCover.self, forKey: .cover)
        wanted = try c.decodeIfPresent(Int.self, forKey: .wanted)
        countries = try c.decodeIfPresent([String].self, forKey: .countries); own = try c.decodeIfPresent([String: Bool].self, forKey: .own); notes = try c.decodeIfPresent([String: BookNote].self, forKey: .notes)
        lettering = try c.decodeIfPresent(BookLettering.self, forKey: .lettering); signs = try c.decodeIfPresent(MapLettering.self, forKey: .signs); paper = try c.decodeIfPresent(Int.self, forKey: .paper)
        basis = try c.decodeIfPresent(BookBasis.self, forKey: .basis)
        dated = try c.decodeIfPresent(Bool.self, forKey: .dated); days = try c.decodeIfPresent([String: Bool].self, forKey: .days); repeats = try c.decodeIfPresent(Bool.self, forKey: .repeats)
    }
}

/// Größe des fertig bearbeiteten Bildes in Bildpunkten.
func photoSize(_ url: URL, _ edit: PhotoEdit) -> CGSize? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = info[kCGImagePropertyPixelWidth] as? Double, let h = info[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 else { return nil }
    if edit.isNeutral { return (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h) }
    guard let small = preview(url, pixels: 800), let result = Darkroom.render(small, edit) else { return nil }
    let k = max(w, h)/Double(max(small.width, small.height))
    return CGSize(width: Double(result.width)*k, height: Double(result.height)*k)
}

/// Zeichnet und sichert die Seiten in Druckauflösung.
enum BookPrint {
    static let dpi = 300.0
    /// Darunter sieht man im Druck einzelne Bildpunkte.
    static let least = 150.0
    static func resolution(_ size: CGSize, _ photo: BookPhoto, _ slot: CGRect) -> Double {
        let crop = photo.crop(image: size.width/size.height, slot: slot.width/slot.height)
        return size.width*crop.width/(slot.width/25.4)
    }
    /// Rechte untere Ecke für den Ort in randlosen Bildern, innerhalb der Schnittkante.
    static func corner(_ slot: CGRect, _ format: BookFormat) -> CGPoint {
        let visible = slot.intersection(format.trim); return CGPoint(x: visible.maxX - 5, y: visible.maxY - 5)
    }

    private static func missing(_ file: String) -> Error { ReviewError("„\(BookPhoto.url(file).lastPathComponent)“ konnte nicht gelesen werden, deshalb wurden keine Buchseiten erstellt. Lege die Datei wieder an ihren alten Platz oder tausche das Foto im Fotobuch aus. Ihr Platz war: \(BookPhoto.url(file).deletingLastPathComponent().path)") }
    private static func canvas(_ width: Double, _ height: Double, _ color: CGColor, dpi: Double = dpi) throws -> CGContext {
        let k = dpi/25.4, w = Int((width*k).rounded()), h = Int((height*k).rounded())
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ReviewError("Für die Buchseiten reicht der Arbeitsspeicher nicht.") }
        c.setFillColor(color); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        return c
    }
    /// Zeichnet ein Foto in sein Feld und liefert dessen Lage in Bildpunkten.
    private static func draw(_ photo: BookPhoto, _ url: URL, _ size: CGSize, in slot: CGRect, on c: CGContext, height h: Int, edit: PhotoEdit, dpi: Double = dpi) throws -> CGRect {
        let k = dpi/25.4
        let box = CGRect(x: slot.minX*k, y: Double(h) - slot.maxY*k, width: slot.width*k, height: slot.height*k)
        let crop = photo.crop(image: size.width/size.height, slot: slot.width/slot.height)
        let full = CGSize(width: box.width/crop.width, height: box.height/crop.height)
        // Bearbeitete Bilder in voller Größe rechnen, weil ein Zuschnitt nur einen Teil übrig lässt.
        guard let image = preview(url, pixels: edit.isNeutral ? Int(max(full.width, full.height).rounded(.up)) : 20000).flatMap({ Darkroom.render($0, edit) }) else { throw missing(photo.file) }
        c.saveGState(); c.clip(to: box)
        c.draw(image, in: CGRect(x: box.minX - crop.minX*full.width, y: box.maxY + crop.minY*full.height - full.height, width: full.width, height: full.height))
        c.restoreGState()
        return box
    }
    /// Rückseite, Buchrücken und Vorderseite in einem Bild.
    static func render(_ cover: BookCover, _ shape: CoverShape, edits: [URL: PhotoEdit], dpi: Double = dpi) throws -> CGImage {
        let c = try canvas(shape.whole.width, shape.whole.height, cover.cgColor, dpi: dpi)
        for (i, slot) in cover.frames(shape).sorted(by: { $0.key < $1.key }) {
            guard let photo = cover.shown(i) else { continue }
            try autoreleasepool {
                let url = BookPhoto.url(photo.file), edit = edits[url] ?? PhotoEdit()
                guard let size = photoSize(url, edit) else { throw missing(photo.file) }
                _ = try draw(photo, url, size, in: slot, on: c, height: c.height, edit: edit, dpi: dpi)
            }
        }
        c.scaleBy(x: dpi/25.4, y: dpi/25.4); cover.drawText(c, shape)
        guard let result = c.makeImage() else { throw ReviewError("Das Cover konnte nicht erstellt werden.") }
        return result
    }
    /// Fotobuch-Programme sortieren gern nach Aufnahmezeit. Aufsteigende Zeiten halten die Seiten in der richtigen Reihenfolge.
    private static func save(_ image: CGImage, _ file: URL, _ time: String) throws {
        let info: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95, kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
                                     kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: time, kCGImagePropertyExifDateTimeDigitized: time],
                                     kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFDateTime: time]]
        guard let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw ReviewError("Eine Buchseite konnte nicht gespeichert werden.") }
        CGImageDestinationAddImage(output, image, info as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw ReviewError("Eine Buchseite konnte nicht gespeichert werden. Ist genug Speicherplatz frei?") }
    }

    static func render(_ page: BookSheet, format: BookFormat, height: Double? = nil, captions: Bool, own: [String: Bool]? = nil, countries: [String]? = nil, lettering: BookLettering = BookLettering(), edits: [URL: PhotoEdit], labels: [URL: Place], map: PreparedMap? = nil, table: StageTable? = nil, paper: Int = BookPaper.white, notes: [String: BookNote]? = nil, repeats: Bool = false, lefts: (([CGRect]) -> [Int: String])? = nil) throws -> CGImage {
        if page.map != nil {
            guard let image = map?.map.image(map!.data, width: Int((format.width*dpi/25.4).rounded())) else { throw ReviewError("Eine Karte konnte nicht gezeichnet werden.") }
            guard page.hasText else { return image }
            let c = try canvas(format.width, format.height, CGColor(gray: 1, alpha: 1))
            c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height)); page.drawTexts(c, format)
            guard let result = c.makeImage() else { throw ReviewError("Eine Buchseite konnte nicht erstellt werden.") }
            return result
        }
        let photos = page.photos.map { p in p.map { ($0, BookPhoto.url($0.file)) } }
        let sizes = try photos.map { p -> CGSize? in
            guard let (photo, url) = p else { return nil }
            guard let size = photoSize(url, edits[url] ?? PhotoEdit()) else { throw missing(photo.file) }
            return size
        }
        let k = dpi/25.4, c = try canvas(format.width, format.height, BookText.color(paper)), h = c.height
        let (slots, named) = page.placed(format, aspects: sizes.map { $0.map { $0.width/$0.height } }, height: height, captions: captions, own: own, countries: countries, repeats: repeats) { labels[BookPhoto.url($0)] }
        let left = lefts?(slots)
        for (i, (slot, (entry, size))) in zip(slots, zip(photos, sizes)).enumerated() {
            guard let (photo, url) = entry, let size else { continue }
            try autoreleasepool {
                try Task.checkCancellation()
                _ = try draw(photo, url, size, in: slot, on: c, height: h, edit: edits[url] ?? PhotoEdit())
                let text = named[i], note = left.map { $0[i] } ?? BookLayout.note(photo.file, notes)
                guard text != nil || note != nil else { return }
                c.saveGState(); c.scaleBy(x: k, y: k)
                lettering.draw(c, text, slot, inside: page.inside(i, slots, format), format, height: Double(h)/k, dark: BookPaper.dark(paper), note: note)
                c.restoreGState()
            }
        }
        if page.list != nil {
            guard let table else { throw ReviewError("Die Tour zu einer Etappenliste gibt es nicht mehr, deshalb wurden keine Buchseiten erstellt. Wähle im Reiter „Layout“ eine andere Tour oder ein anderes Layout.") }
            c.saveGState(); c.scaleBy(x: k, y: k); c.translateBy(x: 0, y: Double(h)/k - format.height); table.draw(c); c.restoreGState()
        }
        page.drawTexts(c, format)
        guard let result = c.makeImage() else { throw ReviewError("Eine Buchseite konnte nicht erstellt werden.") }
        return result
    }

    /// Zeichnet die Seiten eines Buchs mit allem, was dazugehört. Größe und Datum jedes Fotos werden nur einmal gelesen.
    static func renderer(_ book: BookLayout, _ format: BookFormat, edits: [URL: PhotoEdit], labels: [URL: Place], maps: [UUID: PreparedMap], tables: [UUID: StageTable]) -> (BookSheet) throws -> CGImage {
        var known = [String: Double?]()
        func aspect(_ file: String) -> Double? {
            if let old = known[file] { return old }
            let url = BookPhoto.url(file), new = autoreleasepool { photoSize(url, edits[url] ?? PhotoEdit()).map { Double($0.width/$0.height) } }
            known[file] = .some(new); return new
        }
        var taken = [String: Date?]()
        func date(_ file: String) -> Date? {
            if let old = taken[file] { return old }
            let new = autoreleasepool { captureDate(BookPhoto.url(file)) }; taken[file] = .some(new); return new
        }
        return { page in
            return try render(page, format: format, height: book.level(page, format, aspect: aspect), captions: book.captions, own: book.own, countries: book.countries, lettering: book.lettering ?? BookLettering(), edits: edits, labels: labels, map: maps[page.id], table: tables[page.id], paper: book.paper(page), notes: book.notes, repeats: book.repeats(page)) { book.lefts(page, $0, date: date) }
        }
    }

    static func write(_ book: BookLayout, to target: URL, edits: [URL: PhotoEdit], labels: [URL: Place], maps: [UUID: PreparedMap] = [:], tables: [UUID: StageTable] = [:], only: ExportPages? = nil, start: Date = Date(), progress: (Int) -> Void = { _ in }) throws {
        guard let format = BookFormat.find(book.format) else { throw ReviewError("Dieses Buchformat kennt die App nicht.") }
        let fm = FileManager.default
        let stage = target.deletingLastPathComponent().appendingPathComponent(".bildauswahl-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX"); dates.dateFormat = "yyyy:MM:dd HH:mm:ss"
        // Auch einzelne Seiten behalten ihre Nummer im Buch.
        let wanted = only ?? ExportPages(book)
        var count = 0
        let draw = renderer(book, format, edits: edits, labels: labels, maps: maps, tables: tables)
        for (i, page) in book.pages.enumerated() where wanted.pages.contains(i) {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try draw(page)
                let file = stage.appendingPathComponent(String(format: "Seite %03d.jpg", i + 1))
                try save(image, file, dates.string(from: start.addingTimeInterval(Double(i)*60)))
            }
            count += 1; progress(count)
        }
        try Task.checkCancellation()
        if wanted.cover, let cover = book.cover, let shape = CoverShape(format, pages: book.pages.count) {
            try autoreleasepool { try save(render(cover, shape, edits: edits), stage.appendingPathComponent("Cover.jpg"), dates.string(from: start.addingTimeInterval(Double(book.pages.count)*60))) }
            progress(count + 1)
            try Task.checkCancellation()
        }
        try fm.moveItem(at: stage, to: target)
    }
}
