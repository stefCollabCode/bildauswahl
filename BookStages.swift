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

    /// Ändert den letzten Abschnitt um eine Seite, damit die nächste Karte auf der richtigen Seite liegt.
    /// Fotoseiten bleiben dabei, wie sie sind: Eine übrige leere Seite am Ende fällt weg, sonst kommt eine dazu.
    private static func shift(_ pages: inout [BookSheet], from: Int) {
        if pages.count > from, pages.last!.isBlank { pages.removeLast() } else { pages.append(.blank()) }
    }

    /// Ordnet die Karten in vorhandene Seiten ein. Keine andere Seite ändert dabei ihr Layout, ihre Fotos oder ihre Reihenfolge.
    /// Beginnt eine Etappe mitten auf einer Seite, steht die Karte dort, wo der größere Teil der Fotos zu ihr passt.
    /// Neue Karten verschieben alles Folgende um ganze Doppelseiten, damit jede Seite links oder rechts bleibt, wo sie war.
    /// nil, wenn sich die Karten den Fotos nicht zuordnen lassen.
    /// `fronts` nennt zu einer ersten Etappe die Übersichtskarte ihrer Tour. Sie kommt auf die rechte Seite davor, aber nie auf Seite 1.
    /// `fresh` nennt neu eingefügte Karten. Die übrigen bleiben dann an ihrer Stelle zwischen den Fotos; nil ordnet alle nach Datum ein.
    static func arrange(_ pages: [BookSheet], _ legs: [Leg], dates: [String: Date], fronts: [UUID: UUID] = [:], fresh: Set<UUID>? = nil) -> [BookSheet]? {
        var maps = [UUID: BookSheet](), rest = [BookSheet]()
        // Seiten ohne Foto gleich hinter einer Karte gehören zu ihr und bleiben dort.
        var with = [UUID: [BookSheet]](), last: UUID?
        // Wie viele Fotos vor jeder Karte stehen.
        var ahead = [UUID: Int](), n = 0
        // Wo sie bisher lag, ab 0 gezählt. Neue Karten hängen ganz hinten und zählen nicht.
        var place = [UUID: Int]()
        var odd = pages.filter { p in p.map.map { fresh?.contains($0.stage) != true } ?? true }.count % 2 == 1
        let ids = Set(legs.map(\.id)).union(fronts.values)
        for (i, page) in pages.enumerated() {
            if let stage = page.map?.stage, ids.contains(stage), maps[stage] == nil { maps[stage] = page; ahead[stage] = n; place[stage] = i; last = stage; continue }
            if page.solo || page.isBlank, let last { with[last, default: []].append(page); continue }
            rest.append(page); last = nil; n += page.photos.compactMap { $0 }.count
        }
        let legs = legs.filter { maps[$0.id] != nil }, new = legs.map { fresh?.contains($0.id) ?? true }
        let shots = rest.flatMap { $0.photos.compactMap { $0 } }.map { dates[$0.file] }
        var cuts: [Int]
        let old = zip(legs, new).filter { !$1 }.map { ahead[$0.0.id]! }
        // Nur die neuen Karten suchen sich einen Platz. Stehen die alten durcheinander, ordnen sich alle neu.
        let all = fresh == nil || old != old.sorted()
        if !all, !old.isEmpty {
            let found = Self.cuts(shots, legs)
            if found == nil, new.contains(true) { return nil }
            cuts = legs.indices.map { new[$0] ? found![$0] : ahead[legs[$0].id]! }
            // Eine neue Karte bleibt zwischen ihren Nachbarn.
            for i in cuts.indices where new[i] {
                let low = i > 0 ? cuts[i - 1] : 0, high = cuts.indices.first { $0 > i && !new[$0] }.map { cuts[$0] } ?? shots.count
                cuts[i] = min(max(cuts[i], low), max(low, high))
            }
        } else { guard let found = Self.cuts(shots, legs) else { return nil }; cuts = found }
        var parts = Array(repeating: [BookSheet](), count: legs.count + 1), part = 0; n = 0
        for page in rest {
            let count = page.photos.compactMap { $0 }.count
            if count > 0 {
                let own = (n..<n + count).map { i in cuts.filter { $0 <= i }.count }
                let most = Dictionary(own.map { ($0, 1) }, uniquingKeysWith: +).max { ($0.value, $0.key) < ($1.value, $1.key) }!.key
                part = max(part, most); n += count
            }
            parts[part].append(page)
        }
        var result = parts[0], start = 0
        for (i, leg) in legs.enumerated() {
            // Um wie viele Seiten das Buch durch neue Karten hier wächst. Ungerade wäre alles Folgende auf der falschen Seite.
            var grown = 0
            func even() { let old = result.count; shift(&result, from: start); grown += result.count - old }
            // Wurde vorher eine einzelne Seite gelöscht, liegen die Karten dahinter rechts. Dann rückt eine Seite alles wieder zurecht.
            let behind = legs.indices.filter { $0 > i && !new[$0] || $0 == i && !new[i] }.map { place[legs[$0].id]! }
            let mend = odd && behind.filter { $0 % 2 == 0 }.count*2 > behind.count
            func pair() { if !all, (grown % 2 != 0) != mend { result.append(.blank()) }; if mend { odd = false } }
            if let front = fronts[leg.id].flatMap({ maps[$0] }) {
                var own = with[front.map!.stage] ?? []; let here = all || fresh!.contains(front.map!.stage)
                if here, (result.count + own.count) % 2 == 1 { even() }
                if here, i == 0, result.isEmpty {
                    // Seite 1 gehört einem Foto, nie der Karte. Davor rücken die ersten Seiten der Etappe, die Fotos bleiben in ihrer Reihenfolge.
                    own.removeAll(where: \.isBlank)
                    let need = own.count % 2 == 1 ? 1 : 2, take = min(need, max(0, parts[1].count - 1))
                    result = Array(parts[1].prefix(take)); parts[1].removeFirst(take)
                    while result.count < need { result.append(.blank()); grown += 1 }
                }
                result.append(front); start = result.count; if here { grown += 1 }
                if !new[i] { pair(); grown = 0 }
                result += own
            }
            // Seite 1 liegt rechts, links liegen also die geraden Seiten.
            if all || new[i], result.count % 2 == 0 { even() }
            result.append(maps[leg.id]!); start = result.count
            if new[i] { grown += 1; pair() }
            result += (with[leg.id] ?? []) + parts[i + 1]
        }
        if result.count % 2 == 1 { shift(&result, from: start) }
        return result
    }

    /// Inhalt und Übersichtskarte vorn im Buch, ab Seite 2 oder 3 und vor der ersten Etappe. Sie behalten beim Verteilen ihre Seitenzahl.
    static func opening(_ pages: [BookSheet], _ ids: Set<UUID>) -> Range<Int>? {
        let end = pages.firstIndex { $0.map.map { ids.contains($0.stage) } ?? false } ?? 0
        func fixed(_ i: Int) -> Bool { i < end && (pages[i].map != nil || pages[i].solo) }
        guard let from = [1, 2].first(where: fixed) else { return nil }
        let to = (from..<end).first { !fixed($0) } ?? end
        return pages[from..<to].contains { $0.map != nil || $0.list != nil } ? from..<to : nil
    }

    /// Verteilt alle Fotos neu, für jede Etappe getrennt, mit ihrer Karte links davor. `count` ist die gewünschte Seitenzahl.
    /// nil, wenn die Zuordnung fehlt oder die Seiten dafür nicht reichen.
    static func chapters(_ files: [(String, Double)], old: [BookSheet], _ legs: [Leg], dates: [String: Date], format: BookFormat, count: Int?, fronts: [UUID: UUID] = [:]) -> [BookSheet]? {
        var maps = [UUID: BookSheet](), others = [BookSheet]()
        let ids = Set(legs.map(\.id))
        // Reine Textseiten bleiben bei ihrer Etappe, vor oder hinter deren Fotos.
        var solos = [(leg: UUID?, first: Bool, page: BookSheet)](), leg: UUID?, seen = false
        // Seiten direkt hinter einer Übersichtskarte, etwa die Etappenliste, bleiben hinter ihr.
        var beside = [UUID: [BookSheet]](), card: UUID?
        let place = opening(old, ids), pinned = place.map { Array(old[$0]) } ?? [], from = place?.lowerBound ?? 0
        for (i, page) in old.enumerated() where place?.contains(i) != true {
            if let stage = page.map?.stage, ids.contains(stage) { leg = stage; seen = false; card = nil }
            else if let stage = page.map?.stage { card = fronts.contains { $0.value == stage && ids.contains($0.key) } ? stage : nil }
            else if page.solo, let card { beside[card, default: []].append(page) }
            else if page.solo { solos.append((leg, place == nil || leg != nil ? !seen : i < from, page)) }
            else if !page.isBlank { seen = true; card = nil }
        }
        for (i, page) in old.enumerated() where place?.contains(i) != true { if let stage = page.map?.stage { if ids.contains(stage) || fronts.values.contains(stage), maps[stage] == nil { maps[stage] = page } else { others.append(page) } } }
        let legs = legs.filter { maps[$0.id] != nil }, front = legs.map { leg in fronts[leg.id].flatMap { id in maps[id].map { [$0] + (beside[id] ?? []) } } ?? [] }, cards = legs.count + others.count + solos.count + pinned.count + front.reduce(0) { $0 + $1.count }
        guard let cuts = cuts(files.map { dates[$0.0] }, legs) else { return nil }
        let edges = [0] + cuts + [files.count], own = (0...legs.count).map { i in solos.filter { s in (s.leg.flatMap { l in legs.firstIndex { $0.id == l } } ?? -1) + 1 == i } }
        var parts = (0...legs.count).map { Array(files[edges[$0]..<edges[$0 + 1]]) }
        // Seiten ohne Fotos je Abschnitt und wie viele Fotoseiten vor Inhalt und Übersichtskarte gehören.
        let still = parts.indices.map { own[$0].count + ($0 < front.count ? front[$0].count : 0) + ($0 == 0 ? pinned.count : 0) }, before = place == nil ? 0 : max(0, from - own[0].filter(\.first).count)
        var least = still[0] % 2 == 0 ? 1 : 2; while least < before { least += 2 }
        // Gibt es keine Fotos von vorher, kommen die ersten der Etappe vor ihre Karte. So beginnt das Buch mit einem Foto und nicht mit einer Karte.
        if !legs.isEmpty, parts[0].isEmpty, place == nil ? !own[0].contains(where: \.first) : before > 0 {
            let need = least
            if let k = parts.indices.first(where: { !parts[$0].isEmpty }), parts[k].count > need { parts[0] = Array(parts[k].prefix(need)); parts[k].removeFirst(need) }
        }
        let room = (count ?? format.allowed(suggest(files, format: format).count + cards)) - cards
        // Mit einer ungeraden Zahl von Fotoseiten je Abschnitt liegt die nächste Karte wieder links.
        var sizes = parts.indices.map { $0 == 0 && before > 0 ? least : still[$0] % 2 == 0 ? 1 : parts[$0].isEmpty ? 0 : 2 }
        if (room - sizes.reduce(0, +)) % 2 != 0 { let n = sizes.count - 1; sizes[n] = parts[n].isEmpty ? 1 - sizes[n] : 3 - sizes[n] }
        guard room >= sizes.reduce(0, +) else { return nil }
        while room - sizes.reduce(0, +) >= 2 {
            let open = parts.indices.filter { sizes[$0] + 2 <= parts[$0].count }
            let i = open.max { Double(parts[$0].count)/Double(sizes[$0]) < Double(parts[$1].count)/Double(sizes[$1]) } ?? parts.count - 1
            sizes[i] += 2
        }
        var result = [BookSheet]()
        for (i, files) in parts.enumerated() {
            if i > 0 { result += front[i - 1]; result.append(maps[legs[i - 1].id]!) }
            result += own[i].filter(\.first).map(\.page) + suggest(files, format: format, count: sizes[i]) + own[i].filter { !$0.first }.map(\.page)
            if i == 0 { result.insert(contentsOf: pinned, at: min(from, result.count)) }
        }
        return result + others
    }
}
