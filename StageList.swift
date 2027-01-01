import AppKit
import CoreText
import SwiftUI

// Etappenliste: eine Buchseite mit allen Etappen einer Tour als Tabelle. Maße in Millimetern, Ursprung oben links, die Schrift in Punkt.

/// Einstellungen der Liste auf einer Seite. Die Angaben selbst stehen in der Tour und sind deshalb immer aktuell.
struct StageList: Codable, Equatable, Sendable {
    /// Was sich ausblenden lässt. Nummer und Strecke stehen immer da.
    enum Part: String, Codable, CaseIterable, Sendable {
        case title, date, km, up, down, time
        var name: String {
            switch self {
            case .title: "Name der Tour"
            case .date: "Datum"
            case .km: "Kilometer"
            case .up: "Höhenmeter hoch"
            case .down: "Höhenmeter runter"
            case .time: "Fahrzeit"
            }
        }
    }
    static let sizes: [Double] = [7, 8, 9, 10, 11, 12, 13, 14, 16]
    var tour: UUID
    var face = BookCover.Face.modern
    /// Eine Schriftfamilie dieses Macs. Fehlt sie, gilt `face`.
    var family: String?
    var points = 11.0
    /// Schriftfarbe wie 0x262626, nil ist automatisch. Nummern haben die Farbe der Route, Linien bleiben grau.
    var ink: Int?
    var hidden = [Part]()
    func shows(_ part: Part) -> Bool { !hidden.contains(part) }
}

/// Die fertige Tabelle. Bearbeiten, Vorschau und Druck benutzen dieselbe Zeichnung.
struct StageTable: Equatable, Sendable {
    let list: StageList, name: String, stages: [Stage], format: BookFormat
    /// Helle Schrift für einen dunklen Hintergrund.
    let dark: Bool
    /// Farbe der Nummern, dieselbe wie die Route auf den Karten.
    var route: Int?
    private var tint: NSColor { list.ink.flatMap { NSColor(cgColor: BookText.color($0)) } ?? (dark ? .white : Self.ink) }
    /// Spaltenüberschriften sind etwas zurückhaltender.
    private var soft: NSColor { list.ink == nil ? dark ? NSColor(white: 0.75, alpha: 1) : Self.gray : tint.withAlphaComponent(0.75) }
    static let least = 6.0
    private static let mm = BookCover.mm, gap = 6.0
    private static let ink = NSColor(srgbRed: 0.15, green: 0.15, blue: 0.15, alpha: 1), gray = NSColor(white: 0.45, alpha: 1)

    init?(_ list: StageList, _ tour: Tour?, _ format: BookFormat, dark: Bool = false, route: Int? = nil) {
        guard let tour, !tour.stages.isEmpty else { return nil }
        self.list = list; name = tour.name; stages = tour.stages; self.format = format; self.dark = dark; self.route = route
    }

