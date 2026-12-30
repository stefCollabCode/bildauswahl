import CoreLocation
import Foundation

// Etappen für den Bereich „Karten“: GPX-Dateien lesen, Werte berechnen, Touren speichern.

/// Die Angaben, die im Infofeld stehen und sich korrigieren lassen.
struct StageFacts: Codable, Equatable, Hashable, Sendable {
    var meters = 0.0
    /// Höhenmeter und Fahrzeit fehlen, wenn die GPX-Datei keine Höhen oder Uhrzeiten enthält.
    var up: Double?, down: Double?, seconds: Double?

    private static let german = Locale(identifier: "de_DE")
    static func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0)).locale(german)) }
    var km: String { (meters/1000).formatted(.number.precision(.fractionLength(0...1)).locale(Self.german)) + " km" }
    var time: String? {
        guard let seconds else { return nil }
        let minutes = Int((seconds/60).rounded()); return "\(minutes/60):" + String(format: "%02d", minutes % 60) + " h"
    }
}

/// Umgebendes Rechteck in Web-Mercator, wobei die ganze Welt von 0 bis 1 reicht.
struct WorldBox: Codable, Equatable, Hashable, Sendable {
    var minX, minY, maxX, maxY: Double
    static func x(_ lon: Double) -> Double { (lon + 180)/360 }
    static func y(_ lat: Double) -> Double { (1 - asinh(tan(min(85, max(-85, lat)) * .pi/180)) / .pi)/2 }
    var midX: Double { (minX + maxX)/2 }
    var midY: Double { (minY + maxY)/2 }
    /// Wirkliche Meter je Einheit in der Mitte. Mercator zeigt den Norden vergrößert, das gleicht der Kosinus aus.
    var meters: Double { 40_075_016.686/cosh(.pi*(1 - 2*midY)) }
}

/// Zusätzliches für die Übersichtskarte über alle Etappen. Sie wird immer frisch aus der Tour berechnet und nie gespeichert.
struct Overview: Codable, Equatable, Sendable {
    /// Eine Etappe auf der Übersichtskarte: Nummer in der Mitte ihrer Strecke, Orte an den Enden.
    struct Stop: Codable, Equatable, Sendable { var number: Int, start, goal: String, from, to, middle: [Double] }
    var name = "", until: Date?, stops = [Stop]()
}

struct Stage: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var number = 1
    var start = "", goal = ""
    var facts = StageFacts()
    /// Werte aus der Datei, um Korrekturen zurücknehmen zu können.
    var measured = StageFacts()
    var date: Date?
    /// Kennung der Tour bei komoot, wenn die Etappe von dort geladen wurde.
    var komoot: String?
    /// Je Abschnitt abwechselnd Breite und Länge. Lücken, etwa eine Fähre ohne Aufzeichnung, trennen Abschnitte.
    var track = [[Double]]()
    var box = WorldBox(minX: 0, minY: 0, maxX: 1, maxY: 1)
    /// Eigener Maßstab, etwa für eine kurze Wanderung zwischen langen Radetappen; nil heißt wie die ganze Tour.
    var scale: Double?
    /// Nur bei der Übersichtskarte gesetzt.
    var whole: Overview?
    var title: String { [start, goal].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " – ") }
    var first: CLLocationCoordinate2D? { track.first.flatMap { $0.count > 1 ? .init(latitude: $0[0], longitude: $0[1]) : nil } }
    var last: CLLocationCoordinate2D? { track.last.flatMap { $0.count > 1 ? .init(latitude: $0[$0.count - 2], longitude: $0[$0.count - 1]) : nil } }
    /// Punkt auf halber Länge der Strecke.
    var middle: [Double] {
        let dots = track.flatMap { p in stride(from: 0, to: p.count - 1, by: 2).map { (WorldBox.x(p[$0 + 1]), WorldBox.y(p[$0]), p[$0], p[$0 + 1]) } }
        let steps = zip(dots, dots.dropFirst()).map { hypot($1.0 - $0.0, $1.1 - $0.1) }; var rest = steps.reduce(0, +)/2
        for (i, d) in steps.enumerated() { rest -= d; if rest <= 0 { return [dots[i + 1].2, dots[i + 1].3] } }
        return dots.first.map { [$0.2, $0.3] } ?? [0, 0]
    }
    // Die Kennung genügt zum Sortieren in Mengen; der Vergleich prüft trotzdem alles.
    func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(facts); hasher.combine(number) }
}

