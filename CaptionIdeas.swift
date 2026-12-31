import CoreLocation
import ImageIO
import MapKit
import SwiftUI

// Vorschläge für Bildunterschriften: was laut Karte am Aufnahmeort des Fotos ist, zum Beispiel „Alte Brücke“.
// Gefragt wird Apple Karten, verschickt werden nur gerundete Koordinaten.

/// Etwas auf der Karte in der Nähe des Fotos.
struct Sight: Equatable, Sendable {
    /// `named` nennt Apple für genau diese Stelle, `sight` ist eine Sehenswürdigkeit, `nature` ein See, Berg oder eine Brücke ohne Einordnung, `minor` ein Aussichtspunkt oder Wanderziel.
    enum Kind: Sendable { case named, sight, nature, minor }
    var name: String, kind: Kind, place: CLLocationCoordinate2D? = nil
    static func == (a: Sight, b: Sight) -> Bool { a.name == b.name && a.kind == b.kind }
}

/// Wo das Foto aufgenommen wurde und, falls bekannt, wohin die Kamera zeigte.
struct Viewpoint: Sendable {
    var spot: CLLocationCoordinate2D, heading: Double? = nil
    static func read(_ url: URL) -> Viewpoint? {
        guard let c = photoCoordinates([url])[url] else { return nil }
        let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        let info = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any], gps = info?[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        return Viewpoint(spot: c, heading: gps?[kCGImagePropertyGPSImgDirection] as? Double)
    }
    /// Auf etwa zehn Meter gerundet.
    var cell: CLLocationCoordinate2D { .init(latitude: (spot.latitude*10000).rounded()/10000, longitude: (spot.longitude*10000).rounded()/10000) }
    var key: String { String(format: "%.4f,%.4f", cell.latitude, cell.longitude) }
}