    private struct Column { let title: String, cells: [String], total: String, right: Bool, wide: Bool }
    private static func km(_ m: Double) -> String { (m/1000).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE"))) }
    private static func high(_ m: Double?) -> String { m.map { StageFacts.whole($0) + "\u{00A0}m" } ?? "–" }
    private static func time(_ f: StageFacts) -> String { f.time?.replacingOccurrences(of: " ", with: "\u{00A0}") ?? "–" }
    private var columns: [Column] {
        func sum(_ value: (StageFacts) -> Double?) -> Double? { let v = stages.compactMap { value($0.facts) }; return v.count == stages.count ? v.reduce(0, +) : nil }
        let all = StageFacts(meters: stages.map(\.facts.meters).reduce(0, +), up: sum(\.up), down: sum(\.down), seconds: sum(\.seconds))
        var result = [Column]()
        if list.shows(.date), stages.contains(where: { $0.date != nil }) {
            result.append(Column(title: "Datum", cells: stages.map { StageMap.span($0.date, nil) ?? "–" }, total: "", right: true, wide: false))
        }
        result.append(Column(title: "Strecke", cells: stages.map(\.title), total: "", right: false, wide: true))
        if list.shows(.km) { result.append(Column(title: "km", cells: stages.map { Self.km($0.facts.meters) }, total: Self.km(all.meters), right: true, wide: false)) }
        if list.shows(.up) { result.append(Column(title: "Hoch", cells: stages.map { Self.high($0.facts.up) }, total: Self.high(all.up), right: true, wide: false)) }
        if list.shows(.down) { result.append(Column(title: "Runter", cells: stages.map { Self.high($0.facts.down) }, total: Self.high(all.down), right: true, wide: false)) }
        if list.shows(.time) { result.append(Column(title: "Fahrzeit", cells: stages.map { Self.time($0.facts) }, total: Self.time(all), right: true, wide: false)) }
        return result
    }

    // MARK: Maße
    private func font(_ size: Double, _ weight: NSFont.Weight = .regular) -> NSFont {
        let base = BookCover.font(list.family, list.face, size, weight)
        // Gleich breite Ziffern, damit die Zahlen genau untereinander stehen.
        let digits = base.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]]])
        return NSFont(descriptor: digits, size: size) ?? base
    }
    private static func line(_ text: String, _ font: NSFont, _ color: NSColor = ink) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])) }
    private static func wide(_ line: CTLine) -> Double { CTLineGetTypographicBounds(line, nil, nil, nil)*mm }
    /// Höchstens zwei Zeilen; `whole` ist falsch, wenn dafür gekürzt werden musste.
    private static func wrap(_ text: String, _ font: NSFont, _ room: Double, _ color: NSColor) -> (lines: [CTLine], whole: Bool) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]), setter = CTTypesetterCreateWithAttributedString(string), first = CTTypesetterSuggestLineBreak(setter, 0, room/mm)
        if first >= string.length { return ([CTTypesetterCreateLine(setter, CFRange(location: 0, length: string.length))], true) }
        let rest = CTTypesetterCreateLine(setter, CFRange(location: first, length: string.length - first)), fits = wide(rest) <= room
        let dots = line("…", font, color)
        return ([CTTypesetterCreateLine(setter, CFRange(location: 0, length: first)), fits ? rest : CTLineCreateTruncatedLine(rest, room/mm, .end, dots) ?? rest], fits)
    }
    private struct Plan { var size: Double, columns: [Column], left: [Double], widths: [Double], routes: [[CTLine]], row: Double, head: Double, title: Double, whole: Bool }
    private func plan(_ size: Double, _ columns: [Column]) -> Plan {
        let area = format.inner, plain = font(size), bold = font(size, .semibold), small = font(size*0.8, .medium), step = size*Self.mm*1.22
        var widths = columns.map { c in c.wide ? 0 : ([Self.wide(Self.line(c.title, small)), Self.wide(Self.line(c.total, bold))] + c.cells.map { Self.wide(Self.line($0, plain)) }).max()! }
        let badge = badge(size), first = area.minX + badge.width + 4
        let route = columns.firstIndex(where: \.wide)!, room = area.maxX - first - widths.reduce(0, +) - Self.gap*Double(columns.count - 1)
        widths[route] = max(20, room)
        let routes = columns[route].cells.map { Self.wrap($0, plain, widths[route], tint) }
        var left = [Double](), x = first
        for w in widths { left.append(x); x += w + Self.gap }
        let title = list.shows(.title) && !name.isEmpty ? size*1.9*Self.mm*1.9 : 0, head = step + 2.2
        let need = Double(routes.map(\.lines.count).max() ?? 1)*step + 1.8, free = (area.height - title - head)/Double(stages.count + 1)
        return Plan(size: size, columns: columns, left: left, widths: widths, routes: routes.map(\.lines), row: min(max(need, free), max(need, badge.height + 1) + 2.5), head: head, title: title,
                    whole: room >= 20 && routes.allSatisfy(\.whole) && free >= max(need, badge.height + 0.6))
    }
    private func badge(_ size: Double) -> CGSize {
        let f = font(size*0.85, .bold), most = stages.map { Self.wide(Self.line("\($0.number)", f)) }.max() ?? 0, tall = size*Self.mm*1.35
        return CGSize(width: max(tall, most + tall*0.55), height: tall)
    }
    /// Die gewünschte Größe oder die größte kleinere, bei der alles auf die Seite passt.
    private var best: Plan {
        let columns = columns; var size = list.points, now = plan(size, columns)
        while !now.whole, size - 0.5 >= Self.least { size -= 0.5; now = plan(size, columns) }
        return now
    }
    var size: Double { best.size }
    var fits: Bool { best.whole }

    // MARK: Zeichnen
    /// `c` rechnet in Millimetern mit Ursprung unten links, so hoch wie die Seite samt Beschnitt.
    func draw(_ c: CGContext) {
        let p = best, area = format.inner, plain = font(p.size), bold = font(p.size, .semibold), small = font(p.size*0.8, .medium), step = p.size*Self.mm*1.22
        let tall = p.title + p.head + p.row*Double(stages.count + 1)
        var y = area.minY + max(0, (area.height - tall)/2)
        c.saveGState(); defer { c.restoreGState() }
        c.textMatrix = .identity
        func put(_ line: CTLine, _ x: Double, _ base: Double) {
            c.saveGState(); c.translateBy(x: x, y: format.height - base); c.scaleBy(x: Self.mm, y: Self.mm); c.textPosition = .zero; CTLineDraw(line, c); c.restoreGState()
        }
        func rule(_ y: Double, _ width: Double, _ gray: Double) {
            c.setStrokeColor(CGColor(gray: dark ? 1 - gray*0.7 : gray, alpha: 1)); c.setLineWidth(width); c.move(to: CGPoint(x: area.minX, y: format.height - y)); c.addLine(to: CGPoint(x: area.maxX, y: format.height - y)); c.strokePath()
        }
        /// Grundlinie, bei der Ziffern und Großbuchstaben mittig in der Zeile stehen.
        func base(_ top: Double, _ height: Double, _ font: NSFont) -> Double { top + height/2 + Double(font.capHeight)*Self.mm/2 }
        func cell(_ i: Int, _ text: String, _ font: NSFont, _ color: NSColor, _ base: Double) {
            let line = Self.line(text, font, color); put(line, p.columns[i].right ? p.left[i] + p.widths[i] - Self.wide(line) : p.left[i], base)
        }
        if p.title > 0 {
            let f = font(p.size*1.9, .bold), dots = Self.line("…", f, tint), line = Self.line(name, f, tint)
            let shown = CTLineCreateTruncatedLine(line, area.width/Self.mm, .end, dots) ?? line
            // Punkte auf Ä, Ö und Ü stehen über den Großbuchstaben. Auch sie bleiben aus dem weißen Rand.
            let top = CTLineGetBoundsWithOptions(shown, .useGlyphPathBounds).maxY*Self.mm
            put(shown, area.minX, max(y + Double(f.capHeight)*Self.mm, area.minY + top)); y += p.title
        }
        for i in p.columns.indices { cell(i, p.columns[i].title, small, soft, y + p.head - 2.2) }
        y += p.head; rule(y, 0.35, 0.3)
        let round = badge(p.size), number = font(p.size*0.85, .bold)
        for (n, stage) in stages.enumerated() {
            // Wie auf der Übersichtskarte: einstellige Nummern rund, längere etwas breiter.
            let text = Self.line("\(stage.number)", number, MapLettering.onAccent(route)), wide = max(round.height, Self.wide(text) + round.height*0.55)
            let box = CGRect(x: area.minX + (round.width - wide)/2, y: format.height - (y + p.row/2 + round.height/2), width: wide, height: round.height)
            c.setFillColor(MapLettering.accent(route).cgColor); c.addPath(CGPath(roundedRect: box, cornerWidth: round.height/2, cornerHeight: round.height/2, transform: nil)); c.fillPath()
            put(text, box.midX - Self.wide(text)/2, base(y, p.row, number))
            for (i, column) in p.columns.enumerated() {
                if column.wide { let lines = p.routes[n]; for (k, line) in lines.enumerated() { put(line, p.left[i], base(y, p.row, plain) + (Double(k) - Double(lines.count - 1)/2)*step) } }
                else { cell(i, column.cells[n], plain, tint, base(y, p.row, plain)) }
            }
            y += p.row; if n < stages.count - 1 { rule(y, 0.12, 0.8) }
        }
        rule(y, 0.35, 0.3)
        // Die Summe, nur unter den Zahlen.
        for (i, column) in p.columns.enumerated() { cell(i, column.total, bold, tint, base(y, p.row, bold)) }
    }
}