struct Tour: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = "", created = Date()
    /// Fester Maßstab, zum Beispiel 250000; nil heißt automatisch.
    var scale: Double?
    /// Aussehen aller Karten der Tour; nil heißt Gelände.
    var style: MapStyle?
    /// Kennung der Collection bei komoot, damit ein zweites Laden nur Fehlendes ergänzt.
    var komoot: String?
    var stages = [Stage]()
    mutating func sort() { stages.sort { ($0.number, $0.date ?? .distantPast) < ($1.number, $1.date ?? .distantPast) } }
    /// Etappen in der Reihenfolge, in der sie gefahren wurden. nil, wenn ein Datum fehlt oder alle vom selben Tag sind, dann sagt es nichts aus.
    static func dated(_ stages: [Stage]) -> [Stage]? {
        let days = stages.compactMap(\.date)
        guard days.count == stages.count, let first = days.first, days.contains(where: { !Calendar.current.isDate($0, inSameDayAs: first) }) else { return nil }
        return stages.enumerated().sorted { ($0.element.date!, $0.offset) < ($1.element.date!, $1.offset) }.map(\.element)
    }
    /// Ob die Etappen anders stehen als nach Datum.
    var astray: Bool { Self.dated(stages).map { $0.map(\.id) != stages.map(\.id) } ?? false }
    /// Nummeriert von 1 an nach Datum.
    mutating func orderByDate() {
        guard var next = Self.dated(stages) else { return }
        for i in next.indices { next[i].number = i + 1 }
        stages = next
    }
    /// Ob neue Etappen ohne eigene Nummer nach Datum eingereiht werden dürfen. Eine selbst geänderte Reihenfolge bleibt.
    var followsDates: Bool { stages.isEmpty || !astray && stages.map(\.number) == Array(1...stages.count) }

    /// Runde Maßstäbe, wie sie auf Landkarten üblich sind.
    static let scales = [10, 15, 20, 25, 30, 40, 50, 75, 100, 125, 150, 200, 250, 300, 350, 400, 500, 600, 750, 1000, 1250, 1500, 2000, 3000, 4000, 5000, 7500, 10000, 15000, 20000].map { Double($0)*1000 }
    /// Ohne diesen Rand würde die Strecke an der Schnittkante kleben.
    static func room(_ format: BookFormat) -> CGSize { CGSize(width: format.trim.width - 24, height: format.trim.height - 28) }
    static func fits(_ stage: Stage, _ scale: Double, _ format: BookFormat) -> Bool {
        let room = room(format), k = stage.box.meters*1000/scale
        return (stage.box.maxX - stage.box.minX)*k <= room.width && (stage.box.maxY - stage.box.minY)*k <= room.height
    }
    /// Der genaueste runde Maßstab, bei dem jede Etappe ganz auf die Seite passt. Etappen mit eigenem Maßstab zählen nicht mit.
    func automatic(_ format: BookFormat) -> Double {
        let shared = stages.filter { $0.scale == nil }, all = shared.isEmpty ? stages : shared
        return Self.scales.first { s in all.allSatisfy { Self.fits($0, s, format) } } ?? Self.scales.last!
    }
    /// Ein fest gewählter Maßstab gilt für A4 quer. Passt eine Etappe damit auf eine kleinere Seite nicht mehr, wird er dort für alle gröber.
    func scale(_ format: BookFormat) -> Double {
        guard let scale else { return automatic(format) }
        return stages.contains { $0.scale == nil && Self.suited($0, scale, format) != scale } ? max(scale, automatic(format)) : scale
    }
    /// Der gewählte Maßstab oder, wenn die Etappe nur auf A4 quer damit passt, der nächste gröbere für dieses Format.
    static func suited(_ stage: Stage, _ scale: Double, _ format: BookFormat) -> Double {
        let main = BookFormat.all[0]
        guard format.id != main.id, !fits(stage, scale, format), fits(stage, scale, main) else { return scale }
        return scales.first { $0 > scale && fits(stage, $0, format) } ?? scale
    }
    func scale(_ stage: Stage, _ format: BookFormat) -> Double { stage.scale.map { Self.suited(stage, $0, format) } ?? scale(format) }
    func map(_ stage: Stage, _ format: BookFormat) -> StageMap { StageMap(stage: stage, scale: scale(stage, format), format: format, style: style ?? .terrain) }
    /// Alle Etappen zusammen auf einer Karte. Sie trägt die Kennung der Tour und hat ihren eigenen, möglichst genauen Maßstab.
    func overview(_ format: BookFormat) -> Stage? {
        guard let first = stages.first, let last = stages.last else { return nil }
        var all = Stage(); all.id = id; all.number = 0; all.start = first.start; all.goal = last.goal
        func sum(_ value: (StageFacts) -> Double?) -> Double? { let v = stages.compactMap { value($0.facts) }; return v.count == stages.count ? v.reduce(0, +) : nil }
        all.facts = StageFacts(meters: stages.map(\.facts.meters).reduce(0, +), up: sum(\.up), down: sum(\.down), seconds: sum(\.seconds)); all.measured = all.facts
        let b = stages.map(\.box)
        all.box = WorldBox(minX: b.map(\.minX).min()!, minY: b.map(\.minY).min()!, maxX: b.map(\.maxX).max()!, maxY: b.map(\.maxY).max()!)
        all.scale = Self.scales.first { Self.fits(all, $0, format) } ?? Self.scales.last!
        // Punkte, die auf dem Papier keine 0,08 mm auseinanderliegen, sind hier überflüssig.
        let step = 0.08*all.scale!/1000/all.box.meters
        all.track = stages.flatMap(\.track).map { part in
            var thin = [Double](), x = -9.0, y = -9.0
            for i in stride(from: 0, to: part.count - 1, by: 2) {
                let px = WorldBox.x(part[i + 1]), py = WorldBox.y(part[i])
                if hypot(px - x, py - y) >= step || i >= part.count - 2 { thin += [part[i], part[i + 1]]; x = px; y = py }
            }
            return thin
        }
        let days = stages.compactMap(\.date); all.date = days.min()
        all.whole = Overview(name: name, until: days.max(), stops: stages.compactMap { s in
            guard let a = s.first, let z = s.last else { return nil }
            return .init(number: s.number, start: s.start, goal: s.goal, from: [a.latitude, a.longitude], to: [z.latitude, z.longitude], middle: s.middle)
        })
        return all
    }
    /// Maßstäbe zur Auswahl für eine einzelne Etappe: alle, bei denen sie ganz auf die Seite passt.
    static func choices(_ stage: Stage, _ format: BookFormat) -> [Double] { scales.filter { ($0 <= 2_000_000 && fits(stage, $0, format)) || $0 == stage.scale } }
    static func text(_ scale: Double) -> String { "1:" + StageFacts.whole(scale) }
}

