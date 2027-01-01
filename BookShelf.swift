import SwiftUI

/// Alle Fotobücher der App. Jedes liegt als eigene Datei vor und merkt sich seine Bilder und Seiten,
/// so wie ein Album in der Fotos-App. Die Bilddateien selbst bleiben, wo sie sind.
@MainActor final class BookShelf: ObservableObject {
    static let shared = BookShelf()
    struct Info: Identifiable, Equatable { let id: UUID; var name: String, count: Int, created: Date }
    @Published private(set) var books = [Info]()
    @Published var error: String?
    private let root: URL
    private static let movedKey = "movedBooks"

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.stefcollabcode.bildauswahl").appendingPathComponent("Fotobücher")
        var broken = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: self.root.path)) ?? [] where name.hasSuffix(".json") && name != "Fotogrößen.json" {
            guard let id = UUID(uuidString: String(name.dropLast(5))) else { continue }
            if let book = try? read(id) { books.append(Self.info(id, book)) } else { broken += 1 }
        }
        sort()
        if broken > 0 { error = (broken == 1 ? "Ein Fotobuch ist" : "\(broken) Fotobücher sind") + " nicht lesbar und fehlen deshalb in der Liste. Die Dateien bleiben unverändert erhalten." }
    }
    private static func info(_ id: UUID, _ book: BookLayout) -> Info { Info(id: id, name: book.name, count: book.album.count, created: book.created) }
    private func sort() { books.sort { ($0.created, $0.id.uuidString) < ($1.created, $1.id.uuidString) } }
    private func file(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".json") }

    func read(_ id: UUID) throws -> BookLayout {
        let book = try JSONDecoder().decode(BookLayout.self, from: Data(contentsOf: file(id)))
        guard BookFormat.find(book.format) != nil else { throw ReviewError("Das Buchformat ist unbekannt.") }
        return book
    }
    func write(_ id: UUID, _ book: BookLayout) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(book).write(to: file(id), options: .atomic)
        let info = Self.info(id, book)
        if let i = books.firstIndex(where: { $0.id == id }) { if books[i] != info { books[i] = info } } else { books.append(info); sort() }
    }
    /// Führt eine Änderung aus und zeigt eine Meldung, falls sie nicht gespeichert werden konnte.
    @discardableResult private func attempt<T>(_ body: () throws -> T) -> T? {
        do { return try body() } catch { self.error = "Das Fotobuch konnte nicht gespeichert oder gelesen werden.\n\n" + error.localizedDescription; return nil }
    }
    func create(_ name: String, photos: [String], format: String = BookFormat.all[0].id, captions: Bool, pages: Int? = nil) -> UUID? {
        attempt { let id = UUID(); try write(id, BookLayout(name: name, format: format, captions: captions, album: photos, wanted: pages)); return id }
    }
    /// Hängt neue Bilder hinten an, die Seiten bleiben unverändert. Liefert die Anzahl der wirklich neuen Bilder.
    func add(_ photos: [String], to id: UUID) -> Int? {
        attempt { var book = try read(id); let count = book.add(photos); if count > 0 { try write(id, book) }; return count }
    }
    /// Hängt Kartenseiten hinten an. Etappen, die schon im Buch sind, kommen nicht doppelt hinein. Liefert die Anzahl der neuen.
    func add(maps stages: [UUID], to id: UUID) -> Int? {
        attempt {
            var book = try read(id); let known = Set(book.pages.compactMap { $0.map?.stage }), fresh = stages.filter { !known.contains($0) }
            book.pages += fresh.map(BookSheet.card)
            if !fresh.isEmpty { try write(id, book) }
            return fresh.count
        }
    }
    func rename(_ id: UUID, _ name: String) { attempt { var book = try read(id); book.name = name; try write(id, book) } }
    func duplicate(_ id: UUID) { attempt { var book = try read(id); book.name += " Kopie"; book.created = Date(); try write(UUID(), book) } }
    /// Legt die Buchdatei in den Papierkorb. Die Bilder sind davon nicht betroffen.
    func delete(_ id: UUID, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        attempt { try trash(file(id)); books.removeAll { $0.id == id } }
    }

    /// Buchdateien, die sich nicht lesen lassen.
    func unreadable() throws -> [String] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: root.path).filter { name in
            name.hasSuffix(".json") && UUID(uuidString: String(name.dropLast(5))).map { (try? read($0)) == nil } ?? false
        }
    }
    /// Alle Bücher im Ganzen. Wirft, wenn eines nicht lesbar ist.
    func contents() throws -> [(UUID, BookLayout)] { try books.map { ($0.id, try read($0.id)) } }
    /// Passt die Pfade der Fotos an, nachdem ihr Ordner umbenannt wurde.
    func relocate(_ old: String, _ new: String) throws {
        func fix(_ path: String) -> String { FolderRename.moved(path, old, new) ?? path }
        for (id, book) in try contents() {
            var next = book
            next.album = next.album.map(fix); next.countries = next.countries?.map(fix); next.own = next.own.map { Dictionary($0.map { (fix($0.key), $0.value) }) { $1 } }; next.notes = next.notes.map { Dictionary($0.map { (fix($0.key), $0.value) }) { $1 } }
            next.days = next.days.map { Dictionary($0.map { (fix($0.key), $0.value) }) { $1 } }
            if let cover = next.cover { for s in cover.photos.indices { if let file = cover.photos[s]?.file { next.cover?.photos[s]?.file = fix(file) } } }
            for i in next.pages.indices { for s in next.pages[i].photos.indices { if let file = next.pages[i].photos[s]?.file { next.pages[i].photos[s]?.file = fix(file) } } }
            if next != book { try write(id, next) }
        }
        remember(Dictionary(sizes.map { (fix($0.key), $0.value) }, uniquingKeysWith: { a, _ in a }))
    }
    static func renameMoved(_ a: String, _ b: String, _ defaults: UserDefaults) {
        let old = defaults.stringArray(forKey: movedKey) ?? []
        defaults.set(old.map { $0.hasPrefix(a) ? b + $0.dropFirst(a.count) : $0 }, forKey: movedKey)
    }

    /// Einmal gemessene Fotogrößen. Damit öffnet sich ein Buch sofort, ohne jedes Foto noch einmal anzusehen.
    struct Size: Codable, Equatable, Sendable {
        var width = 0.0, height = 0.0, edit = "", modified = 0.0
        /// Nicht lesbare Fotos haben keine Größe.
        var size: CGSize? { width > 0 && height > 0 ? CGSize(width: width, height: height) : nil }
    }
    private(set) lazy var sizes: [String: Size] = (try? JSONDecoder().decode([String: Size].self, from: Data(contentsOf: sizeFile))) ?? [:]
    private var sizeFile: URL { root.appendingPathComponent("Fotogrößen.json") }
    func remember(_ next: [String: Size]) {
        guard next != sizes else { return }
        sizes = next
        // Fehlt diese Datei, misst die App beim nächsten Mal einfach neu.
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(next).write(to: sizeFile, options: .atomic)
    }

    /// Früher gehörten Bücher fest zu einem Ordner. Übernimmt sie einmalig; die alten Daten bleiben liegen.
    func migrate(_ folder: URL, captions: Bool, defaults: UserDefaults = .standard) {
        let base = Library.folderKey(folder)
        let old = defaults.data(forKey: base + ".books").flatMap { try? JSONDecoder().decode([Library.Book].self, from: $0) } ?? [Library.Book(id: "original", name: folder.lastPathComponent, goal: "")]
        var moved = defaults.stringArray(forKey: Self.movedKey) ?? []
        for entry in old where !moved.contains(base + "." + entry.id) {
            let legacy = root.appendingPathComponent(base + "." + entry.id + ".json"), designed = FileManager.default.fileExists(atPath: legacy.path)
            let picks = defaults.stringArray(forKey: entry.id == "original" ? base : base + "." + entry.id) ?? []
            guard designed || (old.count > 1 && !picks.isEmpty) else { continue }
            func path(_ name: String) -> String { folder.standardizedFileURL.appendingPathComponent(name).path }
            var book = BookLayout(captions: captions)
            if designed {
                if let found = try? JSONDecoder().decode(BookLayout.self, from: Data(contentsOf: legacy)), BookFormat.find(found.format) != nil { book = found }
                else { error = "Ein älteres Fotobuch ist nicht lesbar und konnte nicht übernommen werden. Die Datei bleibt erhalten." }
            }
            for i in book.pages.indices { for s in book.pages[i].photos.indices { if let name = book.pages[i].photos[s]?.file { book.pages[i].photos[s]?.file = path(name) } } }
            book.name = entry.id == "original" ? "Fotobuch " + entry.name : entry.name; book.album = []
            _ = book.add(picks.map(path)); _ = book.add(book.pages.flatMap { $0.photos.compactMap { $0?.file } })
            if !book.album.isEmpty, attempt({ try write(UUID(), book) }) == nil { continue }
            moved.append(base + "." + entry.id)
        }
        defaults.set(moved, forKey: Self.movedKey)
    }
}

