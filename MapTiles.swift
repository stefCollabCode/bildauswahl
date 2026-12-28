import CoreGraphics
import Foundation

// Kartendaten von OpenFreeMap (OpenStreetMap im Schema von OpenMapTiles): laden, merken, entschlüsseln.
// Es sind keine Bilder, sondern Linien, Flächen und Namen. Deshalb bleibt die Karte in jeder Druckgröße scharf.

struct TileKey: Hashable, Sendable { let z, x, y: Int }

struct MapTile: Sendable {
    enum Kind: Int, Sendable { case point = 1, line, area }
    struct Feature: @unchecked Sendable {
        let kind: Kind, path: CGPath, anchor: CGPoint, tags: [String: String]
        subscript(key: String) -> String { tags[key] ?? "" }
        var rank: Int { Int(tags["rank"] ?? "") ?? 99 }
    }
    /// Koordinaten laufen innerhalb der Kachel von 0 bis 1.
    var layers = [String: [Feature]]()
    static let wanted: Set<String> = ["landcover", "landuse", "park", "water", "waterway", "aeroway", "transportation", "boundary", "place", "water_name", "mountain_peak", "transportation_name"]
    private static let keys: Set<String> = ["class", "subclass", "name", "name:latin", "rank", "ele", "admin_level", "maritime", "brunnel", "ref", "intermittent", "network"]

    /// Protocol Buffers, soweit Vektorkacheln sie brauchen. Jeder Zugriff ist geprüft, weil die Daten aus dem Netz kommen.
    private struct Reader {
        let data: [UInt8]; var i: Int; let end: Int
        struct Broken: Error {}
        mutating func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard i < end else { throw Broken() }
                let b = data[i]; i += 1; value |= UInt64(b & 127) << shift
                if b < 128 { return value }
            }
            throw Broken()
        }
        mutating func bytes(_ n: UInt64) throws -> Reader {
            guard n <= UInt64(end - i) else { throw Broken() }
            defer { i += Int(n) }; return Reader(data: data, i: i, end: i + Int(n))
        }
        mutating func field() throws -> (Int, Int)? { if i >= end { return nil }; let k = try varint(); return (Int(k >> 3 & 0xFFFF), Int(k & 7)) }
        mutating func block() throws -> Reader { try bytes(varint()) }
        mutating func skip(_ wire: Int) throws { switch wire { case 0: _ = try varint(); case 1: _ = try bytes(8); case 2: _ = try block(); case 5: _ = try bytes(4); default: throw Broken() } }
        var string: String { String(decoding: data[i..<end], as: UTF8.self) }
        func number(_ count: Int) -> UInt64 { (0..<count).reduce(UInt64(0)) { $0 | UInt64(data[i + $1]) << UInt64(8*$1) } }
    }

    init() {}
    init(_ data: Data) throws {
        var r = Reader(data: [UInt8](data), i: 0, end: data.count)
        while let (f, w) = try r.field() { if f == 3, w == 2 { try layer(r.block()) } else { try r.skip(w) } }
    }
    private mutating func layer(_ source: Reader) throws {
        var r = source, name = "", raw = [Reader](), names = [String](), values = [String](), extent = 4096.0
        while let (f, w) = try r.field() {
            switch (f, w) {
            case (1, 2): name = try r.block().string
            case (2, 2): raw.append(try r.block())
            case (3, 2): names.append(try r.block().string)
            case (4, 2): values.append(try Self.value(r.block()))
            case (5, 0): extent = Double(max(1, try r.varint()))
            default: try r.skip(w)
            }
        }
        guard Self.wanted.contains(name) else { return }
        layers[name, default: []] += try raw.compactMap { try Self.feature($0, names, values, extent) }
    }
    private static func value(_ source: Reader) throws -> String {
        var r = source, result = ""
        while let (f, w) = try r.field() {
            switch (f, w) {
            case (1, 2): result = try r.block().string
            case (2, 5): result = String(Float(bitPattern: UInt32(try r.bytes(4).number(4))))
            case (3, 1): result = String(Double(bitPattern: try r.bytes(8).number(8)))
            case (4, 0): result = String(Int64(bitPattern: try r.varint()))
            case (5, 0), (7, 0): result = String(try r.varint())
            case (6, 0): let v = try r.varint(); result = String(Int64(bitPattern: v >> 1) ^ -Int64(v & 1))
            default: try r.skip(w)
            }
        }
        return result
    }
    private static func feature(_ source: Reader, _ names: [String], _ values: [String], _ extent: Double) throws -> Feature? {
        var r = source, kind: Kind?, tags = [String: String](), shape: Reader?
        while let (f, w) = try r.field() {
            switch (f, w) {
            case (2, 2):
                var t = try r.block()
                while t.i < t.end {
                    let k = Int(truncatingIfNeeded: try t.varint()), v = Int(truncatingIfNeeded: try t.varint())
                    guard names.indices.contains(k), values.indices.contains(v) else { throw Reader.Broken() }
                    if keys.contains(names[k]) { tags[names[k]] = values[v] }
                }
            case (3, 0): kind = Kind(rawValue: Int(truncatingIfNeeded: try r.varint()))
            case (4, 2): shape = try r.block()
            default: try r.skip(w)
            }
        }
        guard let kind, var g = shape else { return nil }
        func signed(_ v: UInt64) -> Int { Int(truncatingIfNeeded: Int64(bitPattern: v >> 1) ^ -Int64(v & 1)) }
        let path = CGMutablePath(); var x = 0, y = 0, points = [CGPoint](), open = false
        while g.i < g.end {
            let command = try g.varint(), count = command >> 3
            if command & 7 == 7 { if open { path.closeSubpath() }; continue }
            guard command & 7 == 1 || command & 7 == 2, count <= UInt64(g.end - g.i) else { throw Reader.Broken() }
            for _ in 0..<count {
                x = x &+ signed(try g.varint()); y = y &+ signed(try g.varint())
                let p = CGPoint(x: Double(x)/extent, y: Double(y)/extent); points.append(p)
                if command & 7 == 1 { path.move(to: p); open = true } else if open { path.addLine(to: p) }
            }
        }
        guard !points.isEmpty else { return nil }
        return Feature(kind: kind, path: path, anchor: points[points.count/2], tags: tags)
    }
}