// MARK: GPX

/// Liest eine GPX-Datei. Das ist ein offenes Format für aufgezeichnete Strecken, das komoot und fast alle Radcomputer kennen.
enum GPX {
    struct Point { var lat, lon: Double; var ele: Double?, time: Date? }

    private final class Reader: NSObject, XMLParserDelegate {
        var tracks = [[Point]](), route = [Point](), names = [String](), current: Point?, text = "", path = [String]()
        private let plain = ISO8601DateFormatter()
        private let fine: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
        private static func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            let name = Self.local(name); path.append(name); text = ""
            if name == "trkseg" { tracks.append([]) }
            if name == "trkpt" || name == "rtept" {
                current = nil
                if let lat = a["lat"].flatMap(Double.init), let lon = a["lon"].flatMap(Double.init), abs(lat) <= 85, abs(lon) <= 180 { current = Point(lat: lat, lon: lon) }
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let name = Self.local(name), value = text.trimmingCharacters(in: .whitespacesAndNewlines), parent = path.dropLast().last
            path.removeLast(); text = ""
            switch name {
            case "ele" where parent == "trkpt" || parent == "rtept": current?.ele = Double(value).flatMap { $0.isFinite ? $0 : nil }
            case "time" where parent == "trkpt" || parent == "rtept": current?.time = fine.date(from: value) ?? plain.date(from: value)
            case "name" where ["trk", "rte", "metadata"].contains(parent): if !value.isEmpty { names.append(value) }
            case "trkpt": if let current { if tracks.isEmpty { tracks.append([]) }; tracks[tracks.count - 1].append(current) }; current = nil
            case "rtept": if let current { route.append(current) }; current = nil
            default: break
            }
        }
    }