/// Angaben für ein neues Fotobuch.
struct NewBook: Identifiable {
    let id = UUID()
    let photos: [String]
    /// Nach dem Anlegen gleich öffnen, statt bei den Fotos zu bleiben.
    let open: Bool
    /// Vorgeschlagener Name.
    var name = ""
    /// Nichts war ausgewählt, `photos` sind deshalb alle Fotos des Ordners.
    var all = false
    /// So viele Fotos eines Ordners kommen ohne eigene Auswahl von selbst ins Buch. Darüber lohnt es sich, erst auszuwählen.
    static let many = 200
}
struct NewBookPanel: View {
    let request: NewBook
    /// Name, Format, Fotos und Seitenzahl; nil heißt automatisch.
    let create: (String, String, [String], Int?) -> Void
    let close: () -> Void
    @State private var name = ""
    @State private var format = BookFormat.all[0].id
    @State private var fill = true
    @State private var fixed = false
    @State private var count = BookFormat.all[0].pages.lowerBound
    init(request: NewBook, create: @escaping (String, String, [String], Int?) -> Void, close: @escaping () -> Void) {
        self.request = request; self.create = create; self.close = close
        _name = State(initialValue: request.name); _fill = State(initialValue: !request.all || request.photos.count <= NewBook.many)
    }
    private var source: String {
        let n = request.photos.count
        if request.all { return n == 1 ? "Das Foto aus dem Ordner gleich einfügen" : "Alle \(n) Fotos des Ordners gleich einfügen" }
        return n == 1 ? "Das Foto gleich einfügen" : "Die \(n) ausgewählten Fotos gleich einfügen"
    }
    /// Sagt vorher, wenn die Fotos allein nicht für das kleinste Buch reichen.
    private var short: String? {
        let n = request.photos.count
        guard !fixed, fill, n > 0, BookLayout.suggest(Array(repeating: ("", 1.5), count: min(n, 500)), format: chosen).count < chosen.pages.lowerBound else { return nil }
        return "Drucken lässt sich das Buch ab \(chosen.pages.lowerBound) Seiten. Was fehlt, füllst du später mit weiteren Fotos, Texten oder Karten, oder du wählst oben „Feste Anzahl“."
    }
    /// Sagt vorher, wenn es für das Format zu viele Fotos sind.
    private var long: String? {
        let n = request.photos.count, top = chosen.pages.upperBound, room = top*BookLayout.most
        guard !fixed, fill else { return nil }
        if n > room { return "In dieses Buch passen höchstens \(room) Fotos, das sind \(n). Wähle am besten vorher weniger aus. Sonst \(n - room == 1 ? "bleibt 1 Foto" : "bleiben \(n - room) Fotos") übrig und \(n - room == 1 ? "steht" : "stehen") rechts unter „Fotos“." }
        guard BookLayout.suggest(Array(repeating: ("", 1.5), count: n), format: chosen).count > top else { return nil }
        return "Das Format hat höchstens \(top) Seiten. Die App legt deshalb mehr Fotos auf eine Seite."
    }
    private var chosen: BookFormat { BookFormat.find(format) ?? BookFormat.all[0] }
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Neues Fotobuch", systemImage: "book.closed").font(.title2.bold())
            TextField("Name, zum Beispiel „Italien 2026“", text: $name).textFieldStyle(.roundedBorder)
            PanelRow("Format", width: 290) {
                if BookFormat.all.count > 1 { PanelMenu(options: BookFormat.all.map { ($0.id, $0.name) }, chosen: format, name: "Format") { format = $0 } } else { Text(BookFormat.all[0].name) }
            }
            PanelRow("Seiten", width: 290) {
                HStack {
                    PanelMenu(options: [(false, "Automatisch"), (true, "Feste Anzahl")], chosen: fixed, name: "Seiten") { fixed = $0 }.frame(width: PanelRow<Text>.column)
                    if fixed { PageCountField(count: $count, format: chosen) }
                }
            }
            if fixed { Text(PageCountField.hint(fill ? request.photos.count : 0, chosen.allowed(count))).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let short { Text(short).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let long { Label(long, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if request.photos.isEmpty {
                Text("Das Buch ist zuerst leer. Sobald du Fotos geöffnet hast, fügst du sie mit einem Klick ein.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Toggle(source, isOn: $fill)
                if request.all { Text("Möchtest du nur bestimmte Fotos? Brich ab und wähle zuerst deine Lieblinge aus.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                Spacer()
                Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                Button("Anlegen") { create(title, format, fill ? request.photos : [], fixed ? chosen.allowed(count) : nil) }.keyboardShortcut(.defaultAction).disabled(title.isEmpty)
            }
        }.padding(24).frame(width: 420)
    }
}

/// Fragt, woher neue Fotos kommen.
struct NewPhotosPanel: View {
    enum Source { case folder, photos }
    let choose: (Source, String) -> Void
    let close: () -> Void
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Neue Fotos", systemImage: "photo.badge.plus").font(.title2.bold())
            TextField("Name in der App (freiwillig)", text: $name).textFieldStyle(.roundedBorder)
            option("Ordner auf diesem Mac", "Einer oder mehrere. Die Fotos bleiben, wo sie sind. Bei mehreren gelten die Ordnernamen.", "folder", .folder)
            option("Aus der Fotos-App", "Album, einzelne Fotos oder Zeitraum. Den Speicherort wählst du im nächsten Schritt.", "photo.on.rectangle.angled", .photos)
            HStack { Spacer(); Button("Abbrechen", action: close).keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 420)
    }
    private func option(_ title: String, _ text: String, _ icon: String, _ source: Source) -> some View {
        Button { choose(source, name.trimmingCharacters(in: .whitespacesAndNewlines)) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).frame(width: 34).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(12).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