/// Lädt Kacheln und merkt sie sich auf der Festplatte. Danach klappt alles auch ohne Internet, und die Karte sieht immer gleich aus.
/// Regeln von OpenFreeMap: höchstens 3000 Kacheln und 4 gleichzeitige Abfragen je Download, dazu eine eigene Kennung der App.
actor TileStore {
    typealias Fetch = @Sendable (URL) async throws -> Data
    static let shared = TileStore()
    static let limit = 3000
    private let folder: URL, fetch: Fetch
    private var template: String?, turn: Task<Void, Never>?
    private let decoded = NSCache<NSString, Box>()
    private final class Box { let tile: MapTile; init(_ tile: MapTile) { self.tile = tile } }

    init(folder: URL? = nil, fetch: @escaping Fetch = TileStore.web) {
        self.folder = folder ?? TourShelf.folder.appendingPathComponent("Kartendaten"); self.fetch = fetch
        decoded.countLimit = 500
    }
    static let web: Fetch = { url in
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bildauswahl-Mac/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        // Wo es nichts zu zeigen gibt, fehlt die Kachel.
        if code == 404 || code == 204 { return Data() }
        guard code == 200 else { throw URLError(.badServerResponse) }
        return data
    }
    private func file(_ k: TileKey) -> URL { folder.appendingPathComponent("\(k.z)/\(k.x)/\(k.y).pbf") }
    private func name(_ k: TileKey) -> NSString { "\(k.z)/\(k.x)/\(k.y)" as NSString }

    /// Woher Höhen kommen: freie Kacheln von Mapzen, abgelegt bei den offenen Daten von Amazon.
    private static let hills = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
    private func hill(_ k: TileKey) -> URL { folder.appendingPathComponent("Höhen/\(k.z)/\(k.x)/\(k.y).png") }

    func data(_ map: StageMap) async throws -> MapData {
        let tiles = try await tiles(map.tiles), keys = map.heightTiles
        guard !keys.isEmpty else { return MapData(tiles: tiles) }
        try await get(keys.filter { !FileManager.default.fileExists(atPath: hill($0).path) }, hills: true)
        var raw = [TileKey: Data]()
        for key in keys { raw[key] = try? Data(contentsOf: hill(key)) }
        guard raw.count == keys.count, let heights = Heights(raw) else {
            for (key, data) in raw where Heights.read(data) == nil { try? FileManager.default.removeItem(at: hill(key)) }
            throw ReviewError("Ein Teil der Karte ist beschädigt. Versuche es noch einmal, dann lädt die App ihn neu.")
        }
        return MapData(tiles: tiles, heights: heights)
    }
    func tiles(_ keys: [TileKey]) async throws -> [TileKey: MapTile] {
        guard keys.count <= Self.limit else { throw ReviewError("Für diese Karte wären zu viele Kartendaten nötig. Wähle einen kleineren Maßstab, also eine größere Zahl hinter dem Doppelpunkt.") }
        try await get(keys.filter { decoded.object(forKey: name($0)) == nil && !FileManager.default.fileExists(atPath: file($0).path) }, hills: false)
        var result = [TileKey: MapTile]()
        for key in keys {
            try Task.checkCancellation()
            if let known = decoded.object(forKey: name(key)) { result[key] = known.tile; continue }
            do {
                let tile = try MapTile(Data(contentsOf: file(key)))
                decoded.setObject(Box(tile), forKey: name(key)); result[key] = tile
            } catch {
                // Eine beschädigte Datei beim nächsten Mal neu holen.
                try? FileManager.default.removeItem(at: file(key))
                throw ReviewError("Ein Teil der Karte ist beschädigt. Versuche es noch einmal, dann lädt die App ihn neu.")
            }
        }
        return result
    }
    private func get(_ missing: [TileKey], hills: Bool) async throws {
        guard !missing.isEmpty else { return }
        // Mehrere Karten laden nacheinander, damit es zusammen nie mehr als vier Abfragen sind.
        let before = turn
        let job = Task { _ = await before?.value; try Task.checkCancellation(); try await load(missing, hills: hills) }
        turn = Task { _ = try? await job.value }
        do { try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() } }
        catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            throw ReviewError("Die Karte konnte nicht geladen werden. Prüfe die Internetverbindung und versuche es noch einmal. Karten, die du schon gesehen hast, brauchen kein Internet.")
        }
    }
    private func load(_ keys: [TileKey], hills: Bool) async throws {
        let keys = keys.filter { !FileManager.default.fileExists(atPath: (hills ? hill($0) : file($0)).path) }
        guard !keys.isEmpty else { return }
        if !hills, template == nil {
            struct Index: Decodable { let tiles: [String] }
            let index = try JSONDecoder().decode(Index.self, from: await fetch(URL(string: "https://tiles.openfreemap.org/planet")!))
            guard let found = index.tiles.first, found.hasPrefix("https://tiles.openfreemap.org/") else { throw URLError(.badServerResponse) }
            template = found
        }
        let template = hills ? Self.hills : template!, fetch = fetch
        try await withThrowingTaskGroup(of: (TileKey, Data).self) { group in
            var rest = keys[...]
            func next() {
                guard let k = rest.popFirst(), let url = URL(string: template.replacingOccurrences(of: "{z}", with: "\(k.z)").replacingOccurrences(of: "{x}", with: "\(k.x)").replacingOccurrences(of: "{y}", with: "\(k.y)")) else { return }
                group.addTask {
                    for wait in [1.0, 4] { do { return (k, try await fetch(url)) } catch { try Task.checkCancellation(); try await Task.sleep(for: .seconds(wait)) } }
                    return (k, try await fetch(url))
                }
            }
            for _ in 0..<4 { next() }
            while let (key, data) = try await group.next() {
                if hills { guard Heights.read(data) != nil else { throw URLError(.cannotDecodeContentData) } } else { _ = try MapTile(data) }
                let target = hills ? hill(key) : file(key)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
                next()
            }
        }
    }
}
