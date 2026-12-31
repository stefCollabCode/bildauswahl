import CoreLocation
import MapKit
import SwiftUI

// Vorschläge für Bildunterschriften: was laut Karte am Aufnahmeort des Fotos ist, zum Beispiel „Alte Brücke“.
// Gefragt wird Apple Karten, verschickt werden nur gerundete Koordinaten.

/// Etwas auf der Karte an der Stelle des Fotos.
struct Sight: Equatable, Sendable {
    /// `named` nennt Apple für genau diese Stelle, `sight` ist eine Sehenswürdigkeit, `nature` ein See, Berg oder eine Brücke ohne Einordnung. Dazu Campingplätze und Cafés.
    enum Kind: Sendable { case named, sight, nature, camp, cafe }
    var name: String, kind: Kind, place: CLLocationCoordinate2D? = nil
    static func == (a: Sight, b: Sight) -> Bool { a.name == b.name && a.kind == b.kind }
    /// Nur was unmittelbar beim Foto liegt, in Metern. Der Name eines Sees oder Bergs steht auf der Karte oft etwas daneben, und ein Campingplatz ist groß.
    var reach: Double { switch kind { case .camp: 300; case .nature: 200; default: 100 } }
}

enum SightFinder {
    /// Auf etwa zehn Meter gerundet.
    static func cell(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D { .init(latitude: (c.latitude*10000).rounded()/10000, longitude: (c.longitude*10000).rounded()/10000) }
    static func key(_ c: CLLocationCoordinate2D) -> String { String(format: "%.4f,%.4f", cell(c).latitude, cell(c).longitude) }
    /// Zuerst, was genau hier ist, dann der nächste Campingplatz und das nächste Café, danach alles nach Entfernung. Weiter Entferntes fällt weg.
    static func order(_ all: [Sight], from spot: CLLocationCoordinate2D) -> [String] {
        let here = CLLocation(latitude: spot.latitude, longitude: spot.longitude)
        let near = all.compactMap { s -> (Double, Sight)? in
            // Ein Naturpark ist zu groß für „genau hier“.
            if s.kind == .named { return s.name.hasPrefix("Naturpark") ? nil : (-1, s) }
            guard let p = s.place else { return nil }
            let far = here.distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude))
            return far <= s.reach ? (far, s) : nil
        }
        var sorted = near.enumerated().sorted { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 < $1.element.0 }.map { $0.element.1 }
        // Beide stehen gleich bei den ersten drei Vorschlägen, sonst gingen sie in der Stadt unter.
        var place = sorted.first?.kind == .named ? 1 : 0
        for kind in [Sight.Kind.camp, .cafe] { if let i = sorted.firstIndex(where: { $0.kind == kind }) { sorted.insert(sorted.remove(at: i), at: place); place += 1 } }
        var seen = Set<String>(), names = [String]()
        for s in sorted {
            // Cafés schreiben sich oft klein.
            guard let name = clean(s.name, small: s.kind == .cafe || s.kind == .camp) else { continue }
            if seen.insert(name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)).inserted { names.append(name) }
        }
        return Array(names.prefix(15))
    }
    /// Zusätze in Klammern fallen weg, nichtssagende Namen ganz.
    static func clean(_ name: String, small: Bool = false) -> String? {
        let t = name.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first, small || !first.isLowercase, t.count <= 60, t.rangeOfCharacter(from: .letters) != nil else { return nil }
        let empty = ["aussichtspunkt", "view point", "viewpoint", "standpunkt", "panoramablick", "toilette", "wc", "parkplatz", "spielplatz", "infotafel", "wanderparkplatz", "insel"]
        return empty.contains(t.lowercased()) ? nil : t
    }
    /// Seen, Berge und Brücken führt Apple oft ohne Einordnung, genau wie viele Firmen. Nur was nach Natur oder Bauwerk klingt, kommt durch.
    static func natural(_ name: String) -> Bool {
        name.range(of: #"(?i)(see|meer|fjord|fjorden|bucht|strand|insel|brücke|berg|gipfel|spitze|horn|kogel|joch|pass|klamm|schlucht|höhle|tal|wasserfall|fälle|quelle|gletscher|foss|fossen|vatn|vatnet|breen|tind|tinden|kirche|dom|münster|kapelle|kloster|schloss|burg|turm|tor|platz|lake|bridge|falls|beach|island)$"#, options: .regularExpression) != nil && !name.contains("GmbH")
    }

    static let apple: CaptionIdeas.Ask = { spot in
        let c = SightFinder.cell(spot)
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
    private static func search(_ c: CLLocationCoordinate2D) async throws -> [Sight] {
        // Aussichtspunkte kennt das SDK noch nicht beim Namen.
        var kinds: [MKPointOfInterestCategory] = [.museum, .nationalPark, .park, .beach, .marina, .zoo, .aquarium, .theater, .stadium, .amusementPark, MKPointOfInterestCategory(rawValue: "MKPOICategoryScenicView")]
        if #available(macOS 15, *) { kinds += [.landmark, .castle, .fortress, .nationalMonument, .planetarium] }
        let filter = MKPointOfInterestFilter(including: kinds)
        // Apple lässt am Rand des Umkreises manches weg. Deshalb weiter fragen, `order` misst dann selbst nach.
        async let sights = ask(c, 300, filter), rest = ask(c, 600, nil), stops = stops(c)
        return try await sights.map { Sight(name: $0.0, kind: .sight, place: $0.2) } + rest.filter { $0.1 == nil && natural($0.0) }.map { Sight(name: $0.0, kind: .nature, place: $0.2) } + stops
    }
    /// Eigene Abfrage, damit sie zwischen den Sehenswürdigkeiten nicht fehlen.
    private static func stops(_ c: CLLocationCoordinate2D) async throws -> [Sight] {
        var camps: [MKPointOfInterestCategory] = [.campground]
        if #available(macOS 15, *) { camps.append(.rvPark) }
        return try await ask(c, 900, MKPointOfInterestFilter(including: camps + [.cafe])).map { Sight(name: $0.0, kind: $0.1 == .cafe ? .cafe : .camp, place: $0.2) }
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
    typealias Ask = @Sendable (CLLocationCoordinate2D) async throws -> [Sight]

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
        let spot = await Loading.run(url) { photoCoordinates([url])[url] }
        if Task.isCancelled { return }
        guard let spot else { states[url] = .nowhere; return }
        let key = SightFinder.key(spot)
        if known[key] == nil {
            states[url] = .busy
            do { let all = try await ask(spot); try Task.checkCancellation(); known[key] = all }
            catch { states[url] = Task.isCancelled ? before : .failed; return }
        }
        states[url] = .ready(SightFinder.order(known[key] ?? [], from: spot))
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
                    if case .ready(let all) = ideas.states[file], all.count > 3 { Button("Weitere") { from = from + 3 < all.count ? from + 3 : 0 }.controlSize(.small).help("Mehr von dieser Stelle") }
                }
                switch ideas.states[file] {
                case .ready(let all) where all.isEmpty: PanelNote("Apple Karten nennt an dieser Stelle nichts. Sieh in Google Maps nach.")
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
            Button { MapService.google.show(file) } label: { Label("In Google Maps ansehen", systemImage: "map") }.help("Öffnet die Stelle des Fotos im Browser. Dafür gehen die Koordinaten an Google.")
        }
        .task(id: Turn(file: file, open: open, again: again, round: places.round)) {
            guard open else { return }
            // Beim schnellen Durchklicken nicht für jedes Foto fragen.
            do { try await Task.sleep(for: .seconds(0.3)) } catch { return }
            await ideas.find(file)
        }
    }
}
