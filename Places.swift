import AppKit
import CoreLocation
import CoreText
import ImageIO
import Network
import SwiftUI

// Ortsnamen für den Export: Koordinaten lesen, bei Apple nachschlagen, ins Bild schreiben.

/// Aufnahmeort aus der Bilddatei, falls einer gespeichert ist.
func photoCoordinate(_ url: URL) -> CLLocationCoordinate2D? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let gps = info[kCGImagePropertyGPSDictionary] as? [CFString: Any],
          let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double else { return nil }
    let south = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S"
    let west = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W"
    return usable(south ? -abs(lat) : lat, west ? -abs(lon) : lon)
}
/// 0/0 schreiben manche Kameras, wenn sie den Ort nicht kennen.
private func usable(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D? {
    let c = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    return CLLocationCoordinate2DIsValid(c) && !(abs(lat) < 0.0001 && abs(lon) < 0.0001) ? c : nil
}
/// Der beim Import gemerkte Ort geht vor, weil er auch in der Fotos-App ergänzte Orte kennt. Noch davor kommt ein selbst übernommener.
func photoCoordinates(_ photos: [URL], notes: PhotoNotes? = .shared) -> [URL: CLLocationCoordinate2D] {
    var imported = [URL: [String: [Double]]]()
    var result = [URL: CLLocationCoordinate2D]()
    for photo in Set(photos) {
        if Task.isCancelled { break }
        if let p = notes?[photo]?.spot, p.count == 2, let c = usable(p[0], p[1]) { result[photo] = c; continue }
        let folder = photo.deletingLastPathComponent()
        if imported[folder] == nil {
            imported[folder] = Dictionary((ImportIndex.load(folder)?.items.values.compactMap { i in i.place.map { (i.file, $0) } }) ?? [], uniquingKeysWith: { a, _ in a })
        }
        if let p = imported[folder]?[photo.lastPathComponent], p.count == 2, let c = usable(p[0], p[1]) { result[photo] = c }
        else { result[photo] = photoCoordinate(photo) }
    }
    return result
}

/// Kartendienste, die den Aufnahmeort eines Fotos zeigen können.
enum MapService: String, CaseIterable, Sendable {
    case google = "Google Maps", apple = "Apple Karten"
    func link(_ c: CLLocationCoordinate2D) -> URL {
        // Ohne Angabe einer Sprache schreibt format immer einen Punkt, wie ihn beide Dienste erwarten.
        let spot = String(format: "%.6f,%.6f", c.latitude, c.longitude)
        return switch self {
        case .google: URL(string: "https://www.google.com/maps/search/?api=1&query=" + spot)!
        case .apple: URL(string: "maps://?ll=\(spot)&q=Aufnahmeort")!
        }
    }
    /// Öffnet den Aufnahmeort. Fehlt er, steht da, warum.
    @MainActor func show(_ url: URL) {
        Task { @MainActor in
            if let spot = await Task.detached(operation: { photoCoordinates([url])[url] }).value { NSWorkspace.shared.open(link(spot)); return }
            let alert = NSAlert(), there = FileManager.default.fileExists(atPath: url.path)
            alert.messageText = there ? "Kein Aufnahmeort gespeichert" : "Foto nicht gefunden"
            alert.informativeText = there ? "In „\(url.lastPathComponent)“ steht nicht, wo das Foto aufgenommen wurde. Oft hilft ein anderes Foto vom selben Tag." : "„\(url.lastPathComponent)“ liegt nicht mehr an seinem Platz."
            alert.runModal()
        }
    }
}

/// Menüpunkt, der den Aufnahmeort in Google Maps oder Apple Karten öffnet. Erst der Klick liest den Ort und gibt ihn weiter.
struct PhotoMapMenu: View {
    let url: URL
    var body: some View {
        Menu("Auf der Karte zeigen") {
            ForEach(MapService.allCases, id: \.self) { service in Button(service.rawValue) { service.show(url) } }
        }
    }
}

struct Place: Codable, Hashable, Sendable {
    var name = "", country = "", code = ""
    /// Im eigenen Land nur der Ort, sonst mit Land.
    func text(home: String) -> String {
        if name.isEmpty { return country }
        return code == home ? name : text(country: true)
    }
    /// Für das Fotobuch: das Land nur auf Wunsch. Ohne Ortsnamen bleibt der Text dann leer.
    func text(country on: Bool) -> String {
        guard on, !country.isEmpty, name != country else { return name }
        return name.isEmpty ? country : name + ", " + country
    }
    static var home: String { Locale.current.region?.identifier ?? "DE" }
}

/// Schlägt Orte nach und merkt sie sich, damit jeder Ort nur einmal abgefragt wird.
actor PlaceBook {
    typealias Lookup = @Sendable (CLLocationCoordinate2D) async throws -> Place
    static let shared = PlaceBook()
    private let file: URL, lookup: Lookup, waits: [Double], pause: Double
    private var known = [String: Place]()
    private var asked = [Date]()

    init(file: URL? = nil, waits: [Double] = [8, 25], pause: Double = 1.2, lookup: @escaping Lookup = PlaceBook.apple) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl").appendingPathComponent("Orte.json")
        self.waits = waits; self.pause = pause; self.lookup = lookup
        known = (try? Data(contentsOf: self.file)).flatMap { try? JSONDecoder().decode([String: Place].self, from: $0) } ?? [:]
    }

    /// Bilder im Umkreis von wenigen hundert Metern teilen sich eine Abfrage.
    private static func cell(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        .init(latitude: (c.latitude*200).rounded()/200, longitude: (c.longitude*200).rounded()/200)
    }
    private static func key(_ c: CLLocationCoordinate2D) -> String { String(format: "%.3f,%.3f", c.latitude, c.longitude) }

    func names(_ spots: [URL: CLLocationCoordinate2D], home: String = Place.home,
               progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> [URL: String] {
        try await places(spots, progress: progress).mapValues { $0.text(home: home) }.filter { !$0.value.isEmpty }
    }
    /// Ort und Land getrennt, nur für Fotos, zu denen etwas gefunden wurde.
    func places(_ spots: [URL: CLLocationCoordinate2D], progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> [URL: Place] {
        var open = [String: CLLocationCoordinate2D]()
        for spot in spots.values { let c = Self.cell(spot); if known[Self.key(c)] == nil { open[Self.key(c)] = c } }
        defer { save() }
        for (n, (key, spot)) in open.sorted(by: { $0.key < $1.key }).enumerated() {
            progress(n, open.count)
            known[key] = try await ask(spot)
            if n % 10 == 9 { save() }
        }
        progress(open.count, open.count)
        return spots.compactMapValues { known[Self.key(Self.cell($0))] }.filter { $0.value != Place() }
    }
    /// Orte von Fotos. Selbst festgelegte gehen vor und werden nicht abgefragt.
    nonisolated func places(of photos: [URL], notes: PhotoNotes = .shared, progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> [URL: Place] {
        var own = [URL: Place]()
        for photo in photos { if let place = notes[photo]?.place { own[photo] = place } }
        return try await places(photoCoordinates(photos.filter { own[$0] == nil }), progress: progress).merging(own) { _, new in new }
    }
    /// Orte, soweit schon bekannt. Fragt nicht im Internet nach.
    func recall(_ spots: [URL: CLLocationCoordinate2D]) -> [URL: Place] {
        spots.compactMapValues { known[Self.key(Self.cell($0))] }.filter { $0.value != Place() }
    }
    /// Der schon einmal gefundene Ort mit diesem Namen, wenn es nur einen gibt.
    func known(_ name: String) -> Place? {
        let found = Set(known.values.filter { $0.name.compare(name, options: .caseInsensitive) == .orderedSame })
        return found.count == 1 ? found.first : nil
    }
    /// Nur der Ortsname ohne Land, für Start und Ziel einer Etappe.
    func name(_ spot: CLLocationCoordinate2D) async throws -> String {
        let c = Self.cell(spot), key = Self.key(c)
        if known[key] == nil { known[key] = try await ask(c); save() }
        return known[key]?.name ?? ""
    }
    private func ask(_ spot: CLLocationCoordinate2D) async throws -> Place {
        for wait in waits + [nil] {
            try Task.checkCancellation()
            // Apple bremst, wenn viele Abfragen schnell hintereinander kommen.
            asked.removeAll { $0.timeIntervalSinceNow < -60 }
            if asked.count >= 30 { try await Task.sleep(for: .seconds(pause)) }
            asked.append(Date())
            do { return try await lookup(spot) } catch {
                try Task.checkCancellation()
                if let code = (error as? CLError)?.code, code == .geocodeFoundNoResult || code == .geocodeFoundPartialResult { return Place() }
                guard let wait, await Self.online() else { break }
                try await Task.sleep(for: .seconds(wait))
            }
        }
        throw ReviewError("Die Ortsnamen konnten gerade nicht abgefragt werden, deshalb wurde nichts exportiert. Prüfe die Internetverbindung und versuche es in ein paar Minuten noch einmal. Schon gefundene Orte sind gemerkt. Ohne das Häkchen für den Ort klappt der Export auch ohne Internet.")
    }
    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(known).write(to: file, options: .atomic)
    }
    private static func online() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        return await withCheckedContinuation { done in
            // Die erste Meldung kommt sofort; weitere darf die Continuation nicht bekommen.
            monitor.pathUpdateHandler = { path in monitor.pathUpdateHandler = nil; done.resume(returning: path.status == .satisfied) }
            monitor.start(queue: DispatchQueue(label: "bildauswahl.netz"))
        }
    }
    static let apple: Lookup = { spot in
        let coder = CLGeocoder()
        let marks = try await withTaskCancellationHandler {
            try await coder.reverseGeocodeLocation(CLLocation(latitude: spot.latitude, longitude: spot.longitude), preferredLocale: Locale(identifier: "de_DE"))
        } onCancel: { coder.cancelGeocode() }
        guard let mark = marks.first else { return Place() }
        return Place(name: mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea ?? mark.inlandWater ?? mark.ocean ?? "",
                     country: mark.country ?? "", code: mark.isoCountryCode ?? "")
    }
}

/// Schreibt den Ort unten rechts ins Bild. Die Schrift entspricht 10 Punkt, wenn die lange Seite 20 cm misst.
func labeled(_ image: CGImage, _ text: String) -> CGImage? {
    let w = Double(image.width), h = Double(image.height)
    let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
    let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    guard let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue) else { return nil }
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var size = max(w, h) * (10/72*2.54)/20
    func line() -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white]))
    }
    // Lange Namen in schmalen Bildern werden kleiner, damit nichts abgeschnitten ist.
    let room = w - 2.4*size, wide = CTLineGetTypographicBounds(line(), nil, nil, nil)
    if wide > room { size *= max(room, 1)/wide }
    let final = line()
    c.setShadow(offset: CGSize(width: 0, height: -size*0.05), blur: size*0.35, color: CGColor(gray: 0, alpha: 0.85))
    c.textPosition = CGPoint(x: w - CTLineGetTypographicBounds(final, nil, nil, nil) - size*1.2, y: size*1.2)
    CTLineDraw(final, c)
    return c.makeImage()
}