    static func read(_ data: Data, file: String) throws -> Stage {
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader; parser.shouldResolveExternalEntities = false
        guard parser.parse() else { throw ReviewError("„\(file)“ ist keine lesbare GPX-Datei.") }
        var parts = reader.tracks.filter { $0.count > 1 }
        if parts.isEmpty, reader.route.count > 1 { parts = [reader.route] }
        guard !parts.isEmpty else { throw ReviewError("„\(file)“ enthält keine Strecke.") }
        var stage = Stage()
        stage.measured = measure(parts); stage.facts = stage.measured
        stage.date = parts[0].first { $0.time != nil }?.time
        stage.track = parts.map { simplify($0).flatMap { [$0.lat, $0.lon] } }
        let all = parts.joined(), xs = all.map { WorldBox.x($0.lon) }, ys = all.map { WorldBox.y($0.lat) }
        stage.box = WorldBox(minX: xs.min()!, minY: ys.min()!, maxX: xs.max()!, maxY: ys.max()!)
        let name = reader.names.first ?? (file as NSString).deletingPathExtension
        stage.number = number(name) ?? number((file as NSString).deletingPathExtension) ?? 0
        (stage.start, stage.goal) = ends(name)
        return stage
    }

    /// „Tag 3“, „Etappe 3“ oder eine Zahl am Anfang wie in „3 Voss-Flåm“. 0 bedeutet: nicht erkannt.
    static func number(_ name: String) -> Int? {
        for pattern in [#"(?i)\b(?:tag|etappe|day|stage)\s*(\d{1,3})\b"#, #"^\s*(\d{1,2})(?=[\s._-]+\p{L})"#] {
            if let r = try? NSRegularExpression(pattern: pattern), let m = r.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
               let range = Range(m.range(at: 1), in: name), let n = Int(name[range]), n > 0 { return n }
        }
        return nil
    }
    /// komoot nennt Tagesetappen „… von A nach B“. Alles andere ist zu mehrdeutig, dann hilft die Ortssuche.
    static func ends(_ name: String) -> (String, String) {
        guard let r = try? NSRegularExpression(pattern: #"(?i)(?:^|\s)von (.+?) nach (.+)$"#), let m = r.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let a = Range(m.range(at: 1), in: name), let b = Range(m.range(at: 2), in: name) else { return ("", "") }
        return (String(name[a]), String(name[b]))
    }

    static func distance(_ a: Point, _ b: Point) -> Double {
        let r = Double.pi/180, dLat = (b.lat - a.lat)*r, dLon = (b.lon - a.lon)*r
        let h = pow(sin(dLat/2), 2) + cos(a.lat*r)*cos(b.lat*r)*pow(sin(dLon/2), 2)
        return 2*6_371_008.8*asin(min(1, h.squareRoot()))
    }

    static func measure(_ parts: [[Point]]) -> StageFacts {
        var facts = StageFacts(), up = 0.0, down = 0.0, moving = 0.0, heights = false, times = false
        for part in parts {
            var along = [0.0]
            for (a, b) in zip(part, part.dropFirst()) {
                let d = distance(a, b); along.append(along.last! + d)
                // Fahrzeit ohne Pausen: Langsamer als 1,8 km/h gilt als Stillstand.
                if let t = a.time, let u = b.time, u > t { times = true; if d/u.timeIntervalSince(t) >= 0.5 { moving += u.timeIntervalSince(t) } }
            }
            facts.meters += along.last!
            let points = zip(along, part).compactMap { s, p in p.ele.map { (s, $0) } }
            guard points.count > 1 else { continue }
            heights = true
            // GPS-Höhen zittern. Erst über 60 m glätten, dann nur Anstiege ab 3 m zählen, sonst käme viel zu viel heraus.
            var smooth = [Double](), low = 0, high = 0, sum = 0.0
            for (s, _) in points {
                while high < points.count, points[high].0 <= s + 30 { sum += points[high].1; high += 1 }
                while points[low].0 < s - 30 { sum -= points[low].1; low += 1 }
                smooth.append(sum/Double(high - low))
            }
            var base = smooth[0], top = smooth[0], bottom = smooth[0], direction = 0
            for h in smooth.dropFirst() {
                top = max(top, h); bottom = min(bottom, h)
                if direction >= 0, top - h >= 3 { if top > base { up += top - base }; base = top; bottom = h; direction = -1 }
                else if direction <= 0, h - bottom >= 3 { if base > bottom { down += base - bottom }; base = bottom; top = h; direction = 1 }
            }
            if direction > 0 { up += top - base } else if direction < 0 { down += base - bottom }
        }
        if heights { facts.up = up.rounded(); facts.down = down.rounded() }
        if times, moving > 0 { facts.seconds = moving.rounded() }
        return facts
    }

    /// Lässt Punkte weg, die weniger als vier Meter von der Linie abweichen (Verfahren von Douglas und Peucker). Auf Papier sieht man das nicht.
    static func simplify(_ points: [Point]) -> [Point] {
        guard points.count > 2 else { return points }
        let k = cos(points[0].lat * .pi/180), flat = points.map { (($0.lon - points[0].lon)*111_320*k, ($0.lat - points[0].lat)*111_320) }
        var keep = [Bool](repeating: false, count: points.count), open = [(0, points.count - 1)]
        keep[0] = true; keep[points.count - 1] = true
        while let (a, b) = open.popLast() {
            guard b > a + 1 else { continue }
            let (ax, ay) = flat[a], dx = flat[b].0 - ax, dy = flat[b].1 - ay, length = dx*dx + dy*dy
            var worst = 0.0, at = a
            for i in (a + 1)..<b {
                let px = flat[i].0 - ax, py = flat[i].1 - ay, t = length > 0 ? min(1, max(0, (px*dx + py*dy)/length)) : 0
                let e = pow(px - t*dx, 2) + pow(py - t*dy, 2)
                if e > worst { worst = e; at = i }
            }
            if worst > 16 { keep[at] = true; open.append((a, at)); open.append((at, b)) }
        }
        return zip(points, keep).filter(\.1).map(\.0)
    }
}

// MARK: Speichern

/// Alle Touren der App. Jede liegt als eigene Datei vor, so wie die Fotobücher.
@MainActor final class TourShelf: ObservableObject {
    static let shared = TourShelf()
    typealias Namer = @Sendable (CLLocationCoordinate2D) async throws -> String
    @Published private(set) var tours = [Tour]()
    @Published var error: String?
    /// Touren, deren Ortsnamen gerade gesucht werden.
    @Published private(set) var naming = Set<UUID>()
    private let root: URL, namer: Namer

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl").appendingPathComponent("Karten")
    }
    init(root: URL? = nil, namer: @escaping Namer = { try await PlaceBook.shared.name($0) }) {
        self.root = root ?? Self.folder.appendingPathComponent("Touren"); self.namer = namer
        var broken = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: self.root.path)) ?? [] where name.hasSuffix(".json") {
            if let tour = try? JSONDecoder().decode(Tour.self, from: Data(contentsOf: self.root.appendingPathComponent(name))) { tours.append(tour) } else { broken += 1 }
        }
        tours.sort { ($0.created, $0.id.uuidString) < ($1.created, $1.id.uuidString) }
        if broken > 0 { error = (broken == 1 ? "Eine Tour ist" : "\(broken) Touren sind") + " nicht lesbar und fehlen deshalb in der Seitenleiste. Die Dateien bleiben unverändert erhalten." }
    }
    private func file(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".json") }
    private func write(_ tour: Tour) -> Bool {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(tour).write(to: file(tour.id), options: .atomic); return true
        } catch { self.error = "Die Tour konnte nicht gespeichert werden.\n\n" + error.localizedDescription; return false }
    }
    subscript(id: UUID) -> Tour? { tours.first { $0.id == id } }
    func tour(of stage: UUID) -> Tour? { tours.first { $0.id == stage || $0.stages.contains { $0.id == stage } } }
    /// Die Kennung einer Tour steht für ihre Übersichtskarte.
    func stage(_ id: UUID) -> Stage? { if let tour = self[id] { return overview(tour) }; return tours.lazy.flatMap(\.stages).first { $0.id == id } }
    /// Gemerkt, damit nicht jedes Neuzeichnen alle Strecken durchgeht.
    private var overviews = [String: (tour: Tour, stage: Stage?)]()
    func overview(_ tour: Tour, _ format: BookFormat = BookFormat.all[0]) -> Stage? {
        let key = tour.id.uuidString + format.id
        if let known = overviews[key], known.tour == tour { return known.stage }
        let stage = tour.overview(format); overviews[key] = (tour, stage); return stage
    }

    func create(_ name: String) -> UUID? {
        let tour = Tour(name: name)
        guard write(tour) else { return nil }
        tours.append(tour); return tour.id
    }
    func change(_ id: UUID, _ edit: (inout Tour) -> Void) {
        guard let i = tours.firstIndex(where: { $0.id == id }) else { return }
        var next = tours[i]; edit(&next)
        if next != tours[i], write(next) { tours[i] = next }
    }
    func change(stage id: UUID, _ edit: (inout Stage) -> Void) {
        guard let tour = tour(of: id) else { return }
        change(tour.id) { t in if let i = t.stages.firstIndex(where: { $0.id == id }) { edit(&t.stages[i]) } }
    }
    /// Legt die Datei in den Papierkorb.
    func delete(_ id: UUID, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        do { try trash(file(id)); tours.removeAll { $0.id == id } } catch { self.error = "Die Tour konnte nicht gelöscht werden.\n\n" + error.localizedDescription }
    }

    /// Nimmt GPX-Dateien auf. Dieselbe Strecke kommt nicht doppelt hinein. Liefert die neuen Etappen.
    @discardableResult func add(_ files: [URL], to id: UUID) async -> [UUID] {
        let results = await Task.detached(priority: .userInitiated) {
            files.map { url in Result { () throws -> Stage in
                let data: Data
                do { data = try Data(contentsOf: url) } catch { throw ReviewError("„\(url.lastPathComponent)“ konnte nicht gelesen werden.") }
                return try GPX.read(data, file: url.lastPathComponent)
            } }
        }.value
        var fresh = [Stage](), problems = [String](), double = 0
        let known = self[id]?.stages ?? []
        for result in results {
            switch result {
            case .failure(let e): problems.append(e.localizedDescription)
            case .success(let s): if (known + fresh).contains(where: { $0.track == s.track }) { double += 1 } else { fresh.append(s) }
            }
        }
        // Nach Datum ordnen; ohne Uhrzeiten bleibt die Reihenfolge der Dateinamen.
        // Nummern aus den Namen zählen nur, wenn sie überall stehen und eindeutig sind.
        if !fresh.contains(where: { $0.number == 0 }), Set(fresh.map(\.number)).count == fresh.count { fresh.sort { $0.number < $1.number } }
        else { fresh = Tour.dated(fresh) ?? fresh }
        let numbers = fresh.map(\.number), taken = Set(known.map(\.number))
        if numbers.contains(0) || Set(numbers).count < numbers.count || !taken.isDisjoint(with: numbers) {
            let next = (taken.max() ?? 0) + 1
            for i in fresh.indices { fresh[i].number = next + i }
        }
        change(id) { $0.stages += fresh; $0.sort() }
        if double > 0 { problems.append(double == 1 ? "Eine Strecke war schon da und wurde übersprungen." : "\(double) Strecken waren schon da und wurden übersprungen.") }
        if !problems.isEmpty { error = problems.joined(separator: "\n") }
        return fresh.map(\.id)
    }
    /// Sucht fehlende Start- und Zielorte. Eigene Eingaben bleiben unangetastet.
    func findNames(_ id: UUID) async {
        guard naming.insert(id).inserted else { return }
        defer { naming.remove(id) }
        for stage in self[id]?.stages ?? [] {
            do {
                if stage.start.isEmpty, let spot = stage.first { let name = try await namer(spot); change(stage: stage.id) { if $0.start.isEmpty { $0.start = name } } }
                if stage.goal.isEmpty, let spot = stage.last { let name = try await namer(spot); change(stage: stage.id) { if $0.goal.isEmpty { $0.goal = name } } }
            } catch { self.error = "Die Ortsnamen konnten gerade nicht abgefragt werden. Prüfe die Internetverbindung und klicke später auf „Orte suchen“, oder trage Start und Ziel selbst ein."; return }
        }
    }

    // MARK: Für das Fotobuch
    /// Der gemeinsame Maßstab des Buchs, für alle Etappen ohne eigenen. Enthält es Etappen aus mehreren Touren, gilt der kleinste, damit alles passt.
    func scale(_ book: BookLayout, _ format: BookFormat) -> Double? {
        let ids = Set(book.pages.compactMap { $0.map?.stage })
        return ids.isEmpty ? nil : tours.filter { $0.stages.contains { ids.contains($0.id) } }.map { $0.scale(format) }.max()
    }
    func map(_ sheet: BookSheet, _ book: BookLayout, _ format: BookFormat) -> StageMap? {
        guard let map = sheet.map, let stage = self[map.stage].map({ overview($0, format) }) ?? stage(map.stage), let scale = stage.scale.map({ Tour.suited(stage, $0, format) }) ?? scale(book, format) else { return nil }
        return StageMap(stage: stage, scale: scale, format: format, spot: map.spot, style: tour(of: stage.id)?.style ?? .terrain, bare: map.bare ?? false, sign: book.signs ?? MapLettering())
    }
    func maps(_ book: BookLayout) -> [UUID: StageMap] {
        guard let format = BookFormat.find(book.format) else { return [:] }
        return Dictionary(uniqueKeysWithValues: book.pages.compactMap { p in map(p, book, format).map { (p.id, $0) } })
    }
}