extension TourShelf {
    func table(_ sheet: BookSheet, _ format: BookFormat, dark: Bool = false, route: Int? = nil) -> StageTable? { sheet.list.flatMap { StageTable($0, self[$0.tour], format, dark: dark, route: route) } }
    /// Alle Etappenlisten eines Buchs, bereit zum Drucken.
    func tables(_ book: BookLayout) -> [UUID: StageTable] {
        guard let format = BookFormat.find(book.format) else { return [:] }
        return Dictionary(uniqueKeysWithValues: book.pages.compactMap { p in table(p, format, dark: BookPaper.dark(book.paper(p)), route: book.signs?.route).map { (p.id, $0) } })
    }
}

extension BookDesign {
    /// Die Tour für eine neue Liste: die der Karte auf der Nachbarseite, sonst die erste im Buch, sonst die neueste.
    func tourForList(_ page: UUID) -> Tour? {
        func tour(_ sheet: BookSheet?) -> Tour? { sheet?.map.flatMap { tours.tour(of: $0.stage) } }
        let beside = spreads.first { $0.contains { $0?.id == page } }?.compactMap { tour($0) }.first
        return beside ?? book.pages.lazy.compactMap { tour($0) }.first ?? tours.tours.last { !$0.stages.isEmpty }
    }
    func addList() {
        guard let page, page != BookCover.id, current?.map == nil, let empty = BookTemplate.find(BookTemplate.empty), let tour = tourForList(page) else { return }
        // Hat das Buch schon eine Liste, sieht die neue genauso aus.
        var list = book.pages.lazy.compactMap(\.list).first ?? { var l = StageList(tour: tour.id); book.basis?.font(&l); l.ink = book.basis?.ink; return l }(); list.tour = tour.id
        edit(page) { $0 = Self.trial($0, empty); $0.list = list }
    }
    /// Zurück zu eigenen Fotos und Texten. Die Seite ist dann leer, bis ein Layout gewählt ist. Texte bleiben.
    func dropList() { if let page, current?.list != nil { edit(page) { $0.list = nil } } }
    func setList(_ page: UUID, _ same: String? = nil, _ body: (inout StageList) -> Void) { edit(page, same.map { "list-" + $0 + page.uuidString }) { if $0.list != nil { body(&$0.list!) } } }
}