/// Häkchen im Export-Fenster.
struct ExportOptions: View {
    static let key = "exportPlaces"
    @AppStorage(Self.key) private var places = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Ort ins Foto schreiben (unten rechts)", isOn: $places)
                .onChange(of: places) { PlaceNames.shared.reset() }
            Text("Nur in die Kopien. Für die Ortsnamen gehen die Koordinaten der Fotos an Apple, die Fotos selbst nicht.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
        }.frame(width: 380, alignment: .leading).padding(12)
    }
}

/// Ortsnamen für die Anzeige in der App. Fragt nur nach Bildern, die gerade zu sehen sind.
@MainActor final class PlaceNames: ObservableObject {
    static let shared = PlaceNames(book: .shared)
    @Published private(set) var names = [URL: String]()
    /// Dasselbe mit Ort und Land getrennt.
    private(set) var places = [URL: Place]()
    @Published private(set) var problem = false
    /// Ändert sich beim Zurücksetzen, damit sichtbare Bilder neu fragen.
    @Published private(set) var round = 0
    private let book: PlaceBook, retry: Double
    private var done = Set<URL>(), queue = [URL](), worker: Task<Void, Never>?
    init(book: PlaceBook, retry: Double = 30) { self.book = book; self.retry = retry }

    func want(_ url: URL) {
        guard !done.contains(url), !queue.contains(url) else { return }
        queue.append(url)
        if worker == nil { worker = Task { await work() } }
    }
    func drop(_ url: URL) { queue.removeAll { $0 == url } }
    /// Der Ort ist geklärt, auch wenn das Foto keinen hat.
    func knows(_ url: URL) -> Bool { done.contains(url) }
    /// Fragt für ein Foto neu, nachdem sein Ort festgelegt wurde.
    func renew(_ url: URL) {
        for u in done.union([url]) where u.standardizedFileURL.path == url.standardizedFileURL.path { done.remove(u); names[u] = nil; places[u] = nil }
        round += 1
    }
    func reset() {
        worker?.cancel(); worker = nil
        names = [:]; places = [:]; done = []; queue = []; problem = false; round += 1
    }
    private func work() async {
        // Zuletzt gezeigte Bilder zuerst, damit beim Blättern das sichtbare nicht warten muss.
        while let url = queue.last {
            let own = PhotoNotes.shared[url]?.place, asked = round
            let spot = own != nil ? nil : await Loading.run(url) { photoCoordinates([url])[url] }
            if Task.isCancelled { return }
            do {
                let found = own == nil ? try await book.places(spot.map { [url: $0] } ?? [:])[url] : nil, place = own ?? found
                if Task.isCancelled { return }
                // Zwischendurch wurde ein Ort festgelegt: noch einmal ansehen.
                if asked != round, PhotoNotes.shared[url]?.place != own { continue }
                done.insert(url); drop(url)
                // Auch ohne Ort melden, damit Buchseiten nicht weiter auf ihn warten.
                places[url] = place
                if let name = place?.text(home: Place.home), !name.isEmpty { names[url] = name } else { objectWillChange.send() }
                if problem { problem = false }
            } catch {
                if Task.isCancelled { return }
                problem = true
                try? await Task.sleep(for: .seconds(retry))
                if Task.isCancelled { return }
            }
        }
        worker = nil
    }
}

/// Der Ort auf dem angezeigten Bild, so groß wie später in der Kopie. In kleinen Vorschauen bleibt er lesbar.
struct PlaceLabel: View {
    let url: URL
    let long: Double
    @ObservedObject var places = PlaceNames.shared
    var body: some View {
        let size = max(10, long * (10/72*2.54)/20)
        Text(places.names[url] ?? "").font(.system(size: size, weight: .medium)).foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.3)
            .shadow(color: .black.opacity(0.85), radius: size*0.18, y: size*0.05)
            .padding(.horizontal, size*1.2).padding(.bottom, size*0.95)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .allowsHitTesting(false)
            .task(id: "\(places.round)|\(url.path)") { places.want(url) }
            .onDisappear { places.drop(url) }
    }
}
