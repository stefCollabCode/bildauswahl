import CoreLocation
import CryptoKit
import SwiftUI

// Selbst festgelegter Ort und selbst festgelegtes Aufnahmedatum. Die Fotodatei bleibt unverändert, die App merkt sich nur die Angaben.

struct PhotoNote: Codable, Equatable, Sendable {
    var place: Place?
    /// Breite und Länge, wenn der Ort von einem anderen Foto übernommen wurde.
    var spot: [Double]?
    /// Uhrzeit vor Ort, geschrieben wie in Fotodateien. So bleibt sie auch in einer anderen Zeitzone gleich.
    var taken: String?
    var isEmpty: Bool { place == nil && taken == nil }
    var date: Date? {
        get { taken.flatMap { exifDates.date(from: $0) } }
        set { taken = newValue.map { exifDates.string(from: $0) } }
    }
}

/// Eine Datei je Fotoordner, wie bei den Bearbeitungen. Darf auch im Hintergrund gelesen werden.
final class PhotoNotes: @unchecked Sendable {
    static let shared = PhotoNotes()
    private let root: URL, lock = NSLock()
    private var folders = [String: [String: PhotoNote]]()
    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl").appendingPathComponent("Fotoangaben")
    }
    private func file(_ folder: String) -> URL {
        root.appendingPathComponent(SHA256.hash(data: Data(folder.utf8)).map { String(format: "%02x", $0) }.joined() + ".json")
    }
    private static func folder(_ url: URL) -> String { url.deletingLastPathComponent().standardizedFileURL.path }
    private func read(_ folder: String) throws -> [String: PhotoNote] {
        if let known = folders[folder] { return known }
        let file = file(folder)
        let found = FileManager.default.fileExists(atPath: file.path) ? try JSONDecoder().decode([String: PhotoNote].self, from: Data(contentsOf: file)) : [:]
        folders[folder] = found
        return found
    }
    subscript(_ url: URL) -> PhotoNote? { lock.withLock { (try? read(Self.folder(url)))?[url.lastPathComponent] } }
    func set(_ url: URL, _ note: PhotoNote?) throws {
        try lock.withLock {
            let folder = Self.folder(url)
            // Eine unlesbare Datei wird nicht überschrieben, sonst wären die anderen Angaben des Ordners verloren.
            var next = try read(folder); next[url.lastPathComponent] = note.flatMap { $0.isEmpty ? nil : $0 }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file(folder), options: .atomic)
            folders[folder] = next
        }
    }
    /// Übernimmt die Angaben für einen umbenannten Ordner. Die alten bleiben bis `forget` liegen.
    func copy(_ old: URL, to new: URL) throws {
        try lock.withLock {
            let from = file(old.standardizedFileURL.path), to = file(new.standardizedFileURL.path)
            folders[new.standardizedFileURL.path] = nil
            guard FileManager.default.fileExists(atPath: from.path) else { try? FileManager.default.removeItem(at: to); return }
            try Data(contentsOf: from).write(to: to, options: .atomic)
        }
    }
    func forget(_ old: URL) {
        lock.withLock { let path = old.standardizedFileURL.path; try? FileManager.default.removeItem(at: file(path)); folders[path] = nil }
    }
}

extension Place {
    /// Aus getippten Angaben. Das Länderkürzel sorgt dafür, dass der Ort wie ein nachgeschlagener behandelt wird.
    static func typed(_ name: String, _ country: String) -> Place? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), country = country.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty || !country.isEmpty else { return nil }
        let german = Locale(identifier: "de_DE")
        let code = Locale.Region.isoRegions.first { r in r.identifier.count == 2 && german.localizedString(forRegionCode: r.identifier)?.compare(country, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.identifier
        return Place(name: name, country: code.flatMap { german.localizedString(forRegionCode: $0) } ?? country, code: code ?? "")
    }
}

/// Welches Foto Angaben bekommt und welche Fotos davor und danach liegen, das nächste zuerst.
struct PhotoNoteRequest: Identifiable {
    let id = UUID(), url: URL
    var before = [URL](), after = [URL]()
    init(_ url: URL, in photos: [URL]) {
        self.url = url
        guard let i = photos.firstIndex(of: url) else { return }
        before = Array(photos[..<i].reversed().prefix(20)); after = Array(photos[(i + 1)...].prefix(20))
    }
}

/// Was im Fenster gerade eingetragen ist.
struct PhotoNoteDraft {
    var name = "", country = "", date = Date(), dated = false
    /// Der Ort beim Öffnen und das Datum aus der Datei.
    private(set) var old = Place(), own: Date?
    private var first: Date?
    /// Der übernommene Ort. Er gilt nur, solange der Text danach nicht geändert wurde.
    private var taken: (place: Place, spot: [Double]?)?
    init() {}
    init(place: Place?, date: Date?, own: Date?) {
        old = place ?? Place(); name = old.name; country = old.country
        self.own = own; first = date; dated = date != nil; if let date { self.date = date }
    }
    mutating func use(_ place: Place, _ spot: CLLocationCoordinate2D?) { name = place.name; country = place.country; taken = (place, spot.map { [$0.latitude, $0.longitude] }) }
    /// Nur was geändert wurde, wird festgelegt. Alles andere kommt weiter aus der Datei.
    func note(from base: PhotoNote?) -> PhotoNote {
        var note = base ?? PhotoNote()
        if let taken, taken.place.name == name, taken.place.country == country { note.place = taken.place; note.spot = taken.spot }
        else if name != old.name || country != old.country { note.place = Place.typed(name, country); note.spot = nil }
        if own == nil, !dated { note.taken = nil } else if dated || own != nil, date != first { note.date = date == own ? nil : date }
        return note
    }
}