// MARK: Ansicht

struct StageListView: View {
    let sheet: BookSheet, format: BookFormat, scale: Double
    @ObservedObject var tours: TourShelf
    var dark = false
    var route: Int?
    var body: some View {
        if let table = tours.table(sheet, format, dark: dark, route: route) {
            Canvas { context, size in context.withCGContext { c in c.translateBy(x: 0, y: size.height); c.scaleBy(x: scale, y: -scale); table.draw(c) } }
                .frame(width: format.width*scale, height: format.height*scale).allowsHitTesting(false)
                .accessibilityElement().accessibilityLabel("Etappenliste, \(table.name), \(table.stages.count) Etappen")
        } else {
            Label("Tour fehlt", systemImage: "list.number").font(.callout).foregroundStyle(.secondary).frame(width: format.width*scale, height: format.height*scale).allowsHitTesting(false)
        }
    }
}

/// Kleines Bild für die Auswahl unter „Layout“.
struct StageListIcon: View {
    let format: BookFormat, width: Double
    var body: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for i in 0..<6 {
                let y = 10 + Double(i)*6.5
                c.fill(Path(ellipseIn: CGRect(x: 8, y: y, width: 3.5, height: 3.5)), with: .color(Color(nsColor: StageMap.accent)))
                c.fill(Path(CGRect(x: 15, y: y + 1, width: 27, height: 1.5)), with: .color(Color(white: 0.55)))
                c.fill(Path(CGRect(x: 48, y: y + 1, width: 14, height: 1.5)), with: .color(Color(white: 0.55)))
            }
        }.frame(width: width, height: width*format.trim.height/format.trim.width)
    }
}

/// „Inhalt“ einer Seite: eigene Fotos und Texte oder die Etappenliste.
struct ContentChoice: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet
    var body: some View {
        let on = sheet.list == nil
        VStack(alignment: .leading, spacing: 8) {
            PanelPart("Eigene")
            HStack(alignment: .top, spacing: 10) {
                Button { design.dropList() } label: {
                    OwnContentIcon(format: design.format, width: 70).overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray.opacity(0.5), lineWidth: on ? 3 : 1) }
                }.buttonStyle(.plain).help("Eigene Fotos und Texte auf diese Seite setzen").accessibilityLabel("Eigene Fotos und Texte").accessibilityAddTraits(on ? .isSelected : [])
                Text("Deine Fotos und Texte. Wie sie angeordnet sind, wählst du " + (on ? "oben beim Layout." : "danach beim Layout.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        StageListChoice(design: design, sheet: sheet, tours: design.tours)
    }
}
/// Kleines Bild für „Eigene“: ein Foto und zwei Textzeilen.
struct OwnContentIcon: View {
    let format: BookFormat, width: Double
    var body: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            c.fill(Path(CGRect(x: 8, y: 8, width: size.width - 16, height: size.height - 27)), with: .color(Color(white: 0.68)))
            for (y, w) in [(size.height - 14, 0.62), (size.height - 9, 0.4)] { c.fill(Path(CGRect(x: 8, y: y, width: size.width*w, height: 1.5)), with: .color(Color(white: 0.55))) }
        }.frame(width: width, height: width*format.trim.height/format.trim.width)
    }
}

