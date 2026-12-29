import Foundation

// Karten im Fotobuch einordnen: jede vor den Fotos ihrer Etappe und immer auf einer linken Seite.

extension BookLayout {
    /// Eine Etappe und der Zeitpunkt, ab dem Fotos zu ihr gehören.
    struct Leg: Equatable, Sendable { let id: UUID, from: Date }
    /// Fotos zählen ab Tagesbeginn zur Etappe, bei mehreren Etappen am selben Tag ab der Abfahrt.
    static func legs(_ stages: [(id: UUID, date: Date)], calendar: Calendar = .current) -> [Leg] {
        let sorted = stages.sorted { $0.date < $1.date }
        return sorted.enumerated().map { i, s in
            let day = calendar.startOfDay(for: s.date)
            return Leg(id: s.id, from: i > 0 && calendar.startOfDay(for: sorted[i - 1].date) == day ? s.date : day)
        }
    }
    /// Vor welchem Foto jede Etappe beginnt. Einzelne Fotos an falscher Stelle oder ohne Datum stören dabei nicht.
    /// nil, wenn kein Foto in die Zeit der Etappen fällt oder die Fotos nicht nach Datum geordnet sind.
    static func cuts(_ dates: [Date?], _ legs: [Leg]) -> [Int]? {
        guard meets(dates, legs) else { return nil }
        var result = [Int]()
        for leg in legs {
            // Zahl der Fotos, die bei diesem Schnitt auf der falschen Seite lägen.
            var wrong = dates.filter { $0.map { $0 < leg.from } ?? false }.count, best = wrong, at = 0
            for (i, date) in dates.enumerated() {
                if let date { wrong += date < leg.from ? -1 : 1 }
                if wrong <= best { best = wrong; at = i + 1 }
            }
            result.append(max(at, result.last ?? 0))
        }
        // Liegt mehr als jedes vierte Foto bei der falschen Etappe, sind die Fotos nicht nach Datum geordnet.
        let dated = dates.enumerated().compactMap { i, date in date.map { (i, $0) } }
        let astray = dated.filter { i, date in result.filter { $0 <= i }.count != legs.filter { $0.from <= date }.count }.count
        return astray*4 > dated.count ? nil : result
    }

    /// Ob überhaupt ein Foto in die Zeit der Etappen fällt.
    static func meets(_ dates: [Date?], _ legs: [Leg]) -> Bool {
        guard let first = legs.first, let last = legs.last, let end = Calendar.current.date(byAdding: .day, value: 1, to: last.from) else { return false }
        return dates.contains { $0.map { $0 >= first.from && $0 < end } ?? false }
    }
    /// Bringt die Fotoliste in die Reihenfolge von `names`. Fotos, die dort fehlen, bleiben am Ende.
    mutating func reorder(_ names: [String]) {
        let mine = Set(album), known = Set(names); album = names.filter(mine.contains) + album.filter { !known.contains($0) }
    }

    private static func sheet(_ photos: [BookPhoto?]) -> BookSheet { BookSheet(template: BookTemplate.whole(photos.count).id, photos: photos) }
    /// Ändert den letzten Abschnitt um eine Seite, damit die nächste Karte links liegt.
    /// Dafür verteilen sich die Fotos der vollsten Seite auf zwei, oder zwei einzelne Fotos teilen sich eine Seite. Nur wenn beides nicht geht, kommt eine leere Seite dazu.
    private static func shift(_ pages: inout [BookSheet], from: Int) {
        let full = pages.indices.filter { $0 >= from && pages[$0].photos.compactMap({ $0 }).count > 1 }
        guard let i = full.max(by: { pages[$0].photos.compactMap { $0 }.count < pages[$1].photos.compactMap { $0 }.count }) else {
            let pair = pages.indices.last { $0 > from && !pages[$0].photos.compactMap { $0 }.isEmpty && !pages[$0 - 1].photos.compactMap { $0 }.isEmpty }
            guard let pair else { pages.append(.blank()); return }
            var both = sheet((pages[pair - 1].photos + pages[pair].photos).filter { $0 != nil }); both.id = pages[pair - 1].id
            both.texts = (pages[pair - 1].texts ?? []) + (pages[pair].texts ?? []); if both.words.isEmpty { both.texts = nil }
            pages.replaceSubrange((pair - 1)...pair, with: [both]); return
        }
        let photos = pages[i].photos.compactMap { $0 }, half = (photos.count + 1)/2
        var one = sheet(Array(photos[..<half])); one.id = pages[i].id; one.texts = pages[i].texts
        pages.replaceSubrange(i...i, with: [one, sheet(Array(photos[half...]))])
    }