enum SightFinder {
    /// Reihenfolge: was genau hier ist, dann das Nächste. Was in Blickrichtung liegt, zählt als näher.
    static func order(_ all: [Sight], from view: Viewpoint) -> [String] {
        let here = CLLocation(latitude: view.spot.latitude, longitude: view.spot.longitude)
        func score(_ s: Sight) -> Double {
            if s.kind == .named { return s.name.hasPrefix("Naturpark") ? 900 : -1 }
            guard let p = s.place else { return 5000 }
            var far = here.distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude))
            if let heading = view.heading, far > 40 {
                let off = abs((bearing(view.spot, p) - heading + 540).truncatingRemainder(dividingBy: 360) - 180)
                far *= off < 35 ? 0.4 : off > 90 ? 2 : 1
            }
            return far + (s.kind == .minor ? 400 : 0)
        }
        var seen = [String](), names = [String]()
        for (_, s) in all.map({ (score($0), $0) }).enumerated().sorted(by: { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 < $1.element.0 }).map({ $0.element }) {
            guard let name = clean(s.name) else { continue }
            let plain = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if !seen.contains(plain) { seen.append(plain); names.append(name) }
        }
        return Array(names.prefix(12))
    }
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = Double.pi/180, d = (b.longitude - a.longitude)*r
        let y = sin(d)*cos(b.latitude*r), x = cos(a.latitude*r)*sin(b.latitude*r) - sin(a.latitude*r)*cos(b.latitude*r)*cos(d)
        return (atan2(y, x)/r + 360).truncatingRemainder(dividingBy: 360)
    }
    /// Zusätze in Klammern fallen weg, nichtssagende Namen ganz.
    static func clean(_ name: String) -> String? {
        let t = name.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first, !first.isLowercase, t.count <= 60, t.rangeOfCharacter(from: .letters) != nil else { return nil }
        let empty = ["aussichtspunkt", "view point", "viewpoint", "standpunkt", "panoramablick", "toilette", "wc", "parkplatz", "spielplatz", "infotafel", "wanderparkplatz", "insel"]
        return empty.contains(t.lowercased()) ? nil : t
    }
    /// Seen, Berge und Brücken führt Apple oft ohne Einordnung, genau wie viele Firmen. Nur was nach Natur oder Bauwerk klingt, kommt durch.
    static func natural(_ name: String) -> Bool {
        name.range(of: #"(?i)(see|meer|fjord|fjorden|bucht|strand|insel|brücke|berg|gipfel|spitze|horn|kogel|joch|pass|klamm|schlucht|höhle|tal|wasserfall|fälle|quelle|gletscher|foss|fossen|vatn|vatnet|breen|tind|tinden|kirche|dom|münster|kapelle|kloster|schloss|burg|turm|tor|platz|lake|bridge|falls|beach|island)$"#, options: .regularExpression) != nil && !name.contains("GmbH")
    }

    static let apple: CaptionIdeas.Ask = { view in
        let c = view.cell
        async let named = marks(c), near = search(c)
        return try await named + near
    }
    /// Wie Apple genau diese Stelle nennt.
    private static func marks(_ c: CLLocationCoordinate2D) async throws -> [Sight] {
        do {
            let found = try await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude), preferredLocale: Locale(identifier: "de_DE"))
            guard let m = found.first else { return [] }
            return ((m.areasOfInterest ?? []) + [m.inlandWater, m.ocean].compactMap { $0 }).map { Sight(name: $0, kind: .named) }
        } catch let error as CLError where error.code == .geocodeFoundNoResult || error.code == .geocodeFoundPartialResult { return [] }
    }
    /// Apple nennt höchstens etwa 50 Ziele, die nächsten zuerst, und bremst nach etwa 50 Abfragen in der Minute. Deshalb weit suchen, aber nur selten.
    private static func search(_ c: CLLocationCoordinate2D) async throws -> [Sight] {
        // Aussichtspunkte kennt das SDK noch nicht beim Namen.
        let scenic = MKPointOfInterestCategory(rawValue: "MKPOICategoryScenicView"), minor: [MKPointOfInterestCategory], more: [MKPointOfInterestCategory]
        if #available(macOS 15, *) { minor = [scenic, .hiking]; more = [.landmark, .castle, .fortress, .nationalMonument, .planetarium] } else { minor = [scenic]; more = [] }
        let filter = MKPointOfInterestFilter(including: [.museum, .nationalPark, .park, .beach, .marina, .zoo, .aquarium, .theater, .stadium, .amusementPark] + more + minor)
        async let first = ask(c, 2000, filter), rest = ask(c, 2000, nil)
        var sights = try await first
        // In Städten reicht die Liste nicht weit. Ein Schloss oder Denkmal sieht man auch von der Brücke gegenüber.
        if sights.count >= 25, #available(macOS 15, *) { sights += try await ask(c, 1500, MKPointOfInterestFilter(including: [.castle, .fortress, .nationalMonument])) }
        return sights.map { Sight(name: $0.0, kind: $0.1.map(minor.contains) == true ? .minor : .sight, place: $0.2) }
            + (try await rest).filter { $0.1 == nil && natural($0.0) }.map { Sight(name: $0.0, kind: .nature, place: $0.2) }
    }
    private static func ask(_ c: CLLocationCoordinate2D, _ radius: Double, _ filter: MKPointOfInterestFilter?) async throws -> [(String, MKPointOfInterestCategory?, CLLocationCoordinate2D)] {
        let request = MKLocalPointsOfInterestRequest(center: c, radius: radius)
        if let filter { request.pointOfInterestFilter = filter }
        do { return try await MKLocalSearch(request: request).start().mapItems.compactMap { i in i.name.map { ($0, i.pointOfInterestCategory, i.placemark.coordinate) } } }
        catch let error as MKError where error.code == .placemarkNotFound { return [] }
    }
}

@MainActor final class CaptionIdeas: ObservableObject {
    static let shared = CaptionIdeas()
    enum State: Equatable { case busy, ready([String]), nowhere, failed }
    typealias Ask = @Sendable (Viewpoint) async throws -> [Sight]