/// Fenster „Ort und Datum festlegen“.
struct PhotoNotePanel: View {
    let request: PhotoNoteRequest
    var notes = PhotoNotes.shared, book = PlaceBook.shared
    /// Nach dem Sichern, damit alle Ansichten neu lesen.
    let saved: (URL) -> Void, close: () -> Void
    /// Ein Nachbarfoto, von dem sich etwas übernehmen lässt.
    private struct Model { let url: URL, date: Date?, spot: CLLocationCoordinate2D?, place: Place? }
    @State private var draft = PhotoNoteDraft()
    @State private var located = false
    @State private var before: Model?
    @State private var after: Model?
    @State private var ready = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ort und Datum festlegen").font(.title2.bold())
            Text(request.url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow { Text("Ort"); TextField("Ort", text: $draft.name, prompt: Text(located && draft.old.name.isEmpty ? "Steht im Foto" : "zum Beispiel Hovden")).labelsHidden() }
                GridRow { Text("Land"); TextField("Land", text: $draft.country, prompt: Text(located && draft.old.name.isEmpty ? "Steht im Foto" : "zum Beispiel Norwegen")).labelsHidden() }
                GridRow {
                    Text("Aufnahme")
                    HStack {
                        // Hat das Foto selbst ein Datum, lässt es sich ändern, aber nicht wegnehmen.
                        if draft.own == nil { Toggle("Datum festlegen", isOn: $draft.dated).labelsHidden().toggleStyle(.checkbox) }
                        if draft.dated || draft.own != nil { DatePicker("Aufnahme", selection: $draft.date, displayedComponents: [.date, .hourAndMinute]).labelsHidden() }
                        else { Text("Kein Datum").foregroundStyle(.secondary) }
                    }
                }
            }.textFieldStyle(.roundedBorder)
            if before != nil || after != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(draft.own == nil ? "Ort und Datum übernehmen:" : "Ort übernehmen:").font(.callout).foregroundStyle(.secondary)
                    if let before { button("Vom Foto davor", before) }
                    if let after { button("Vom Foto danach", after) }
                }
            }
            if let message { Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            Text("Deine Fotodatei bleibt unverändert, die App merkt sich die Angaben. Kennt sie den Ortsnamen eines Nachbarfotos noch nicht, fragt sie ihn beim Übernehmen bei Apple ab.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if notes[request.url] != nil { Button("Zurücksetzen") { store(nil) }.help("Wieder die Angaben aus der Fotodatei verwenden") }
                Spacer()
                Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                Button("Sichern", action: save).keyboardShortcut(.defaultAction).disabled(!ready || busy)
            }
        }.padding(24).frame(width: 460).environment(\.locale, Locale(identifier: "de_DE")).task { await load() }
    }
    private func button(_ title: String, _ model: Model) -> some View {
        let facts = [model.date?.formatted(.dateTime.day().month(.wide).hour().minute().locale(Locale(identifier: "de_DE"))), model.place?.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return Button { adopt(model) } label: { Text(facts.isEmpty ? title : "\(title) (\(facts))").lineLimit(1) }.disabled(busy).help(model.url.lastPathComponent)
    }
    private func load() async {
        let url = request.url, notes = notes
        func models(_ urls: [URL]) async -> Model? {
            let found = await Task.detached { () -> (URL, Date?, CLLocationCoordinate2D?)? in
                for u in urls where !Loading.isRemote(u) {
                    let date = captureDate(u), spot = photoCoordinates([u], notes: notes)[u]
                    if date != nil || spot != nil || notes[u]?.place != nil { return (u, date, spot) }
                }
                return nil
            }.value
            guard let (u, date, spot) = found else { return nil }
            var place = notes[u]?.place
            if place == nil, let spot { place = await book.recall([u: spot])[u] }
            return Model(url: u, date: date, spot: spot, place: place)
        }
        let (file, spot) = await Task.detached { (captureDate(file: url), photoCoordinates([url], notes: nil)[url]) }.value
        let note = notes[url]
        var place = note?.place
        if place == nil, let spot { place = await book.recall([url: spot])[url] }
        var next = PhotoNoteDraft(place: place, date: note?.date ?? file, own: file); located = spot != nil
        before = await models(request.before); after = await models(request.after)
        // Ohne eigenes Datum ist das des Nachbarfotos ein besserer Anfang als heute.
        if !next.dated, let near = before?.date ?? after?.date { next.date = near }
        draft = next
        ready = true
    }
    private func adopt(_ model: Model) {
        if draft.own == nil, let d = model.date { draft.date = d; draft.dated = true }
        if let place = model.place { use(place, model.spot); return }
        guard let spot = model.spot else { return }
        busy = true; message = nil
        Task {
            defer { busy = false }
            do {
                if let place = try await book.places([model.url: spot])[model.url] { use(place, spot) } else { message = "Zu diesem Foto ließ sich kein Ortsname finden." }
            } catch { message = "Der Ortsname ließ sich gerade nicht abfragen. Prüfe die Internetverbindung oder trage den Ort selbst ein." }
        }
    }
    private func use(_ place: Place, _ spot: CLLocationCoordinate2D?) { draft.use(place, spot); message = nil }
    private func save() {
        busy = true
        Task {
            var note = draft.note(from: notes[request.url])
            // Einen schon bekannten Ort ohne Landesangabe ergänzt die App selbst.
            if let typed = note.place, typed.country.isEmpty, let known = await book.known(typed.name) { note.place = known }
            busy = false; store(note)
        }
    }
    private func store(_ note: PhotoNote?) {
        do { try notes.set(request.url, note); saved(request.url); close() }
        catch { message = "Die Angaben konnten nicht gespeichert werden.\n" + error.localizedDescription }
    }
}