    /// Ordnet die Karten in vorhandene Seiten ein. Die Fotos behalten ihre Reihenfolge, keines geht verloren.
    /// nil, wenn sich die Karten den Fotos nicht zuordnen lassen.
    /// `fronts` nennt zu einer ersten Etappe die Übersichtskarte ihrer Tour. Sie kommt auf die rechte Seite davor, dann muss keine leer bleiben.
    static func arrange(_ pages: [BookSheet], _ legs: [Leg], dates: [String: Date], fronts: [UUID: UUID] = [:]) -> [BookSheet]? {
        var maps = [UUID: BookSheet](), rest = [BookSheet](), after = false
        // Leere Seiten und Textseiten gleich hinter einer Karte gehören zu ihr und bleiben dort.
        var with = [UUID: [BookSheet]](), last: UUID?
        let ids = Set(legs.map(\.id)).union(fronts.values)
        for page in pages {
            if let stage = page.map?.stage, ids.contains(stage), maps[stage] == nil { maps[stage] = page; after = true; last = stage; continue }
            // Eine leere Seite hinter einer Karte stammt vom letzten Einordnen.
            if !(after && page.isBlank) {
                if page.solo, let last { with[last, default: []].append(page) } else { rest.append(page); last = nil }
            }
            after = false
        }
        let legs = legs.filter { maps[$0.id] != nil }
        guard let cuts = cuts(rest.flatMap { $0.photos.compactMap { $0 } }.map { dates[$0.file] }, legs) else { return nil }
        var parts = Array(repeating: [BookSheet](), count: legs.count + 1), n = 0, part = 0
        for page in rest {
            var groups = [(Int, [BookPhoto?])]()
            for photo in page.photos.compactMap({ $0 }) {
                part = cuts.filter { $0 <= n }.count; n += 1
                if groups.last?.0 == part { groups[groups.count - 1].1.append(photo) } else { groups.append((part, [photo])) }
            }
            if groups.count < 2 { parts[part].append(page); continue }
            // Auf dieser Seite beginnt eine neue Etappe, deshalb wird sie geteilt.
            for (i, g) in groups.enumerated() { var new = sheet(g.1); if i == 0 { new.id = page.id; new.texts = page.texts }; parts[g.0].append(new) }
        }
        var result = parts[0], start = 0
        for (i, leg) in legs.enumerated() {
            if let front = fronts[leg.id].flatMap({ maps[$0] }) {
                let own = with[front.map!.stage] ?? []
                if (result.count + own.count) % 2 == 1 { if result.count > start, result.last!.isBlank { result.removeLast() } else { shift(&result, from: start) } }
                result.append(front); result += own; start = result.count
            }
            // Seite 1 liegt rechts, links liegen also die geraden Seiten.
            if result.count % 2 == 0 { shift(&result, from: start) }
            result.append(maps[leg.id]!); result += with[leg.id] ?? []; start = result.count; result += parts[i + 1]
        }
        if result.count % 2 == 1 { shift(&result, from: start) }
        return result
    }

    /// Verteilt alle Fotos neu, für jede Etappe getrennt, mit ihrer Karte links davor. `count` ist die gewünschte Seitenzahl.
    /// nil, wenn die Zuordnung fehlt oder die Seiten dafür nicht reichen.
    static func chapters(_ files: [(String, Double)], old: [BookSheet], _ legs: [Leg], dates: [String: Date], format: BookFormat, captions: Bool, count: Int?, fronts: [UUID: UUID] = [:]) -> [BookSheet]? {
        var maps = [UUID: BookSheet](), others = [BookSheet]()
        let ids = Set(legs.map(\.id))
        // Reine Textseiten bleiben bei ihrer Etappe, vor oder hinter deren Fotos.
        var solos = [(leg: UUID?, first: Bool, page: BookSheet)](), leg: UUID?, seen = false
        for page in old {
            if let stage = page.map?.stage, ids.contains(stage) { leg = stage; seen = false }
            else if page.solo { solos.append((leg, !seen, page)) }
            else if page.map == nil, !page.isBlank { seen = true }
        }
        for page in old { if let stage = page.map?.stage { if ids.contains(stage) || fronts.values.contains(stage), maps[stage] == nil { maps[stage] = page } else { others.append(page) } } }
        let legs = legs.filter { maps[$0.id] != nil }, front = legs.map { fronts[$0.id].flatMap { maps[$0] } }, cards = legs.count + others.count + solos.count + front.compactMap { $0 }.count
        guard let cuts = cuts(files.map { dates[$0.0] }, legs) else { return nil }
        let edges = [0] + cuts + [files.count], parts = (0...legs.count).map { Array(files[edges[$0]..<edges[$0 + 1]]) }
        let room = (count ?? format.allowed(suggest(files, format: format, captions: captions).count + cards)) - cards
        // Mit einer ungeraden Zahl von Fotoseiten je Abschnitt liegt die nächste Karte wieder links.
        let own = parts.indices.map { i in solos.filter { s in (s.leg.flatMap { l in legs.firstIndex { $0.id == l } } ?? -1) + 1 == i } }
        var sizes = parts.indices.map { (own[$0].count + ($0 < front.count && front[$0] != nil ? 1 : 0)) % 2 == 0 ? 1 : parts[$0].isEmpty ? 0 : 2 }
        if (room - sizes.reduce(0, +)) % 2 != 0 { let n = sizes.count - 1; sizes[n] = parts[n].isEmpty ? 1 - sizes[n] : 3 - sizes[n] }
        guard room >= sizes.reduce(0, +) else { return nil }
        while room - sizes.reduce(0, +) >= 2 {
            let open = parts.indices.filter { sizes[$0] + 2 <= parts[$0].count }
            let i = open.max { Double(parts[$0].count)/Double(sizes[$0]) < Double(parts[$1].count)/Double(sizes[$1]) } ?? parts.count - 1
            sizes[i] += 2
        }
        var result = [BookSheet]()
        for (i, files) in parts.enumerated() {
            if i > 0 { if let page = front[i - 1] { result.append(page) }; result.append(maps[legs[i - 1].id]!) }
            result += own[i].filter(\.first).map(\.page) + suggest(files, format: format, captions: captions, count: sizes[i]) + own[i].filter { !$0.first }.map(\.page)
        }
        return result + others
    }
}