/// Die Etappenliste unter „Inhalt“: das Bildchen und woher die Angaben kommen.
struct StageListChoice: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet
    @ObservedObject var tours: TourShelf
    var body: some View {
        let on = sheet.list != nil, tour = sheet.list.map { tours[$0.tour] } ?? design.tourForList(sheet.id)
        VStack(alignment: .leading, spacing: 8) {
            PanelPart("Etappenliste")
            HStack(alignment: .top, spacing: 10) {
                Button { if !on { design.addList() } } label: {
                    StageListIcon(format: design.format, width: 70).overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray.opacity(0.5), lineWidth: on ? 3 : 1) }
                }.buttonStyle(.plain).disabled(!on && tour == nil).opacity(on || tour != nil ? 1 : 0.4).help(tour.map { "Alle Etappen von „\($0.name)“ als Tabelle auf diese Seite setzen" } ?? "Dafür braucht es eine Tour").accessibilityLabel("Etappenliste").accessibilityAddTraits(on ? .isSelected : [])
                Text(Self.origin(tour, on: on)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    /// Woher die Angaben der Liste kommen.
    static func origin(_ tour: Tour?, on: Bool) -> String {
        if let tour { return "Kommt aus der Tour „\(tour.name)“, links in der Seitenleiste. Änderst du dort etwas, ändert sich die Liste mit." }
        return on ? "Die Tour zu dieser Liste gibt es nicht mehr. Wähle eine andere." : "Zeigt alle Etappen einer Tour als Tabelle. Lege dafür zuerst links im Projekt über „Hinzufügen …“ eine Tour mit Etappen an."
    }
}

/// Einstellungen der Etappenliste, solange ihre Seite gewählt ist.
struct StageListPanel: View {
    @ObservedObject var design: BookDesign
    let page: UUID, list: StageList
    @ObservedObject var tours: TourShelf
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelHead("Etappenliste")
            let known = tours.tours.filter { !$0.stages.isEmpty }
            if known.count > 1 || !known.contains(where: { $0.id == list.tour }) {
                PanelRow("Tour") { PanelMenu(options: known.map { ($0.id, $0.name) } + (known.contains { $0.id == list.tour } ? [] : [(list.tour, "Fehlt")]), chosen: list.tour, name: "Tour") { v in design.setList(page) { $0.tour = v } } }
            }
            PanelPart("Angaben")
            VStack(alignment: .leading, spacing: 6) {
                ForEach(StageList.Part.allCases, id: \.self) { part in
                    Toggle(part.name, isOn: Binding(get: { list.shows(part) }, set: { on in design.setList(page) { $0.hidden = $0.hidden.filter { $0 != part } + (on ? [] : [part]) } }))
                }
            }
            if tours[list.tour] != nil { Button("Angaben ändern …") { design.openTour(list.tour) }.controlSize(.small) }
            PanelPart("Schrift")
            FontChooser(family: list.family, face: list.face) { family, face in design.setList(page) { $0.family = family; if let face { $0.face = face } } }
            SizeRow(sizes: StageList.sizes, points: list.points) { v in design.setList(page) { $0.points = v } }
            if let table = StageTable(list, tours[list.tour], design.format) {
                if !table.fits { PanelNote("Die Liste passt nicht ganz auf die Seite. Lange Namen sind gekürzt. Blende Spalten aus, um Platz zu schaffen.", warn: true) }
                else if table.size < list.points { PanelNote("Damit alles auf die Seite passt, ist die Schrift \(table.size.formatted(.number.locale(Locale(identifier: "de_DE")))) pt groß.") }
            }
            ColorRows(title: "Textfarbe", chosen: list.ink, plain: design.book.pages.contains { $0.id == page && BookPaper.dark(design.book.paper($0)) } ? 0xFFFFFF : 0x262626, reset: { design.setList(page) { $0.ink = nil } }) { v, live in design.setList(page, live ? "ink" : nil) { $0.ink = v } }
            let plain = StageList(tour: list.tour)
            if list.family != nil || list.face != plain.face || list.points != plain.points || list.ink != nil {
                Button("Zurücksetzen") { design.setList(page) { $0.family = nil; $0.face = plain.face; $0.points = plain.points; $0.ink = nil } }.controlSize(.small).help("Wieder „Modern“ in 11 pt mit automatischer Farbe")
            }
        }
    }
}