    @Published private(set) var states = [URL: State]()
    /// Schon gefragte Stellen. Fotos vom selben Fleck teilen sich eine Abfrage.
    private var known = [String: [Sight]]()
    private let ask: Ask
    init(ask: @escaping Ask = SightFinder.apple) { self.ask = ask }

    /// Der Ort wird jedes Mal neu gelesen, weil er sich festlegen lässt.
    func find(_ url: URL) async {
        // Eine abgebrochene Suche zum selben Foto räumt noch auf.
        while states[url] == .busy { do { try await Task.sleep(for: .seconds(0.1)) } catch { return } }
        let before = states[url]
        let view = await Loading.run(url) { Viewpoint.read(url) }
        if Task.isCancelled { return }
        guard let view else { states[url] = .nowhere; return }
        if known[view.key] == nil {
            states[url] = .busy
            do { let all = try await ask(view); try Task.checkCancellation(); known[view.key] = all }
            catch { states[url] = Task.isCancelled ? before : .failed; return }
        }
        states[url] = .ready(SightFinder.order(known[view.key] ?? [], from: view))
    }
}

/// Steht unter dem Textfeld eines Fotos. Ist das Feld leer, kommen die Vorschläge von selbst, sonst auf Klick.
struct CaptionIdeasView: View {
    let file: URL, text: String, choose: (String) -> Void
    @ObservedObject var ideas = CaptionIdeas.shared
    @ObservedObject var places = PlaceNames.shared
    @State private var wanted = false
    @State private var from = 0
    @State private var again = 0
    private struct Turn: Hashable { let file: URL, open: Bool, again: Int, round: Int }
    var body: some View {
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, open = blank || wanted
        VStack(alignment: .leading, spacing: 6) {
            if open {
                HStack {
                    PanelPart("Vorschläge vom Aufnahmeort"); Spacer()
                    if case .ready(let all) = ideas.states[file], all.count > 3 { Button("Weitere") { from = from + 3 < all.count ? from + 3 : 0 }.controlSize(.small).help("Mehr aus der Umgebung") }
                }
                switch ideas.states[file] {
                case .ready(let all) where all.isEmpty: PanelNote("Auf der Karte steht hier nichts Besonderes.")
                case .ready(let all):
                    ForEach(all.dropFirst(from < all.count ? from : 0).prefix(3), id: \.self) { idea in
                        Button { wanted = false; choose(idea) } label: { Text(idea).lineLimit(2).multilineTextAlignment(.leading).padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }
                            .buttonStyle(.plain).help(blank ? "Diesen Text unter das Foto schreiben" : "Deinen Text durch diesen ersetzen")
                    }
                    PanelNote("Von Apple Karten. Dafür gehen die Koordinaten an Apple, das Foto nicht.")
                case .nowhere: PanelNote("Zu diesem Foto ist die genaue Stelle nicht bekannt. Mit „Ort und Datum festlegen …“ übernimmst du sie von einem anderen Foto.")
                case .failed:
                    PanelNote("Apple Karten antwortet gerade nicht. Versuch es in einer Minute noch einmal.")
                    Button("Noch einmal versuchen") { again += 1 }.controlSize(.small)
                default: HStack(spacing: 6) { ProgressView().controlSize(.small); PanelNote("Die Karte wird gefragt …") }
                }
            } else {
                Button { wanted = true } label: { Label("Vorschläge vom Aufnahmeort", systemImage: "mappin.and.ellipse") }.help("Zeigt, was laut Karte an dieser Stelle ist")
            }
        }
        .task(id: Turn(file: file, open: open, again: again, round: places.round)) {
            guard open else { return }
            // Beim schnellen Durchklicken nicht für jedes Foto fragen.
            do { try await Task.sleep(for: .seconds(0.3)) } catch { return }
            await ideas.find(file)
        }
    }
}
