import SwiftUI

/// Das geöffnete Fotobuch: Zustand, Änderungen, Rückgängig und Speichern.
@MainActor final class BookDesign: ObservableObject {
    struct Spot: Hashable { let page: UUID, slot: Int }

    @Published private(set) var active = false
    @Published private(set) var loading = false
    @Published private(set) var book = BookLayout()
    @Published private(set) var sizes = [String: CGSize]()
    @Published private(set) var id: UUID?
    var picks: [String] { book.album }
    @Published var page: UUID? { didSet { if page != oldValue { if titling { titling = false }; if text != nil { text = nil }; if framing { framing = false } } } }
    @Published var slot: Int? { didSet { if titling { titling = false }; if slot != nil, text != nil { text = nil }; if slot != oldValue, framing { framing = false } } }
    /// Ziehen verschiebt gerade den Ausschnitt des markierten Fotos, statt es mit einem anderen zu tauschen.
    @Published var framing = false
    /// Solange das Infofeld einer Karte gezogen wird, bleibt ihre Seite liegen.
    var infoMoves = false
    /// Rechts stehen Titel und Schrift des Covers statt seines Layouts.
    @Published var titling = false
    /// Der markierte Text auf der Seite.
    @Published var text: UUID? { didSet { if text != oldValue, typing { typing = false } } }
    /// Im markierten Text wird gerade auf der Seite geschrieben.
    @Published var typing = false
    /// Zählt Klicks auf Texte, damit auch ein schon markierter Text wieder seine Einstellungen zeigt.
    @Published var asks = 0
    /// Zählt Doppelklicks auf Fotos. Rechts erscheinen dann ihre Eigenschaften.
    @Published private(set) var details = 0
    /// Ein Feld in der Leiste, in dem gleich geschrieben wird, weil sein Text im Buch angeklickt wurde. `place` zeigt nur die Schalter zum Ort.
    enum Field: Equatable { case note, place, title, subtitle }
    @Published var field: Field?
    /// Das angeklickte Zeichen in diesem Text. Dort steht zuerst der Cursor, ohne Angabe am Ende.
    private(set) var caret: Int?
    /// Zählt hoch, wenn Ort oder Datum eines Fotos festgelegt wurden.
    @Published private(set) var renewed = 0
    /// Ein neuer Text wartet auf den Klick an seine Stelle.
    struct Placing: Equatable { var style: TextStyle? }
    @Published var placing: Placing?
    /// Zoomt die Seiten beim Bearbeiten um einen Faktor, nil zeigt eine Doppelseite ganz. Gesetzt, solange Seiten zu sehen sind.
    var magnify: ((Double?, _ live: Bool) -> Void)?
    weak var zoom: BookZoom?
    /// Ob ein kopierter Text zum Einfügen bereitliegt.
    @Published private(set) var copied = false
    var board = NSPasteboard.general { didSet { copied = board.data(forType: Self.textType) != nil } }
    static let textType = NSPasteboard.PasteboardType("io.github.stefcollabcode.bildauswahl.text")
    /// Ein neues Buch bekommt mit dem ersten Vorschlag auch ein Cover.
    var covers = false
    /// Das Buch wurde gerade geöffnet und noch nicht gezeigt.
    var opened = false
    /// Gibt die Tasten nach dem Schreiben an das Buch zurück.
    var leaveField: () -> Void = {}
    /// Öffnet das Fenster zum Löschen der nicht platzierten Fotos.
    var askCleanup: () -> Void = {}
    /// Der nächste Klick auf ein Bild tauscht es mit diesem.
    @Published var swapping: Spot?
    @Published var error: String?
    /// Aufgeschlagene Stelle in der Vorschau, nil beim Bearbeiten.
    @Published var leaf: Int?
    /// Vergrößerung in der Vorschau.
    @Published var lens = BookLens()
    @Published private(set) var past = [BookLayout]()
    /// Zurückgenommene Schritte für „Wiederholen“. Die nächste eigene Änderung leert sie.
    @Published private(set) var future = [BookLayout]()
    private var lastChange: String?
    private var saving: Task<Void, Never>?, opening: Task<Void, Never>?
    private let shelf: BookShelf
    /// Zuletzt gezeigte Seite je Buch, damit du dort weitermachst, wo du warst.
    private var lastPages = [UUID: UUID]()
    /// Wechselt zu den Angaben einer Tour.
    var openTour: (UUID) -> Void = { _ in }
    /// Öffnet „Ort und Datum festlegen“.
    var askNote: (PhotoNoteRequest) -> Void = { _ in }
    func note(_ name: String) {
        let placed = book.pages.flatMap { $0.photos.compactMap { $0?.file } }
        askNote(PhotoNoteRequest(url(name), in: (placed.contains(name) ? placed : book.album).map(url)))
    }
    /// Liest das Aufnahmedatum beim nächsten Ordnen neu.
    func renewDate(_ url: URL) {
        renewed += 1
        for name in asked where BookPhoto.url(name).standardizedFileURL.path == url.standardizedFileURL.path { asked.remove(name); taken[name] = nil }
    }
    var tours = TourShelf.shared
    var styles = TextStyles.shared
    /// Karten werden gerade eingeordnet.
    @Published private(set) var sorting = false
    private var sorter: Task<Void, Never>?
    /// Aufnahmedaten der Fotos, soweit schon gelesen.
    @Published private(set) var taken = [String: Date]()
    private(set) var asked = Set<String>()

    init(shelf: BookShelf) { self.shelf = shelf }
    var format: BookFormat { BookFormat.find(book.format) ?? BookFormat.all[0] }
    var current: BookSheet? { book.pages.first { $0.id == page } }
    var photo: BookPhoto? { page.flatMap { p in slot.flatMap { book[p, $0] } } }
    /// Maße des Covers bei der jetzigen Seitenzahl; nil, wenn das Format keins kennt.
    var shape: CoverShape? { CoverShape(format, pages: book.pages.count) }
    /// Feld des markierten Fotos in Millimetern.
    var frame: CGRect? {
        guard let page, let slot else { return nil }
        if page == BookCover.id { return shape.flatMap { book.cover?.frames($0)[slot] } }
        return current.map(frames).flatMap { slot < $0.count ? $0[slot] : nil }
    }
    var unplaced: [String] { let placed = book.placed; return picks.filter { !placed.contains($0) } }
    func url(_ name: String) -> URL { BookPhoto.url(name) }
    func aspect(_ name: String) -> Double? { sizes[name].map { $0.width/$0.height } }
    func frames(_ sheet: BookSheet) -> [CGRect] { placed(sheet).frames }
    /// Fotofelder und wo ein Ortsname steht. Fehlt noch ein Ort der Seite, wartet sie, damit die Fotos nicht mehrmals springen.
    func placed(_ sheet: BookSheet) -> (frames: [CGRect], named: [Int: String]) {
        guard sheet.map == nil else { return ([], [:]) }
        let places = PlaceNames.shared, ready = sheet.photos.contains { $0.map { book.labels($0.file) } ?? false } && (places.problem || sheet.photos.allSatisfy { $0.map { places.knows(url($0.file)) } ?? true })
        return sheet.placed(format, aspects: sheet.photos.map { $0.flatMap { aspect($0.file) } }, height: book.level(sheet, format, aspect: aspect), captions: ready && book.captions, own: ready ? book.own : nil, countries: book.countries, repeats: book.repeats(sheet)) { places.places[url($0)] }
    }
    /// Zu wenig Bildpunkte für einen scharfen Druck in dieser Größe.
    func coarse(_ photo: BookPhoto, _ frame: CGRect) -> Bool { sizes[photo.file].map { BookPrint.resolution($0, photo, frame) < BookPrint.least } ?? false }
    private var coarseCover: Int {
        guard let cover = book.cover, let shape else { return 0 }
        return cover.frames(shape).filter { i, frame in cover.shown(i).map { coarse($0, frame) } ?? false }.count
    }
    private func coarse(on page: BookSheet) -> Int { page.span?.right == true ? 0 : zip(page.photos, frames(page)).filter { photo, frame in photo.map { coarse($0, frame) } ?? false }.count }
    var coarseCount: Int { coarseCover + book.pages.reduce(0) { $0 + coarse(on: $1) } }
    /// Was vor dem Export dieser Seiten auffällt.
    func exportNotes(_ wanted: ExportPages) -> [String] {
        let pages = book.pages.enumerated().filter { wanted.pages.contains($0.offset) }
        var notes = [String]()
        if wanted.pages.count == book.pages.count, let pageHint { notes.append(pageHint) }
        let empty = pages.filter { !$0.element.solo }.reduce(0) { $0 + $1.element.gaps }
        if empty > 0 { notes.append(empty == 1 ? "Ein Feld ist leer und bleibt weiß." : "\(empty) Felder sind leer und bleiben weiß.") }
        let long = pages.filter { $0.element.words.contains { !$0.fits(format) } }.map { "\($0.offset + 1)" }
        if !long.isEmpty { notes.append("Ein Text ist zu lang für seine Seite, das Ende fehlt (Seite \(long.joined(separator: ", "))).") }
        let count = (wanted.cover ? coarseCover : 0) + pages.reduce(0) { $0 + coarse(on: $1.element) }
        if count > 0 { notes.append(count == 1 ? "Ein Foto hat zu wenig Bildpunkte für seine Größe." : "\(count) Fotos haben zu wenig Bildpunkte für ihre Größe.") }
        return notes
    }
    /// Hinweis, falls die Seitenzahl nicht zum Format passt.
    var pageHint: String? {
        let n = book.pages.count
        if n < format.pages.lowerBound { return "Das Format braucht mindestens \(format.pages.lowerBound) Seiten." }
        if n > format.pages.upperBound { return "Das Format hat höchstens \(format.pages.upperBound) Seiten." }
        return n % format.step == 0 ? nil : "Das Format braucht eine gerade Seitenzahl."
    }
    /// Dasselbe in Kurzform für die Leiste unter dem Buch.
    var pageLimit: String? {
        let n = book.pages.count
        return n < format.pages.lowerBound ? "Mindestens \(format.pages.lowerBound) nötig" : n > format.pages.upperBound ? "Höchstens \(format.pages.upperBound) möglich" : n % format.step == 0 ? nil : "Gerade Zahl nötig"
    }
    /// Seite 1 liegt im Buch rechts, danach liegen immer zwei nebeneinander.
    var spreads: [[BookSheet?]] {
        guard let first = book.pages.first else { return [] }
        let rest = Array(book.pages.dropFirst())
        return [[nil, first]] + stride(from: 0, to: rest.count, by: 2).map { [rest[$0], $0 + 1 < rest.count ? rest[$0 + 1] : nil] }
    }

    // MARK: Öffnen und Speichern
    func open(_ id: UUID, edits: (URL) -> PhotoEdit) {
        close(); opened = true; copied = board.data(forType: Self.textType) != nil
        do { book = try shelf.read(id) } catch {
            self.error = "Das Fotobuch ist nicht lesbar. Es wurde nichts verändert.\n\n" + error.localizedDescription
            return
        }
        self.id = id; active = true
        let jobs = Set(book.album).union(book.printed).map { ($0, url($0), edits(url($0))) }
        for (name, _, edit) in jobs { if let known = shelf.sizes[name], known.edit == edit.key { sizes[name] = known.size } }
        // Sind alle Größen schon bekannt, ist das Buch sofort da. Geänderte Dateien werden dann nebenbei neu gemessen.
        loading = book.bare || jobs.contains { shelf.sizes[$0.0]?.edit != $0.2.key }
        func start() { page = lastPages[id].flatMap { p in book.has(p) ? p : nil } ?? book.pages.first?.id }
        if !loading { start() }
        opening = Task {
            await measure(jobs, for: id)
            guard !Task.isCancelled, loading else { return }
            defer { if self.id == id { loading = false } }
            // Nur ein Buch ohne Seiten bekommt einen Vorschlag. Alles andere bleibt, wie es gespeichert wurde.
            if book.bare, !book.album.isEmpty {
                if book.kept > 0 { await learnDates(book.album); guard !Task.isCancelled else { return } }
                // Erst das Cover, damit sein Foto innen nicht noch einmal vorkommt.
                let first = covers && book.pages.isEmpty && picks.count > 1 && book.cover == nil
                if first { addCover() }
                propose(); past = []; future = []
                if first, book.cover != nil { page = BookCover.id; return }
            }
            start()
        }
    }
    /// Misst nur Fotos, deren Datei oder Bearbeitung sich seit dem letzten Mal geändert hat. Die Seiten bleiben dabei unberührt.
    private func measure(_ jobs: [(String, URL, PhotoEdit)], for mine: UUID?) async {
        let known = shelf.sizes
        var found = [String: BookShelf.Size]()
        await withTaskGroup(of: (String, BookShelf.Size?).self) { group in
            for (name, url, edit) in jobs {
                let old = known[name]
                group.addTask {
                    let result = await Loading.run(url) { () -> BookShelf.Size? in
                        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
                        var size = BookShelf.Size(edit: edit.key, modified: modified?.timeIntervalSince1970 ?? 0)
                        if let old, old.edit == size.edit, old.modified == size.modified, modified != nil, old.size != nil { return old }
                        if let value = photoSize(url, edit) { size.width = value.width; size.height = value.height }
                        return size
                    }
                    return (name, result)
                }
            }
            for await (name, size) in group { if let size { found[name] = size } }
        }
        // Auch nach einem Abbruch merken, damit das nächste Öffnen schneller geht.
        shelf.remember(shelf.sizes.merging(found) { _, new in new })
        guard !Task.isCancelled, id == mine else { return }
        for (name, size) in found where sizes[name] != size.size { sizes[name] = size.size }
    }
    /// Nimmt Bilder in das geöffnete Buch auf. Sie erscheinen rechts unter „Fotos“, die Seiten bleiben unverändert.
    func add(_ photos: [String], edits: (URL) -> PhotoEdit) -> Int {
        var count = 0
        change { count = $0.add(photos) }
        let jobs = photos.filter { sizes[$0] == nil }.map { ($0, url($0), edits(url($0))) }, mine = id
        Task { await measure(jobs, for: mine) }
        return count
    }
    func remove(_ name: String) {
        change { b in
            b.album.removeAll { $0 == name }; b.countries?.removeAll { $0 == name }; b.own?[name] = nil; b.notes?[name] = nil; b.days?[name] = nil
            for s in 0..<b.slots(BookCover.id) where b[BookCover.id, s]?.file == name { b[BookCover.id, s] = nil }
            for i in b.pages.indices { for s in b.pages[i].photos.indices where b.pages[i].photos[s]?.file == name { b.pages[i].photos[s] = nil } }
        }
    }
    func rename(_ name: String) { book.name = name; save(); flush() }
    /// `keep: false` verwirft ungesicherte Änderungen, etwa wenn das Buch gelöscht wird.
    func close(keep: Bool = true) {
        opening?.cancel(); sorter?.cancel(); sorting = false; endPreview()
        if let id, let page { lastPages[id] = page }
        if keep { flush() } else { saving?.cancel(); saving = nil }
        active = false; loading = false; book = BookLayout(); sizes = [:]; page = nil; slot = nil; text = nil; typing = false; placing = nil; swapping = nil; past = []; future = []; lastChange = nil; id = nil
    }
    /// Sofort sichern, etwa beim Schließen.
    func flush() {
        guard saving != nil else { return }
        saving?.cancel(); saving = nil
        guard let id else { return }
        do { try shelf.write(id, book) } catch { self.error = "Das Fotobuch konnte nicht gespeichert werden.\n\n" + error.localizedDescription }
    }
    private func save() {
        saving?.cancel()
        saving = Task { try? await Task.sleep(for: .seconds(0.6)); if !Task.isCancelled { flush() } }
    }

    // MARK: Ändern
    /// `same` fasst fortlaufende Änderungen, etwa beim Ziehen, zu einem Schritt für „Rückgängig“ zusammen.
    func change(_ same: String? = nil, _ edit: (inout BookLayout) -> Void) {
        var next = book; edit(&next); next.mend(book)
        guard next != book else { return }
        if same == nil || same != lastChange { past.append(book); if past.count > 60 { past.removeFirst() } }
        if !future.isEmpty { future = [] }
        lastChange = same; book = next
        checkSelection()
        save()
    }
    func edit(_ id: UUID, _ same: String? = nil, _ body: (inout BookSheet) -> Void) {
        change(same) { b in if let i = b.pages.firstIndex(where: { $0.id == id }) { body(&b.pages[i]) } }
    }
    func paint(_ same: String?, _ edit: (inout BookLayout) -> Void) { change(same, edit) }
    func undo() { if let old = past.popLast() { future.append(book); show(old) } }
    func redo() { if let next = future.popLast() { past.append(book); show(next) } }
    /// Zeigt einen gemerkten Stand. Der Name des Buchs gehört nicht dazu.
    private func show(_ stand: BookLayout) {
        var next = stand; next.name = book.name
        book = next; lastChange = nil; swapping = nil
        checkSelection()
        save()
    }
    private func checkSelection() {
        if let page, !book.has(page) { self.page = nil; slot = nil }
        if let page, let slot, slot >= book.slots(page) { self.slot = nil }
        if let text, current?.words.contains(where: { $0.id == text }) != true { self.text = nil }
    }

    // MARK: Freie Texte
    var words: BookText? { current?.words.first { $0.id == text } }
    /// Schreibt auf die gewählte Seite, ohne Auswahl auf die erste. Das Cover hat seine eigenen Titelfelder.
    var canAddText: Bool { !loading && !book.pages.isEmpty && page != BookCover.id }
    var canStartText: Bool { !loading && !book.pages.isEmpty }
    /// Der nächste Klick auf eine Seite bestimmt, wo der Text steht.
    func startText(_ style: TextStyle?) {
        guard canStartText else { return }
        placing = Placing(style: style); swapping = nil; text = nil; leaveField()
    }
    /// Schreibt den markierten Text auf der Seite weiter.
    func write() { guard words != nil, let page else { return }; zoom?.reveal(page); typing = true }
    /// Mit `style` sieht der Text genau so aus wie der Stil. `at` ist die angeklickte Stelle in Millimetern, ohne sie sucht sich der Text einen Platz.
    func addText(_ style: TextStyle? = nil, on target: UUID? = nil, at point: CGPoint? = nil) {
        placing = nil
        guard target != nil || canAddText, let home = target ?? current?.id ?? book.pages.first?.id, let sheet = book.pages.first(where: { $0.id == home }) else { return }
        // Neue Texte sehen aus wie der letzte im Buch, damit alles zusammenpasst.
        var new = book.pages.flatMap(\.words).last ?? BookText()
        // Die Wahl für alle Texte gilt auch für neue, selbst wenn der letzte einzeln geändert wurde.
        if let basis = book.basis { basis.font(&new); if let ink = basis.ink { new.ink = ink } }
        style?.assign(to: &new)
        new.id = UUID(); new.text = ""; new.width = min(new.width, 110)
        let area = format.trim, tall = new.frame(format).height
        new.x = area.midX - new.width/2; new.y = sheet.map == nil && sheet.photos.allSatisfy { $0 == nil } ? area.midY - tall/2 : area.maxY - 30 - tall
        let wish = new.width
        func settle(_ p: CGPoint) {
            // Der Klick trifft die Mitte der ersten Zeile, je nach Ausrichtung ihren Anfang, ihre Mitte oder ihr Ende.
            let safe = BookText.safe(format), left = max(0, p.x - safe.minX), right = max(0, safe.maxX - p.x)
            new.width = min(wish, max(40, new.align == .left ? right : new.align == .right ? left : 2*min(left, right)))
            new.x = p.x - (new.align == .left ? 0 : new.align == .right ? new.width : new.width/2); new.y = p.y - new.frame(format).height/2
            let box = new.frame(format); new.x = box.minX; new.y = box.minY
        }
        if let point { settle(point) } else { while sheet.words.contains(where: { abs($0.x - new.x) < 4 && abs($0.y - new.y) < 4 }) { new.x += 6; new.y -= 10 } }
        // Über einem Foto oder einer Karte braucht die Schrift einen ruhigen Grund. Ein gewählter Stil bestimmt das selbst.
        let box = new.frame(format), covered = sheet.map != nil || sheet.list != nil || zip(sheet.photos, frames(sheet)).contains { $0 != nil && $1.intersects(box) }
        if style != nil {} else if covered, new.back == .none { new.back = .field } else if !covered { new.back = .none; 
            let dark = BookPaper.dark(book.paper(sheet))
            if dark, !new.light { new.ink = 0xFFFFFF } else if !dark, new.ink == 0xFFFFFF { new.ink = 0x262626 }
        }
        // Ein Feld hat einen Rand, der die Schrift sonst verschieben würde.
        if let point { settle(point) }
        edit(home) { $0.texts = $0.words + [new] }
        page = home; slot = nil; swapping = nil; text = new.id; typing = true
    }
    func pickText(_ page: UUID, _ id: UUID, typing: Bool = false) {
        if self.page != page || text != id || slot != nil || swapping != nil { self.page = page; slot = nil; swapping = nil; text = id; lastChange = nil; if !typing { leaveField() } }
        if typing { self.typing = true }
    }
    /// `same` fasst Tippen zu einem Schritt für „Rückgängig“ zusammen.
    func setText(_ page: UUID, _ id: UUID, _ same: String? = nil, _ body: (inout BookText) -> Void) {
        edit(page, same.map { "text-\(id)-" + $0 }) { sheet in if let i = sheet.texts?.firstIndex(where: { $0.id == id }) { body(&sheet.texts![i]) } }
    }
    func copyText(_ page: UUID, _ id: UUID) {
        guard var new = book.pages.first(where: { $0.id == page })?.words.first(where: { $0.id == id }) else { return }
        new.id = UUID(); new.x += 6; new.y += 8
        edit(page) { $0.texts = $0.words + [new] }
        self.page = page; slot = nil; text = new.id
    }
    /// Legt den Text samt Schrift, Farbe und Lage in die Zwischenablage. Andere Programme bekommen nur die Wörter.
    func takeText(_ page: UUID, _ id: UUID) {
        guard let old = book.pages.first(where: { $0.id == page })?.words.first(where: { $0.id == id }), let data = try? JSONEncoder().encode(old) else { return }
        board.clearContents(); board.setData(data, forType: Self.textType); board.setString(old.text, forType: .string)
        copied = true
    }
    /// Setzt den kopierten Text an dieselbe Stelle der gewählten Seite. Steht dort schon einer, rückt er etwas zur Seite.
    @discardableResult func pasteText(_ target: UUID? = nil) -> Bool {
        guard !loading, let home = target ?? page, let sheet = book.pages.first(where: { $0.id == home }),
              let data = board.data(forType: Self.textType), var new = try? JSONDecoder().decode(BookText.self, from: data) else { return false }
        new.id = UUID()
        func taken() -> Bool { let box = new.frame(format); return sheet.words.contains { let b = $0.frame(format); return abs(b.minX - box.minX) < 4 && abs(b.minY - box.minY) < 4 } }
        for _ in 0..<20 where taken() { new.x += 6; new.y += 8 }
        if taken() { new.x = format.trim.midX - new.width/2; new.y = format.trim.midY }
        edit(home) { $0.texts = $0.words + [new] }
        page = home; slot = nil; swapping = nil; text = new.id; leaveField()
        return true
    }
    /// ⌘C, ⌘V, ⌘Z und ⇧⌘Z („Z“) auf den Seiten. false heißt: nicht zuständig.
    func shortcut(_ key: String) -> Bool {
        if key == "z" { if past.isEmpty { return false }; undo(); return true }
        if key == "Z" { if future.isEmpty { return false }; redo(); return true }
        if key == "c", let page, let text, words != nil { takeText(page, text); return true }
        return key == "v" && pasteText()
    }
    func deleteText(_ page: UUID, _ id: UUID) {
        edit(page) { sheet in sheet.texts = sheet.words.filter { $0.id != id }; if sheet.words.isEmpty { sheet.texts = nil } }
        leaveField()
    }
    /// Pfeiltasten schieben den markierten Text um einen Millimeter.
    func nudge(_ dx: Double, _ dy: Double) {
        guard let page, let old = words else { return }
        let box = old.frame(format)
        setText(page, old.id, "nudge") { t in t.x = box.minX + dx; t.y = box.minY + dy; let fixed = t.frame(format); t.x = fixed.minX; t.y = fixed.minY }
    }

    // MARK: Cover
    /// Beginnt mit dem Namen des Buchs und dem ersten Foto, das vorne scharf genug wird.
    func addCover() {
        guard book.cover == nil, let shape else { return }
        var cover = BookCover(title: book.name); book.basis?.font(&cover); cover.ink = book.basis?.ink
        // Zuerst Fotos ohne Platz, dann von Seiten mit mehreren, damit möglichst keine Seite leer wird.
        let filled = book.pages.filter { !$0.photos.compactMap { $0 }.isEmpty }, many = filled.filter { $0.photos.compactMap { $0 }.count > 1 }, few = filled.filter { $0.photos.compactMap { $0 }.count == 1 }
        let candidates = unplaced + (many + few).flatMap { $0.photos.compactMap { $0?.file } }
        let first = candidates.first { name in (aspect(name) ?? 0) > 1.1 && !coarse(BookPhoto(file: name), shape.front) }
        let chosen = first ?? candidates.first, home = chosen.flatMap { homes[$0]?.first }
        cover.photos[0] = chosen.map { BookPhoto(file: $0) }
        change { b in if let spot = home?.spot { b.takeOut(spot.page, spot.slot) }; b.cover = cover }
        page = BookCover.id; slot = nil
    }
    func removeCover() { change { $0.cover = nil } }
    /// `same` fasst Tippen und Ziehen zu einem Schritt für „Rückgängig“ zusammen.
    func setCover(_ same: String? = nil, _ body: (inout BookCover) -> Void) {
        change(same.map { "cover-" + $0 }) { b in
            guard var cover = b.cover else { return }
            body(&cover); b.cover = cover
        }
    }
    private func readable(_ names: [String]) -> [(String, Double)] { names.compactMap { n in aspect(n).map { (n, $0) } } }
    func propose() {
        distribute(book.wanted)
    }
    /// Verteilt alle Fotos neu; `count` nil heißt automatische Seitenzahl. Karten bleiben im Buch, zählen mit und stehen vor ihrer Etappe.
    func distribute(_ count: Int?, _ step: String? = nil) {
        if !legs.isEmpty, picks.contains(where: { !asked.contains($0) }) {
            // Erst die Aufnahmedaten lesen, dann verteilen.
            sort { [self] in await learnDates(picks); return { [self] in distribute(count, step) } }
            return
        }
        // Was auf dem Cover steht, kommt innen nur vor, wenn es dort schon war.
        let front = book.front.subtracting(book.used), files = readable(picks.filter { !front.contains($0) })
        // Auch von selbst werden es nie mehr Seiten, als sich drucken lassen. Dann kommen mehr Fotos auf eine Seite.
        let top = format.pages.upperBound, full = count ?? (BookLayout.suggest(files, format: format).count + book.kept > top ? top : nil)
        let pages = BookLayout.chapters(files, old: book.pages, legs, dates: taken, format: format, count: count, fronts: fronts)
            ?? BookLayout.keepMaps(book.pages, in: BookLayout.suggest(files, format: format, count: full.map { max(1, $0 - book.kept) }))
        change(step) { $0.pages = BookLayout.keepTexts($0.pages, in: pages); $0.wanted = count }
        page = book.pages.first?.id; slot = nil
    }
    /// Übernimmt eine Reihenfolge und verteilt die Fotos danach neu, alles in einem Schritt für „Rückgängig“.
    func reorder(_ names: [String]) {
        let step = "order-\(UUID())"
        change(step) { $0.reorder(names) }; distribute(book.wanted, step)
    }
    /// Ordnet alle Fotos nach Aufnahmedatum, die ohne Datum kommen ans Ende.
    func reorderByDate() {
        sort { [self] in
            await learnDates(picks)
            return { [self] in
                let order = picks.enumerated().sorted { a, b in
                    let x = taken[a.element] ?? .distantFuture, y = taken[b.element] ?? .distantFuture
                    return x == y ? a.offset < b.offset : x < y
                }
                reorder(order.map(\.element))
            }
        }
    }
    /// Leere Seiten am Ende.
    var spare: Int { book.pages.reversed().prefix { $0.isBlank }.count }
    /// Ändert nur die Länge des Buchs, die Anordnung bleibt. Entfernt werden ausschließlich leere Seiten am Ende.
    func resize(_ count: Int) {
        guard count >= book.pages.count - spare else { return }
        change { b in
            b.wanted = count
            if b.pages.count > count { b.pages.removeLast(b.pages.count - count) }
            while b.pages.count < count { b.pages.append(.blank()) }
        }
    }
    /// Seitenzahl für später vormerken, solange noch keine Fotos im Buch sind.
    func want(_ count: Int?) { change { $0.wanted = count } }
    /// Alle Ortsnamen ein oder aus. Einzelne Einstellungen gelten danach nicht mehr.
    func setCaptions(_ on: Bool) { change { $0.captions = on; $0.own = nil } }
    /// Fotos derselben Seite, die sich einen Ortsnamen teilen, sonst nur dieses.
    private func sharing(_ file: String, shown: Bool = true) -> [String] {
        guard let sheet = home(file) else { return [file] }
        let files = sheet.photos.compactMap { $0?.file }, places = files.map { PlaceNames.shared.places[url($0)] }
        guard files.count > 1, !book.repeats(sheet), !shown || files.allSatisfy(book.labels), let first = places[0], places.allSatisfy({ $0 == first }) else { return [file] }
        return files
    }
    func sharesCaption(_ file: String) -> Bool { sharing(file).count > 1 }
    /// Alle Fotos der Seite sind am selben Ort, und genau eines trägt den Namen.
    func oneCaption(_ file: String) -> Bool { let all = sharing(file, shown: false); return all.count > 1 && all.filter(showsCaption).count == 1 }
    /// Ob der Ortsname bei diesem Foto wirklich steht. Teilt sich die Seite einen, gilt das nur für das eine Foto, das ihn trägt.
    func showsCaption(_ file: String) -> Bool {
        guard sharesCaption(file), let sheet = home(file) else { return book.labels(file) }
        return placed(sheet).named.keys.contains { sheet.photos[$0]?.file == file }
    }
    /// Ein gemeinsamer Ortsname verschwindet für die ganze Seite, sonst rückte er nur zum nächsten Foto.
    /// Schaltest du ihn bei einem anderen Foto ein, wandert er dorthin.
    func setCaption(_ file: String, _ on: Bool) {
        // `all`: alle Fotos der Seite, falls sie am selben Ort sind, auch ausgeschaltete. Dort steht der Name nur einmal.
        let before = sharing(file), all = sharing(file, shown: false)
        change { b in
            var own = b.own ?? [:]
            func set(_ f: String, _ on: Bool) { own[f] = on == b.captions ? nil : on }
            for f in on ? [file] : before { set(f, on) }
            b.own = own.isEmpty ? nil : own
            guard on else { return }
            guard all.count > 1 else { return }
            for f in all where f != file { set(f, false) }
            b.own = own.isEmpty ? nil : own
            if let c = b.countries, all.contains(where: c.contains), !c.contains(file) { b.countries = c + [file] }
        }
    }
    /// Ändert die eigene Bildunterschrift eines Fotos.
    func setNote(_ file: String, _ same: String? = nil, _ body: (inout BookNote) -> Void) {
        change(same.map { "note-\(file)-" + $0 }) { b in
            var all = b.notes ?? [:], note = all[file] ?? BookNote(); body(&note)
            all[file] = note == BookNote() ? nil : note; b.notes = all.isEmpty ? nil : all
        }
    }
    /// Ob die Bildunterschrift neben dem Ortsnamen nicht ganz in die Zeile passt.
    func cutsNote(_ file: String) -> Bool {
        guard let note = book.note(file), let sheet = home(file), let i = sheet.photos.firstIndex(where: { $0?.file == file }) else { return false }
        let (frames, named) = placed(sheet); guard frames.indices.contains(i) else { return false }
        return !(book.lettering ?? BookLettering()).fits(note, beside: named[i], frames[i], inside: sheet.inside(i, frames, format), format)
    }
    /// Schrift aller Ortsnamen und Bildunterschriften im Buch.
    func setLettering(_ same: String? = nil, _ body: (inout BookLettering) -> Void) {
        change(same.map { "lettering-" + $0 }) { b in var next = b.lettering ?? BookLettering(); body(&next); b.lettering = next == BookLettering() ? nil : next }
    }
    func setSigns(_ same: String? = nil, _ body: (inout MapLettering) -> Void) {
        change(same.map { "signs-" + $0 }) { b in var next = b.signs ?? MapLettering(); body(&next); b.signs = next == MapLettering() ? nil : next }
    }
    /// Schreibt bei einem Foto zum Ort auch das Land dazu.
    func setCountry(_ file: String, _ on: Bool) { let all = sharing(file); change { $0.countries = ($0.countries ?? []).filter { !all.contains($0) } + (on ? [file] : []) } }
    func showsCountry(_ file: String) -> Bool { book.countries.map { sharing(file).contains(where: $0.contains) } ?? false }
    /// Der Ort eines Fotos, falls sein Ortsname eingeschaltet ist und sein Land bekannt ist.
    /// Teilen sich die Fotos einer Seite einen Namen, gilt das für jedes von ihnen, auch wenn der Name bei einem anderen steht.
    func land(_ file: String) -> Place? { book.labels(file) ? PlaceNames.shared.places[url(file)].flatMap { $0.country.isEmpty || $0.country == $0.name ? nil : $0 } : nil }
    /// Überzählige Fotos sind danach nicht mehr platziert.
    /// `crops` sind Ausschnitte, die im Layoutfenster gewählt wurden.
    func apply(_ template: BookTemplate, crops: [String: BookPhoto] = [:]) {
        guard let page else { return }
        edit(page) { sheet in
            sheet = Self.trial(sheet, template)
            for (i, key) in BookPhoto.keys(sheet.photos).enumerated() { if let key, let new = crops[key] { sheet.photos[i] = new } }
        }
    }
    /// Die Seite, wie sie mit dieser Vorlage wäre. Auch die Bildchen zur Auswahl entstehen daraus und stimmen deshalb immer.
    static func trial(_ sheet: BookSheet, _ template: BookTemplate) -> BookSheet {
        var p = sheet; p.list = nil; p.fill()
        // Die gewählte Vorlage behält auch leere Felder an ihrem Platz.
        if template.count == p.photos.count { p.use(template); return p }
        let kept = p.photos.compactMap { $0 }.prefix(template.count)
        p.use(template); p.photos = Array(kept) + Array(repeating: nil, count: template.count - kept.count)
        return p
    }
    /// Vorlagen zur Auswahl mit ihren Feldern auf dieser Seite, jede Anordnung nur einmal.
    func options(_ sheet: BookSheet, _ count: Int) -> [(template: BookTemplate, frames: [CGRect], on: Bool)] {
        func same(_ a: [CGRect], _ b: [CGRect]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0.minX - $1.minX) < 0.5 && abs($0.minY - $1.minY) < 0.5 && abs($0.width - $1.width) < 0.5 && abs($0.height - $1.height) < 0.5 } }
        // Verglichen wird mit ausgefüllten Feldern, sonst wäre nach dem Tauschen kein Layout markiert.
        var full = sheet; full.fill()
        let own = frames(full)
        var result = [(template: BookTemplate, frames: [CGRect], on: Bool)]()
        // Die selbst gesuchte Anordnung ist fast immer eine der festen, deshalb kommt sie zuletzt.
        let all = BookTemplate.all.filter { $0.count == count }, free = { (t: BookTemplate) in t.style == .whole && t.plan == nil && count > 1 }
        for t in all.filter({ !free($0) }) + all.filter({ free($0) && $0.id == sheet.template }) {
            let frames = frames(Self.trial(sheet, t))
            if t.style == .whole, result.contains(where: { $0.template.style == .whole && same($0.frames, frames) }) { continue }
            result.append((t, frames, t.style == .whole ? sheet.layout.style == .whole && same(frames, own) : t.id == sheet.template && sheet.span == nil))
        }
        return result
    }
    /// Ob die Form der Felder auf dieser Seite Fotos sichtbar beschneidet.
    func cuts(_ sheet: BookSheet) -> Bool {
        sheet.own == nil && sheet.span == nil && sheet.layout.style != .whole && zip(sheet.photos, frames(sheet)).contains { photo, frame in photo.flatMap { aspect($0.file) }.map { BookPhoto.loss($0, frame) > BookPhoto.slight } ?? false }
    }
    /// Zeigt die Fotos ganz: Jedes bleibt auf seiner Seite, nur die Felder passen sich an.
    func showWhole(_ pages: [BookSheet]) {
        let ids = Set(pages.map(\.id))
        change { b in for i in b.pages.indices where ids.contains(b.pages[i].id) { b.pages[i].use(BookTemplate.whole(b.pages[i].photos.count)); b.pages[i].fill() } }
    }
    func select(_ spot: Spot) {
        field = nil
        if let from = swapping { swapping = nil; swap(from, spot); return }
        page = spot.page; slot = spot.slot; lastChange = nil
    }
    /// Doppelklick: markiert das Foto und zeigt rechts seine Eigenschaften.
    func inspect(_ spot: Spot) {
        guard placing == nil, book[spot.page, spot.slot] != nil else { return }
        field = nil; page = spot.page; slot = spot.slot; details += 1
    }
    /// Doppelklick im Buch: Der Ausschnitt lässt sich am Foto wählen. Noch einer beendet das.
    func frame(_ spot: Spot) {
        guard placing == nil, book[spot.page, spot.slot] != nil else { return }
        let next = !(framing && marked == spot)
        inspect(spot); swapping = nil; framing = next
    }
    /// Klick auf einen Text unter einem Foto oder auf dem Cover: öffnet rechts sein Feld.
    func open(_ field: Field, page: UUID, slot: Int? = nil, caret: Int? = nil) {
        guard placing == nil else { return }
        self.page = page; self.slot = slot; text = nil; lastChange = nil
        self.caret = caret; self.field = field; titling = field == .title || field == .subtitle; details += 1
    }
    /// Das Schreiben in diesem Feld ist beendet.
    func left(_ field: Field) { if self.field == field { self.field = nil } }
    func swap(_ a: Spot, _ b: Spot) {
        guard a != b, book.has(b.page), b.slot < book.slots(b.page), halves(a.page)?.contains(b.page) != true else { return }
        // Die Felder beider Seiten bleiben beim Tauschen stehen, außer es ist anders eingestellt.
        let stay = !swapFills, sizes = aspects
        func each(_ book: inout BookLayout, _ body: (inout BookSheet) -> Void) { for i in book.pages.indices where book.pages[i].id == a.page || book.pages[i].id == b.page { body(&book.pages[i]) } }
        func look(_ sheet: BookSheet) -> [Double?] { sheet.photos.map { $0.flatMap { sizes[$0.file] } } }
        if (a.page == BookCover.id) != (b.page == BookCover.id) {
            let front = a.page == BookCover.id ? a : b, inner = a.page == BookCover.id ? b : a
            change { book in
                guard inner.slot < book.slots(inner.page), front.slot < book.slots(front.page) else { return }
                each(&book) { if stay { $0.hold(look($0)) } else { $0.forms = nil } }
                let up = book[inner.page, inner.slot], down = book[front.page, front.slot]
                // Der Ausschnitt gilt nur für das alte Feld, im neuen beginnt er wieder in der Mitte.
                book[front.page, front.slot] = up.map { BookPhoto(file: $0.file) }
                book[inner.page, inner.slot] = nil
                if let down { book[inner.page, inner.slot] = BookPhoto(file: down.file) }
                else if up != nil { book.takeOut(inner.page, inner.slot) }
                each(&book) { $0.settle(look($0)) }
            }
            page = b.page; slot = b.slot; checkSelection()
            return
        }
        let keep = stay && a.page != BookCover.id
        let first = section(a), second = section(b)
        change { book in
            guard a.slot < book.slots(a.page), b.slot < book.slots(b.page) else { return }
            each(&book) { if stay { $0.hold(look($0)) } else { $0.forms = nil } }
            let old = book[a.page, a.slot]
            book[a.page, a.slot] = book[b.page, b.slot]; book[b.page, b.slot] = old
            for (spot, form) in [(a, second), (b, first)] {
                guard var photo = book[spot.page, spot.slot] else { continue }
                photo.shape = keep ? form.flatMap { form in book.pages.first { $0.id == spot.page }.flatMap { shape(form, photo, $0, spot.slot) } } : nil
                book[spot.page, spot.slot] = photo
            }
            each(&book) { $0.settle(look($0)) }
        }
        page = b.page; slot = b.slot
    }
    /// Form des Felds, in dem das markierte Foto liegt, wenn die Felder der Seite nach einem Tausch stehen geblieben sind.
    var heldForm: Double? {
        guard let slot, let held = book.pages.first(where: { $0.id == page })?.held, held.indices.contains(slot) else { return nil }
        return held[slot]
    }
    private var aspects: [String: Double] { self.sizes.mapValues { $0.width/$0.height } }
    /// Ob Fotos nach dem Tauschen ihr neues Feld ausfüllen und dafür anders angeschnitten werden. Sonst behalten sie ihren Ausschnitt.
    static let swapFillsKey = "bookSwapFills"
    private var swapFills: Bool { UserDefaults.standard.bool(forKey: Self.swapFillsKey) }
    /// Form des Ausschnitts, der von einem Foto gerade zu sehen ist.
    private func section(_ spot: Spot) -> Double? {
        guard let sheet = book.pages.first(where: { $0.id == spot.page }) else { return nil }
        let all = frames(sheet); return all.indices.contains(spot.slot) ? all[spot.slot].width/all[spot.slot].height : nil
    }
    /// Was sich ein Foto an seinem neuen Platz merken muss, damit sein Ausschnitt gleich bleibt. Passt das Feld ohnehin, ist es nil.
    private func shape(_ form: Double, _ photo: BookPhoto, _ sheet: BookSheet, _ slot: Int) -> Double? {
        if sheet.adapts { return aspect(photo.file).map { abs(form/$0 - 1) < 0.01 } == true ? nil : form }
        let boxes = sheet.layout.frames(format, aspects: [])
        return boxes.indices.contains(slot) && BookPhoto.loss(form, boxes[slot]) > BookPhoto.alike ? form : nil
    }
    func place(_ name: String, _ spot: Spot) {
        change { $0[spot.page, spot.slot] = BookPhoto(file: name) }
        page = spot.page; slot = spot.slot
    }
    /// Füllt erst leere Felder und hängt für den Rest neue Seiten an.
    func placeAll() {
        var rest = readable(unplaced)
        change { b in
            for i in b.pages.indices where !b.pages[i].solo { for s in b.pages[i].photos.indices where b.pages[i].photos[s] == nil && !rest.isEmpty { b.pages[i].photos[s] = BookPhoto(file: rest.removeFirst().0) } }
            b.pages += BookLayout.extra(rest, after: b.pages.count, format: format)
        }
    }
    func adjust(_ body: (inout BookPhoto) -> Void) {
        guard let page, let slot else { return }
        change("\(page)-\(slot)") { b in
            guard var photo = b[page, slot] else { return }
            body(&photo); photo.tidy(); b[page, slot] = photo
        }
    }
    func clear(_ spot: Spot) { change { $0[spot.page, spot.slot] = nil } }
    func clearSlot() { if let page, let slot { clear(.init(page: page, slot: slot)) } }
    func addPage() {
        // Immer eine ganze Doppelseite hinter der gewählten. So bleibt jede folgende Seite links oder rechts, wo sie war.
        let new = [BookSheet.blank(), .blank()]
        change { b in
            let i = b.pages.firstIndex { $0.id == page } ?? b.pages.count - 1
            b.pages.insert(contentsOf: new, at: min(b.pages.count, i % 2 == 1 ? i + 2 : i + 1))
        }
        page = new[0].id; slot = 0
        // Auch bei großer Ansicht soll man die neuen Seiten gleich sehen.
        DispatchQueue.main.async { [weak self] in self?.zoom?.reveal(new[0].id) }
    }
    // MARK: Karten
    /// Etappen im Buch, deren Datum bekannt ist.
    private var legs: [BookLayout.Leg] {
        BookLayout.legs(Set(book.pages.compactMap { $0.map?.stage }).subtracting(fronts.values).compactMap { id in tours.stage(id)?.date.map { (id, $0) } })
    }
    /// Übersichtskarten im Buch, je unter der ersten Etappe ihrer Tour. Ohne Etappe im Buch zählt eine Übersichtskarte selbst als Etappe.
    private var fronts: [UUID: UUID] {
        let used = Set(book.pages.compactMap { $0.map?.stage })
        return Dictionary(tours.tours.compactMap { tour in
            guard used.contains(tour.id) else { return nil }
            return tour.stages.filter { used.contains($0.id) && $0.date != nil }.min { $0.date! < $1.date! }.map { ($0.id, tour.id) }
        }, uniquingKeysWith: { a, _ in a })
    }
    func learnDates(_ names: [String]) async {
        let open = names.filter { !asked.contains($0) }.map { ($0, url($0)) }
        guard !open.isEmpty else { return }
        let reader = Task.detached(priority: .userInitiated) {
            var found = [String: Date]()
            for (name, url) in open { if Task.isCancelled { break }; autoreleasepool { if let date = captureDate(url) { found[name] = date } } }
            return found
        }
        let found = await withTaskCancellationHandler { await reader.value } onCancel: { reader.cancel() }
        guard !Task.isCancelled else { return }
        asked.formUnion(open.map(\.0)); taken.merge(found) { _, new in new }
    }
    /// Bereitet etwas im Hintergrund vor und führt es aus, wenn dasselbe Buch dann noch offen ist.
    private func sort(_ prepare: @escaping () async -> () -> Void) {
        sorter?.cancel(); sorting = true
        let mine = id
        sorter = Task {
            while loading, !Task.isCancelled { try? await Task.sleep(for: .seconds(0.05)) }
            let finish = await prepare()
            guard !Task.isCancelled, id == mine else { return }
            sorting = false; finish()
        }
    }
    /// Nimmt Karten in das Buch auf und ordnet alle Karten ein.
    func addMaps(_ stages: [UUID], done: @escaping (String) -> Void = { _ in }) {
        let known = Set(book.pages.compactMap { $0.map?.stage }), fresh = stages.filter { !known.contains($0) }, step = "maps-\(UUID())"
        if !fresh.isEmpty { change(step) { $0.pages += fresh.map(BookSheet.card) } }
        sortMaps(show: stages.first, fresh: Set(fresh), step, done)
    }
    /// Setzt jede Karte links vor die Fotos ihrer Etappe und zeigt danach die gewünschte oder die erste Karte.
    /// Mit `fresh` nur die neuen, alle anderen Karten bleiben an ihrer Stelle. Fotoseiten ändern sich nie.
    func sortMaps(show stage: UUID? = nil, fresh: Set<UUID>? = nil, _ step: String? = nil, _ done: @escaping (String) -> Void = { _ in }) {
        guard active else { return }
        sort { [self] in
            // Alle gewünschten Karten sind schon im Buch: nur hinblättern.
            if fresh?.isEmpty == true { return { [self] in
                if let card = book.pages.first(where: { $0.map != nil && $0.map?.stage == stage }) { page = card.id; slot = nil }
                done("Diese Karte ist schon im Buch")
            } }
            await learnDates(Array(book.used))
            return { [self] in
                let legs = self.legs, fronts = self.fronts, sorted = BookLayout.arrange(book.pages, legs, dates: taken, fronts: fronts, fresh: fresh)
                // Die gewünschte Seitenzahl wächst mit, sonst würde ein neuer Vorschlag das Buch wieder kürzen.
                if let sorted { change(step) { $0.pages = sorted; if $0.wanted != nil { $0.wanted = sorted.count } } }
                let maps = book.pages.filter { $0.map != nil }
                if let card = maps.first(where: { $0.map?.stage == stage }) ?? maps.first { page = card.id; slot = nil }
                let late = maps.count - legs.count - fronts.count, whole = stage.map { fronts.values.contains($0) } ?? false
                let dates = book.pages.flatMap { $0.photos.compactMap { $0 } }.map { taken[$0.file] }
                done(sorted == nil ? (BookLayout.meets(dates, legs) ? "Die Fotos im Buch sind nicht nach Datum geordnet, deshalb stehen die Karten am Ende. Klicke oben auf „Fotos neu verteilen“ und dann auf „Nach Aufnahmedatum“."
                        : "Die Karten stehen am Ende. Zu den Etappen gibt es im Buch keine Fotos mit passendem Aufnahmedatum.")
                    : whole && maps.count > 1 ? "Die Übersichtskarte steht jetzt vor der ersten Etappe" : (maps.count == 1 ? "Die Karte steht" : "Die Karten stehen") + " jetzt links vor den Fotos der Etappe" + (late > 0 ? ", \(late) ohne Datum nicht" : ""))
            }
        }
    }
    /// Verschiebt das Infofeld; nil sucht den Platz wieder selbst.
    func moveInfo(_ page: UUID, _ spot: CGPoint?) { edit(page) { $0.map?.spot = spot } }
    func showInfo(_ page: UUID, _ on: Bool) { edit(page) { $0.map?.bare = on ? nil : true } }
    func deletePage() {
        guard let i = book.pages.firstIndex(where: { $0.id == page }) else { return }
        // Ein Foto über zwei Seiten geht mit beiden.
        let ids = halves(book.pages[i].id) ?? [book.pages[i].id], first = book.pages.firstIndex { $0.id == ids[0] } ?? i
        change { $0.pages.removeAll { ids.contains($0.id) } }
        page = book.pages.isEmpty ? nil : book.pages[min(first, book.pages.count - 1)].id; slot = nil
    }
    func movePage(_ step: Int) {
        guard let id = page, let i = book.pages.firstIndex(where: { $0.id == id }), let to = target(id, step) else { return }
        if let both = halves(id) { change { $0.move(both, before: to) } } else { change { $0.pages.swapAt(i, to) } }
        // In einem großen Buch kann die Seite dabei aus dem Fenster rutschen.
        if let page { DispatchQueue.main.async { [weak self] in self?.zoom?.reveal(page) } }
    }
    func step(_ n: Int) {
        guard !book.pages.isEmpty else { return }
        slot = nil; swapping = nil
        // Vor der ersten Seite liegt das Cover.
        if page == BookCover.id { if n > 0 { page = book.pages[0].id }; return }
        let i = book.pages.firstIndex { $0.id == page } ?? 0
        if i + n < 0, page != nil, book.cover != nil { page = BookCover.id; return }
        page = book.pages[min(book.pages.count - 1, max(0, i + n))].id
    }
}

/// Ausschnitt eines Bildes in einem Feld.
struct CroppedPhoto: View {
    let url: URL, crop: CGRect, size: CGSize
    @ObservedObject private var edits = EditStore.shared
    @State private var bitmap: CGImage?
    @State private var failed = false
    @Environment(\.bookCoarse) private var coarse
    @Environment(\.bookSmall) private var small
    /// Ob das Bild die Form der Fläche hat, auf die es gezeichnet wird. Kleine Vorschauen weichen durch das Runden etwas ab.
    static func fits(_ image: CGSize, _ area: CGSize) -> Bool { abs(image.width/image.height/(area.width/area.height) - 1) < 0.01 }
    var body: some View {
        let full = CGSize(width: size.width/crop.width, height: size.height/crop.height), long = max(full.width, full.height)/coarse
        // Vergrößert braucht es mehr Bildpunkte, sonst wird das Foto unscharf.
        let pixels = small ? 400 : long > 1300 ? 3600 : long > 420 ? 1600 : 800
        ZStack(alignment: .topLeading) {
            Color.gray.opacity(0.25)
            if let bitmap {
                let picture = Image(decorative: bitmap, scale: 1).resizable().interpolation(.high)
                if Self.fits(CGSize(width: bitmap.width, height: bitmap.height), full) {
                    picture.frame(width: full.width, height: full.height).offset(x: -crop.minX*full.width, y: -crop.minY*full.height)
                } else {
                    // Die Maße sind noch unbekannt oder nach einer Bearbeitung veraltet. Lieber kurz angeschnitten als verzerrt.
                    picture.scaledToFill().frame(width: size.width, height: size.height)
                }
            } else if failed {
                Label("Foto fehlt", systemImage: "photo.badge.exclamationmark").font(.caption).foregroundStyle(.secondary).frame(width: size.width, height: size.height)
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
        .task(id: "\(url.path)|\(pixels)|\(edits[url].key)") {
            let found = await PreviewMemory.load(url, pixels: pixels, edit: edits[url])
            if !Task.isCancelled { if let found { bitmap = found }; failed = found == nil }
        }
    }
}

/// Ortsname und Bildunterschrift, gezeichnet wie im Druck.
private struct BookCaption: View {
    let url: URL, slot: CGRect, inside: Bool, format: BookFormat, scale: Double, lettering: BookLettering, dark: Bool
    /// Auch ohne sichtbaren Text fragt die Ansicht nach dem Ort, sonst ließe sich nicht erkennen, ob alle gleich sind.
    let text: String?
    var note: String?
    /// Nur mit eingeschalteten Ortsnamen gehen Koordinaten an Apple.
    let ask: Bool
    @ObservedObject private var places = PlaceNames.shared
    var body: some View {
        let words = [note, text].compactMap { $0 }.joined(separator: ", ")
        Canvas { context, size in
            guard text != nil || note != nil else { return }
            context.withCGContext { c in
                c.translateBy(x: 0, y: size.height); c.scaleBy(x: scale, y: -scale)
                lettering.draw(c, text, slot, inside: inside, format, height: format.height, dark: dark, note: note)
            }
        }.frame(width: format.width*scale, height: format.height*scale).allowsHitTesting(false).accessibilityLabel(words).accessibilityHidden(words.isEmpty)
            .task(id: "\(places.round)|\(url.path)|\(ask)") { if ask { places.want(url) } }.onDisappear { if ask { places.drop(url) } }
    }
}

/// Unsichtbare Fläche über einem gezeichneten Text. Ein Klick öffnet rechts sein Feld.
struct TextSpot: View {
    /// `open` bekommt die angeklickte Stelle in Millimetern, gezählt ab der linken oberen Ecke von `box`.
    let box: CGRect, scale: Double, name: String, open: (CGPoint) -> Void
    var body: some View {
        Color.clear.contentShape(Rectangle()).frame(width: box.width*scale, height: box.height*scale)
            .onHover { ($0 ? NSCursor.pointingHand : NSCursor.arrow).set() }.onTapGesture { open(CGPoint(x: $0.x/scale, y: $0.y/scale)) }.help(name)
            .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel(name).accessibilityAction { open(CGPoint(x: box.width, y: box.height)) }
            .offset(x: box.minX*scale, y: box.minY*scale)
    }
}

/// Eine Seite, so wie sie nach dem Beschnitt aussieht.
struct BookPageView: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet, width: Double
    var frames: SlotFrames?
    @Environment(\.bookPlain) private var plain
    @Environment(\.bookSmall) private var small
    @ObservedObject private var places = PlaceNames.shared
    var body: some View {
        let format = design.format, scale = width/format.trim.width, (slots, named) = design.placed(sheet)
        let labelled = sheet.photos.contains { $0.map { design.book.labels($0.file) } ?? false }
        let lefts = design.lefts(sheet, slots)
        ZStack(alignment: .topLeading) {
            Color(cgColor: BookText.color(design.book.paper(sheet))).contentShape(Rectangle()).onTapGesture { design.page = sheet.id; design.slot = nil; design.text = nil; design.swapping = nil }
                .contextMenu { if design.copied { Button("Text einfügen") { design.pasteText(sheet.id) } } }
            if sheet.map != nil { BookMapView(design: design, sheet: sheet, scale: scale) }
            if sheet.list != nil { StageListView(sheet: sheet, format: format, scale: scale, tours: design.tours, dark: BookPaper.dark(design.book.paper(sheet)), route: design.book.signs?.route) }
            ForEach(Array(slots.enumerated()), id: \.offset) { i, slot in
                let spot = BookDesign.Spot(page: sheet.id, slot: i)
                // Von einem Feld über zwei Seiten liegt hier nur die Hälfte. Gemerkt wird trotzdem das ganze, damit Ziehen und Zoomen stimmen.
                let part = sheet.span == nil ? slot : slot.intersection(format.page)
                field(spot, slot, scale, format).frame(width: part.width*scale, height: part.height*scale)
                    .background { if let frames { GeometryReader { geo in
                        let own = geo.frame(in: .named("book")), k = own.width/part.width
                        let frame = sheet.span == nil ? own : CGRect(x: own.minX + (slot.minX - part.minX)*k, y: own.minY, width: slot.width*k, height: own.height)
                        Color.clear.onAppear { frames.rects[spot] = frame }.onDisappear { frames.rects[spot] = nil }.onChange(of: frame) { _, now in frames.rects[spot] = now }
                    } } }
                    .offset(x: part.minX*scale, y: part.minY*scale)
                if i < sheet.photos.count, let photo = sheet.photos[i], !small, labelled || lefts[i] != nil {
                    BookCaption(url: design.url(photo.file), slot: slot, inside: sheet.inside(i, slots, format), format: format, scale: scale, lettering: design.book.lettering ?? BookLettering(), dark: BookPaper.dark(design.book.paper(sheet)), text: named[i], note: lefts[i], ask: labelled)
                    if !plain, design.swapping == nil {
                        let at = (design.book.lettering ?? BookLettering()).areas(named[i], slot, inside: sheet.inside(i, slots, format), format, note: lefts[i])
                        if let box = at.note { TextSpot(box: box, scale: scale, name: design.book.note(photo.file) == nil ? "Datum ändern" : "Bildunterschrift ändern") { p in
                            design.open(.note, page: sheet.id, slot: i, caret: design.book.notes?[photo.file].flatMap { (design.book.lettering ?? BookLettering()).index($0.text, at: p.x, inside: sheet.inside(i, slots, format)) })
                        } }
                        if let box = at.place { TextSpot(box: box, scale: scale, name: "Ortsbeschriftung ändern") { _ in design.open(.place, page: sheet.id, slot: i) } }
                    }
                }
            }
            ForEach(sheet.words) { BookTextView(design: design, page: sheet.id, text: $0, scale: scale, frames: frames) }
            if !plain, let placing = design.placing {
                Color.clear.contentShape(Rectangle())
                    .onContinuousHover { phase in if case .active = phase { NSCursor.crosshair.set() } else { NSCursor.arrow.set() } }
                    .onTapGesture { design.addText(placing.style, on: sheet.id, at: CGPoint(x: $0.x/scale, y: $0.y/scale)) }
                    .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel("Text auf diese Seite setzen")
            }
        }
        .frame(width: format.width*scale, height: format.height*scale, alignment: .topLeading)
        .offset(x: -format.bleed*scale, y: -format.bleed*scale)
        .frame(width: width, height: format.trim.height*scale, alignment: .topLeading).clipped()
        .environment(\.colorScheme, .light)
        .task(id: design.datesKey(sheet)) { if !small { await design.wantDates(sheet) } }
    }
    @ViewBuilder private func field(_ spot: BookDesign.Spot, _ slot: CGRect, _ scale: Double, _ format: BookFormat) -> some View {
        let photo = spot.slot < sheet.photos.count ? sheet.photos[spot.slot] : nil
        let crop = photo?.crop(image: photo.flatMap { design.aspect($0.file) } ?? slot.width/slot.height, slot: slot.width/slot.height) ?? CGRect(x: 0, y: 0, width: 1, height: 1), seen = sheet.seen(slot, crop, format)
        let size = CGSize(width: seen.slot.width*scale, height: seen.slot.height*scale)
        let chosen = design.slot == spot.slot && design.page != nil && (design.page == spot.page || design.page == sheet.span?.other)
        ZStack {
            if let photo {
                CroppedPhoto(url: design.url(photo.file), crop: seen.crop, size: size).id(photo.file)
                if !plain, sheet.span?.right != true, design.coarse(photo, slot) {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout).padding(5 + format.bleed*scale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).help("Zu wenig Bildpunkte für diese Größe. Das Foto kann im Druck unscharf wirken.")
                }
            } else if !plain {
                // Auf einer reinen Textseite tritt das leere Feld zurück, nimmt aber weiter ein Foto auf.
                Rectangle().fill(Color.gray.opacity(sheet.solo ? 0 : 0.12)).overlay { Rectangle().strokeBorder(.gray.opacity(sheet.solo ? 0.25 : 0.6), style: StrokeStyle(lineWidth: 1, dash: [5])) }
                if !sheet.solo { Image(systemName: "plus").foregroundStyle(.gray) }
            } else if small, !sheet.solo { Rectangle().fill(Color.gray.opacity(0.35)) }
            if !plain, chosen && !design.framing || design.swapping == spot { Rectangle().inset(by: format.bleed*scale*(sheet.layout.style == .bleed || sheet.own != nil && !format.trim.contains(slot) ? 1 : 0)).strokeBorder(design.swapping == spot ? .orange : Color.accentColor, lineWidth: 3)
                // Der Rahmen läuft um beide Seiten, nicht durch die Mitte.
                .frame(width: slot.width*scale, height: slot.height*scale).offset(x: (slot.midX - seen.slot.midX)*scale).frame(width: size.width, height: size.height).allowsHitTesting(false) }
        }.contentShape(Rectangle()).onTapGesture { design.select(spot) }.simultaneousGesture(TapGesture(count: 2).onEnded { if !plain { design.frame(spot) } })
            .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel(photo.map { "Foto " + design.url($0.file).lastPathComponent } ?? "Leeres Feld")
            .contextMenu {
                if let photo {
                    Button("Tauschen") { design.swapping = nil; design.select(spot); design.swapping = spot }
                    if let slot = design.book.cover?.titleSlot { Button("Als Titelfoto auf das Cover") { design.place(photo.file, .init(page: BookCover.id, slot: slot)) }.help("Das Foto bleibt auch auf dieser Seite") }
                    Button("Ausschnitt ändern") { design.inspect(spot); design.framing = true }
                    Button("Eigenschaften zeigen") { design.inspect(spot) }
                    Toggle("Ortsbeschriftung zeigen", isOn: Binding(get: { design.showsCaption(photo.file) }, set: { design.setCaption(photo.file, $0) }))
                    if design.land(photo.file) != nil { Toggle("Land zum Ort schreiben", isOn: Binding(get: { design.showsCountry(photo.file) }, set: { design.setCountry(photo.file, $0) })) }
                    Button("Von der Seite nehmen") { design.clear(spot) }
                    Button("Aus dem Fotobuch entfernen") { design.remove(photo.file) }
                    if design.copied { Button("Text einfügen") { design.pasteText(spot.page) } }
                    Divider()
                    Button("Ort und Datum festlegen …") { design.note(photo.file) }
                    PhotoMapMenu(url: design.url(photo.file))
                    Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([design.url(photo.file)]) }
                } else if design.copied { Button("Text einfügen") { design.pasteText(spot.page) } }
            }
    }
}

/// Wo die Bildfelder gerade liegen. Bewusst nicht beobachtet, damit das Merken nichts neu zeichnet.
final class SlotFrames {
    var rects = [BookDesign.Spot: CGRect]()
    /// Texte liegen über den Fotos. Wer dort zu ziehen beginnt, meint den Text.
    var texts = [UUID: CGRect]()
    func onText(_ p: CGPoint) -> Bool { texts.values.contains { $0.insetBy(dx: -9, dy: 0).contains(p) } }
    /// Sichtbarer Bereich der Seiten. Felder, die unter der Leiste liegen, zählen nicht als Ziel.
    var visible = CGRect.infinite
    func spot(at p: CGPoint) -> BookDesign.Spot? { visible.contains(p) ? rects.filter { $0.value.contains(p) }.keys.max { $0.slot < $1.slot } : nil }
}

/// Fotos, die ein leeres Buch auf einen Klick füllen.
struct BookOffer: Identifiable { let title: String, photos: [String]; var id: String { title } }

struct BookDesignView: View {
    @ObservedObject var design: BookDesign
    let width: Double
    /// Ändert die Seitenbreite beim Zoomen.
    var resize: (Double) -> Void = { _ in }
    /// Womit sich ein leeres Buch füllen lässt.
    var offers = [BookOffer]()
    var fill: ([String]) -> Void = { _ in }
    @State private var slots = SlotFrames()
    @State private var zoom = BookZoom()
    /// Meldet, sobald beim Scrollen andere Seiten ins Bild kommen.
    @State private var turn = BookTurn()
    @State private var dragged: String?
    @State private var point = CGPoint.zero
    @State private var target: BookDesign.Spot?
    @AppStorage("bookTab") private var tab = BookSide.Tab.layout
    @GestureState private var dragging = false
    @StateObject var mover = BookMover()
    private var moving: BookMove? { mover.moving }
    /// Das Foto am Anfang, solange sein Ausschnitt gezogen wird.
    @State private var pulled: BookPhoto?
    /// Platz für die Knöpfe rechts in der Leiste unter dem Buch.
    @State private var side = 400.0
    /// Höhe der ganzen Ansicht.
    @State private var tall = 800.0
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if design.loading { ProgressView("Fotobuch wird geöffnet …").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if design.book.pages.isEmpty { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else { pages }
                // In sehr niedrigen Fenstern zählt der Platz für die Seite.
                if !design.loading, !design.book.pages.isEmpty, tall > 460 {
                    VStack(spacing: 0) { BookStrip(design: design, place: zoom.place) { zoom.reveal($0) }; Divider().padding(.horizontal, 14); status }.glassPanel().padding(Glass.gap)
                } else if !design.loading { status.glassPanel().padding(Glass.gap) }
            }.onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 }
            BookSide(design: design) { name in AnyGesture(drag(name) { design.bring(name, to: $0) }) }.frame(width: 270).glassPanel().padding([.vertical, .trailing], Glass.gap)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .coordinateSpace(name: "book")
        .overlay(alignment: .topLeading) {
            // Zeigt beim Ziehen, wo das Foto landet.
            if dragged != nil, let target, let box = slots.rects[target]?.intersection(slots.visible), !box.isNull {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 4).background(Color.accentColor.opacity(0.2)).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY).allowsHitTesting(false)
            }
        }
        .overlay { if let moving {
            HStack(spacing: 1) { ForEach(design.book.pages.filter { moving.ids.contains($0.id) }) { BookPageView(design: design, sheet: $0, width: 120) } }
                .environment(\.bookPlain, true).fixedSize().shadow(radius: 7).position(moving.point).allowsHitTesting(false)
        } }
        .overlay(alignment: .topLeading) {
            // Zeigt beim Verschieben, wohin die Seite kommt.
            if let line = moving?.goal?.line.offsetBy(dx: slots.visible.minX - zoom.offset.x, dy: slots.visible.minY - zoom.offset.y).intersection(slots.visible), !line.isNull {
                Capsule().fill(Color.accentColor).frame(width: line.width, height: line.height).offset(x: line.minX, y: line.minY).allowsHitTesting(false)
            }
            // Mit dieser Seite tauscht die gezogene Karte.
            if let onto = moving?.onto, design.halves(onto) == nil, let box = zoom.pages[onto]?.intersection(slots.visible), !box.isNull {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 4).background(Color.accentColor.opacity(0.2)).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY).allowsHitTesting(false)
            }
        }
        .overlay { if let dragged { CroppedPhoto(url: design.url(dragged), crop: CGRect(x: 0, y: 0, width: 1, height: 1), size: thumb(dragged, 100)).shadow(radius: 6).position(point).allowsHitTesting(false) } }
        .frame(maxWidth: .infinity, maxHeight: .infinity).onChange(of: dragging) { _, on in if !on { dragged = nil; target = nil; pulled = nil; mover.cancel(); DispatchQueue.main.async { design.infoMoves = false } } }
        // Ein Klick auf einen Text zeigt seine Einstellungen. Danach geht es mit dem Layout der Seite weiter.
        .onChange(of: design.text) { _, now in if now != nil { tab = .text } else if tab == .text, design.placing == nil { tab = .layout } }
        .onChange(of: design.details) { _, _ in tab = .layout }
        .onChange(of: design.asks) { _, _ in tab = .text }
    }
    private func thumb(_ name: String, _ height: Double) -> CGSize { CGSize(width: height*min(2.5, max(0.4, design.aspect(name) ?? 1.5)), height: height) }
    private func drag(_ name: String, _ drop: @escaping (BookDesign.Spot) -> Void) -> some Gesture<DragGesture.Value> {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("book")).updating($dragging) { _, state, _ in state = true }
            .onChanged { dragged = name; point = $0.location; target = slots.spot(at: point) }
            .onEnded { value in if let spot = slots.spot(at: value.location) { drop(spot) }; dragged = nil }
    }
    private var empty: some View {
        ContentUnavailableView {
            Label(design.picks.isEmpty ? "Dieses Fotobuch ist noch leer" : "Noch keine Seiten", systemImage: "book.pages")
        } description: {
            Text(design.picks.isEmpty ? offers.isEmpty ? "Öffne links einen Ordner mit Fotos und komm dann hierher zurück." : "Wähle, welche Fotos hinein sollen. Die App verteilt sie gleich auf Seiten, und du kannst danach alles ändern." : "Die App kann die Fotos dieses Buchs automatisch auf Seiten verteilen.")
        } actions: {
            if !design.picks.isEmpty { Button("Fotos auf Seiten verteilen") { design.propose() }.buttonStyle(.borderedProminent).controlSize(.large) }
            else { ForEach(offers) { offer in
                if offer.id == offers.first?.id { Button(offer.title) { fill(offer.photos) }.buttonStyle(.borderedProminent).controlSize(.large) } else { Button(offer.title) { fill(offer.photos) } }
            } }
        }
    }
    private var pages: some View {
        GeometryReader { room in
            let trim = design.format.trim
            let grid = BookGrid(width: width, room: room.size, page: trim.height/trim.width, cover: design.shape.map { $0.trim.height/$0.trim.width }, spreads: design.spreads.count)
            let spreads = design.spreads, extra = grid.cover == nil ? 0 : 1
            // Immer beide Richtungen: Ein Wechsel mitten im Zoomen lässt das Buch springen.
            ScrollView([.vertical, .horizontal]) {
                BookTurning(turn: turn) { ZStack(alignment: .topLeading) {
                    BookZoomPad(zoom: zoom)
                    ForEach(drawn(grid, extra), id: \.self) { n in
                        let at = grid.origin(n)
                        Group {
                            if n < extra, let shape = design.shape { cover(shape) }
                            else if spreads.indices.contains(n - extra) {
                                HStack(alignment: .top, spacing: 1) { ForEach(0..<2, id: \.self) { side in sheet(spreads[n - extra][side], number: (n - extra)*2 + side) } }
                                    .overlay(alignment: .bottom) { if let left = spreads[n - extra][0], let right = spreads[n - extra][1] { grip([left.id, right.id], (n - extra)*2 - 1).frame(height: BookGrid.label - 5) } }
                            }
                        }.offset(x: at.x, y: at.y)
                    }
                    if let at = framed(grid) { HiddenPart(url: design.url(at.photo.file), part: at.photo.crop(image: design.aspect(at.photo.file) ?? at.slot.width/at.slot.height, slot: at.slot.width/at.slot.height), slot: at.slot, seen: at.seen) }
                }.frame(width: grid.size.width, height: grid.size.height, alignment: .topLeading) }
            }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // Die Seiten laufen unter den Glasflächen weiter.
            .scrollClipDisabled()
            .background { GeometryReader { geo in
                let area = geo.frame(in: .named("book"))
                Color.clear.onAppear { slots.visible = area; zoom.visible = area }.onChange(of: area) { _, now in slots.visible = now; zoom.visible = now }
            } }
            .onAppear {
                zoom.resize = resize; zoom.refresh = { [turn] in turn.count += 1 }; zoom.chosen = { [weak design] in design?.page }; zoom.ids = { design.book.pages.map(\.id) }; zoom.shortcut = { design.shortcut($0) }; zoom.photo = { gesture($0, at: $1) }
                design.magnify = { magnify($0, live: $1) }; design.zoom = zoom
                if design.opened { design.opened = false; zoom.fresh = true; zoom.first = design.page == design.book.pages.first?.id ? nil : design.page; DispatchQueue.main.async { zoom.fill() } }
                else if let id = design.page, id != design.book.pages.first?.id { DispatchQueue.main.async { zoom.reveal(id) } } else { zoom.middle() }
            }
            .onDisappear { design.magnify = nil }
            .onChange(of: room.size) { old, now in if zoom.fresh { zoom.fill() } else if old.width != now.width { zoom.resized(old.width, now.width) } }
            .onChange(of: design.page) { _, id in
                guard let id else { return }
                // Vergrößert soll ein Klick auf eine sichtbare Seite nichts verrutschen lassen.
                if let r = zoom.pages[id], r.intersects(zoom.visible), r.height > zoom.visible.height*0.8 || grid.need > room.size.width { return }
                zoom.reveal(id)
            }
        }
        // Der schmale Rand hält die Seiten neben der Seitenleiste. Sonst reichen sie unter sie, und die Mitte stimmt nicht.
        .padding(.leading, 1)
    }
    /// Zoom über Tasten und Lupen. Die gewählte Seite bleibt an ihrem Platz, ohne Auswahl die Mitte. nil zeigt eine Doppelseite ganz.
    private func magnify(_ factor: Double?, live: Bool) {
        let area = zoom.visible, middle = CGPoint(x: area.midX, y: area.midY), chosen = design.page.flatMap { zoom.pages[$0] }.map { $0.intersection(area) }.flatMap { $0.isEmpty ? nil : $0 }
        if let factor {
            let text = design.text.flatMap { slots.texts[$0] }.map { $0.intersection(area) }.flatMap { $0.isEmpty ? nil : $0 }
            zoom.scale(factor, at: (text ?? chosen).map { CGPoint(x: $0.midX, y: $0.midY) } ?? middle, live: live); return
        }
        let trim = design.format.trim, near = zoom.pages.filter { $0.value.intersects(area) }.min { hypot($0.value.midX - middle.x, $0.value.midY - middle.y) < hypot($1.value.midX - middle.x, $1.value.midY - middle.y) }?.key
        guard let page = (chosen == nil ? nil : design.page) ?? near ?? design.page ?? design.book.pages.first?.id else { return }
        // Gerade Seiten liegen links, die Mitte der Doppelseite ist also ihr rechter Rand.
        let left = design.book.pages.firstIndex { $0.id == page }.map { $0 % 2 == 1 } ?? false
        zoom.center(page, u: page == BookCover.id ? 0.5 : left ? 1 : 0, v: 0.5, width: BookZoom.fit(area.size, ratio: trim.width/trim.height))
    }
    private var photosRest: Bool { tab == .text || design.text != nil }
    /// Dieselbe Bewegung auf Seiten und Cover: ein Foto auf ein anderes Feld ziehen.
    private func move(_ page: UUID) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("book")).updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                if design.framing, let box = spot(value.startLocation, page), pulled != nil || box == design.marked && !slots.onText(value.startLocation), let photo = design.photo, let rect = slots.rects[design.marked ?? box] {
                    if pulled == nil { pulled = photo }
                    guard let from = pulled else { return }
                    design.adjust { $0.pull(from: from, by: value.translation, size: rect.size, image: design.aspect(photo.file) ?? rect.width/rect.height) }
                    return
                }
                // Eine Karte oder Etappenliste füllt ihre Seite, also geht die ganze Seite mit. Das Infofeld hat seine eigene Bewegung.
                if let i = design.book.pages.firstIndex(where: { $0.id == page }), design.book.pages[i].map != nil || design.book.pages[i].list != nil {
                    if design.infoMoves { mover.cancel() }
                    else if moving != nil || design.text == nil && design.placing == nil && !slots.onText(value.startLocation) { mover.drag([page], from: i, to: value.location, zoom, swaps: true) }
                    return
                }
                // Wer gerade Texte bearbeitet, soll nicht aus Versehen ein Foto verschieben.
                if photosRest || slots.onText(value.startLocation) { return }
                if dragged == nil, let spot = spot(value.startLocation, page), let photo = design.book[page, spot.slot] { dragged = photo.file }
                point = value.location
                target = dragged == nil ? nil : slots.spot(at: point)
            }
            .onEnded { value in
                if moving?.swaps == true { mover.drop(design, zoom) }
                if dragged != nil, let from = spot(value.startLocation, page), let to = slots.spot(at: value.location) { design.swap(from, to) }
                dragged = nil; pulled = nil
            }
    }
    /// Gesten über dem Foto, dessen Ausschnitt gerade gewählt wird. Überall sonst gelten sie den Seiten.
    private func gesture(_ move: PhotoGestures.Move, at p: CGPoint) -> Bool {
        guard design.framing, let photo = design.photo, let spot = design.marked, let r = slots.rects[spot], r.contains(p), r.width > 0, r.height > 0 else { return false }
        let image = design.aspect(photo.file) ?? r.width/r.height
        design.adjust { q in
            switch move {
            case .zoom(let factor): q.zoom(by: factor, at: CGPoint(x: (p.x - r.minX)/r.width, y: (p.y - r.minY)/r.height), image: image, slot: r.width/r.height)
            case .shift(let way): q.pull(from: q, by: way, size: r.size, image: image)
            }
        }
        return true
    }
    /// Wo das Foto, dessen Ausschnitt gewählt wird, zwischen allen Seiten liegt, und welcher Teil des Felds auf der Seite zu sehen ist.
    private func framed(_ grid: BookGrid) -> (photo: BookPhoto, slot: CGRect, seen: CGRect)? {
        guard design.framing, let photo = design.photo, let page = design.page, let r = zoom.frame(page, in: grid), let f = design.frame, let trim = page == BookCover.id ? design.shape?.trim : design.format.trim else { return nil }
        let k = r.width/trim.width, slot = CGRect(x: r.minX + (f.minX - trim.minX)*k, y: r.minY + (f.minY - trim.minY)*k, width: f.width*k, height: f.height*k)
        // Über zwei Seiten bleibt die Seite daneben mit frei.
        let both = design.current?.span.flatMap { zoom.frame($0.other, in: grid) }.map { r.union($0) } ?? r, seen = slot.intersection(both)
        return seen.isNull || slot.height <= 0 ? nil : (photo, slot, seen)
    }
    /// Gezeichnet wird, was zu sehen ist. Seiten, die gerade verschoben werden, bleiben dabei, sonst bräche das Ziehen beim Rollen ab.
    private func drawn(_ grid: BookGrid, _ extra: Int) -> [Int] {
        let range = zoom.range(grid), held = moving.map { ($0.from + 1)/2 + extra }
        return Array(range) + (held.flatMap { range.contains($0) || $0 >= grid.count ? nil : [$0] } ?? [])
    }
    /// Der Griff unter einer Seite oder, mit zwei Seiten, in der Mitte darunter.
    private func grip(_ ids: [UUID], _ from: Int) -> some View {
        let double = ids.count == 2, step = double ? 2 : 1, count = design.book.pages.count
        // Ein Foto über zwei Seiten nimmt immer beide mit.
        let both = double ? nil : design.halves(ids[0]), taken = both ?? ids, start = both.flatMap { b in design.book.pages.firstIndex { $0.id == b[0] } } ?? from
        return PageGrip(title: double ? (width >= 240 ? "Doppelseite" : "") : "\(from + 1)", double: double, on: !double && design.page == ids[0])
            .onTapGesture { design.page = ids[0]; design.slot = nil; design.text = nil; design.swapping = nil }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("book")).updating($dragging) { _, state, _ in state = true }
                .onChanged { mover.drag(taken, from: start, to: $0.location, zoom) }
                .onEnded { _ in mover.drop(design, zoom) })
            .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel(double ? "Doppelseite \(from + 1) und \(from + 2)" : "Seite \(from + 1)")
            .accessibilityAction(named: "Nach vorn schieben") { if both != nil { design.page = ids[0]; design.movePage(-1) } else if from >= step { design.move(ids, before: from - step) } }
            .accessibilityAction(named: "Nach hinten schieben") { if both != nil { design.page = ids[0]; design.movePage(1) } else if from + 2*step <= count { design.move(ids, before: from + 2*step) } }
    }
    @ViewBuilder private func cover(_ shape: CoverShape) -> some View {
        let wide = width*2 + 1
        VStack(spacing: 5) {
            if let cover = design.book.cover {
                CoverView(design: design, cover: cover, shape: shape, width: wide, frames: slots)
                    .overlay { if design.page == BookCover.id { Rectangle().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1.5).allowsHitTesting(false) } }
                    .pageShadow()
                    .simultaneousGesture(move(BookCover.id))
            } else {
                Button { design.addCover() } label: {
                    Label("Cover gestalten", systemImage: "book.closed").font(.callout)
                        .frame(width: wide, height: wide*shape.trim.height/shape.trim.width).background(Color.gray.opacity(0.08))
                        .overlay { Rectangle().strokeBorder(.gray.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5])) }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Vorderseite, Buchrücken und Rückseite gestalten")
            }
            Text("Cover").font(.caption).foregroundStyle(.secondary).frame(height: BookGrid.label - 5)
        }
    }
    @ViewBuilder private func sheet(_ page: BookSheet?, number: Int) -> some View {
        if let page {
            VStack(spacing: 5) {
                BookPageView(design: design, sheet: page, width: width, frames: slots)
                    .overlay { if design.page == page.id || design.page != nil && design.page == page.span?.other { Rectangle().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1.5).allowsHitTesting(false) } }
                    .pageShadow()
                    .simultaneousGesture(move(page.id))
                grip([page.id], number - 1).frame(height: BookGrid.label - 5)
            }.opacity(moving?.ids.contains(page.id) == true ? 0.35 : 1).id(page.id)
        } else { Color.clear.frame(width: width, height: 1) }
    }
    private func spot(_ p: CGPoint, _ page: UUID) -> BookDesign.Spot? {
        slots.rects.filter { $0.key.page == page && $0.key.slot < design.book.slots(page) && $0.value.contains(p) }.map(\.key).max { $0.slot < $1.slot }
    }
    private var status: some View {
        let none = design.book.pages.isEmpty
        // Links und rechts gleich viel Platz, so bleibt die Seite in der Mitte.
        return HStack(spacing: 12) {
            HStack {
                // Immer an derselben Stelle zu sehen, egal was rechts gerade gezeigt wird.
                if !none {
                    Button { design.addPage() } label: { Label("Doppelseite hinzufügen", systemImage: "plus").font(.body.weight(.medium)) }
                        .buttonStyle(.borderedProminent).controlSize(.large).fixedSize()
                        .help(design.current == nil ? "Zwei leere Seiten am Ende einfügen" : "Zwei leere Seiten hinter der gewählten Doppelseite einfügen")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            BookPlaceButton(design: design, place: zoom.place)
            // Wird es eng, fällt erst das Format weg, dann eine Beschriftung nach der anderen.
            // Bewusst kein ViewThatFits: Das probiert beim Scrollen mit jeder Seite alle Fassungen neu durch, und das Buch ruckelt.
            let form = none ? .format : BarForm.fitting(side, format: design.format.name)
            HStack(spacing: form == .icons ? 10 : 16) {
                if form == .format { Text(design.format.name).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
                if !none { PageMoveButtons(design: design, named: form <= .named); PageDeleteButton(design: design, place: zoom.place, named: form != .icons) }
            }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { side = $0 }
        }.font(.callout).padding(.horizontal, 14).padding(.vertical, 9)
    }
}

/// Zeichnet beim Scrollen nur die Seiten neu, nicht auch die Einstellungen und Leisten daneben.
@MainActor final class BookTurn: ObservableObject { @Published var count = 0 }
private struct BookTurning<Content: View>: View {
    @ObservedObject var turn: BookTurn
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}
private extension View {
    /// Schatten eines schlichten Rechtecks. Ein Schatten der Seite selbst müsste in jedem Bild aus allen Fotos neu berechnet werden.
    func pageShadow() -> some View { background { Rectangle().fill(.white).shadow(color: .black.opacity(0.25), radius: 3, y: 1) } }
}

/// Wie ausführlich die Knöpfe rechts in der Leiste unter dem Buch beschriftet sind.
enum BarForm: Int, Comparable {
    case format, named, short, icons
    /// Breite ohne den Namen des Formats, gemessen mit etwas Luft.
    var need: Double { self == .icons ? 0 : self == .short ? 280 : 400 }
    static func < (a: BarForm, b: BarForm) -> Bool { a.rawValue < b.rawValue }
    static func fitting(_ room: Double, format: String) -> BarForm {
        let name = (format as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .callout)]).width + 20
        return room >= named.need + name ? .format : room >= named.need ? .named : room >= short.need ? .short : .icons
    }
}

/// Zeigt, auf welcher Seite man gerade ist, und öffnet das Fenster für die Seitenzahl.
struct BookPlaceButton: View {
    @ObservedObject var design: BookDesign
    @ObservedObject var place: BookPlace
    @State private var asks = false
    var body: some View {
        let hint = design.book.pages.isEmpty ? nil : design.pageHint
        Button { asks = true } label: {
            Label {
                VStack(alignment: .leading, spacing: 0) {
                    Text(place.title(design)).monospacedDigit()
                    if hint != nil, let limit = design.pageLimit { Text(limit).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                if hint == nil { Image(systemName: "book.pages") } else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }.font(.body.weight(.medium))
        }
        .controlSize(.large).fixedSize().help((hint.map { $0 + " " } ?? "") + "Klicke, um die Anzahl der Seiten zu ändern.")
        .accessibilityHint(hint ?? "")
        .popover(isPresented: $asks, arrowEdge: .top) { PageCountPanel(design: design) { asks = false; design.leaveField() } }
    }
}

/// Zeigt nur, was zum Angeklickten passt: bei einem Foto seine Befehle, beim Titel die Schrift, sonst Layout und Farbe der Seite.
struct BookPanel: View {
    @ObservedObject var design: BookDesign
    @ObservedObject private var places = PlaceNames.shared
    /// Layouts mit einer anderen Anzahl von Fotos sind zuerst eingeklappt.
    @AppStorage("bookMoreLayouts") private var more = false
    static let below = "unter dem Foto"
    var body: some View {
        ScrollViewReader { reader in ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if design.page == BookCover.id, let cover = design.book.cover, let shape = design.shape {
                    if let slot = design.slot, let photo = cover.shown(slot) { back("Layout des Covers"); details(photo) }
                    else { CoverPanel(design: design, cover: cover, shape: shape) }
                } else if let sheet = design.current, let i = design.book.pages.firstIndex(where: { $0.id == sheet.id }) {
                    if let photo = design.photo { back("Layout der Seite \(i + 1)"); details(photo) } else { page(sheet, i + 1) }
                } else { Text(design.book.pages.isEmpty ? "Sobald Fotos im Buch sind, wählst du hier, wie jede Seite aussieht." : "Klicke auf ein Foto, um es anzupassen, oder auf den Rand einer Seite, um ihr Layout zu ändern.").foregroundStyle(.secondary) }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        // Wer auf den Text unter einem Foto klickt, sieht gleich die Einstellungen dazu.
        .onAppear { if design.field == .note || design.field == .place { DispatchQueue.main.async { reader.scrollTo(Self.below, anchor: .top) } } }
        // Ein Doppelklick beginnt wieder oben, dort stehen die Eigenschaften. Ebenso der Wechsel zwischen Foto, Titel und Seite.
        }.id("\(design.details)|\(design.photo != nil)|\(design.titling)")
    }
    private func back(_ title: String) -> some View { PanelBack(title: title) { design.leaveField(); design.swapping = nil; design.slot = nil } }
    @ViewBuilder private func page(_ sheet: BookSheet, _ number: Int) -> some View {
        PanelHead("Seite \(number)")
        if sheet.map != nil { MapPanel(design: design, sheet: sheet) }
        else {
            if sheet.list == nil { layouts(sheet); Divider() }
            PanelHead("Inhalt")
            ContentChoice(design: design, sheet: sheet)
            if let list = sheet.list { Divider(); StageListPanel(design: design, page: sheet.id, list: list, tours: design.tours) }
            Divider()
            PaperRow(design: design, sheet: sheet)
        }
    }
    @ViewBuilder private func layouts(_ sheet: BookSheet) -> some View {
        let count = sheet.photos.count
        PanelHead("Layout")
        if design.cuts(sheet) { whole(sheet) }
        group(sheet, count)
        OwnLayouts(design: design, sheet: sheet)
        SpanChoice(design: design, sheet: sheet)
        DisclosureGroup(isExpanded: $more) {
            VStack(alignment: .leading, spacing: 10) { ForEach((0...7).filter { $0 != count }, id: \.self) { group(sheet, $0) } }.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
        } label: { Text("Mehr oder weniger Fotos").contentShape(Rectangle()).onTapGesture { more.toggle() } }
    }
    /// Jedes Bildchen zeigt diese Seite mit ihren Fotos, so wie sie mit dem Layout aussieht.
    @ViewBuilder private func group(_ sheet: BookSheet, _ n: Int) -> some View {
        let options = design.options(sheet, n)
        if !options.isEmpty {
            PanelPart(n == 0 ? "Ohne Foto" : n == 1 ? "1 Foto" : "\(n) Fotos")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(114), spacing: 10), count: 2), alignment: .leading, spacing: 10) {
                ForEach(options, id: \.template.id) { t, _, on in
                    Button { design.apply(t) } label: {
                        SmallPage(design: design, sheet: BookDesign.trial(sheet, t), width: 108).overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray.opacity(0.5), lineWidth: on ? 3 : 1) }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(t.name).accessibilityLabel(t.name).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
    @ViewBuilder private func whole(_ sheet: BookSheet) -> some View {
        let cut = design.book.pages.filter(design.cuts)
        Text(sheet.photos.count == 1 ? "Das Foto auf dieser Seite ist angeschnitten." : "Auf dieser Seite sind Fotos angeschnitten.").font(.callout).fixedSize(horizontal: false, vertical: true)
        Button("Auf dieser Seite ganz zeigen") { design.showWhole([sheet]) }
        if cut.count > 1 { Button("Im ganzen Buch (\(cut.count) Seiten)") { design.showWhole(cut) } }
        Text("Jedes Foto bleibt auf seiner Seite, nur die Felder passen sich an.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func details(_ photo: BookPhoto) -> some View {
        if design.frame != nil { PhotoDetails(design: design, file: photo.file).id(photo.file) }
    }
}

/// Der verborgene Teil eines Fotos, blass rund um sein Feld, solange sein Ausschnitt gewählt wird. Im Buch und im Layoutfenster gleich.
struct HiddenPart: View {
    let url: URL, part: CGRect
    /// Das Feld in Punkten und was davon auf der Seite zu sehen ist.
    let slot: CGRect, seen: CGRect
    var body: some View {
        let full = CGSize(width: slot.width/part.width, height: slot.height/part.height), from = CGPoint(x: part.minX*full.width, y: part.minY*full.height)
        // Nur was auf der Seite liegt, bleibt frei. Der Beschnitt darum gehört schon zum verborgenen Teil.
        let hole = CGRect(x: from.x + seen.minX - slot.minX, y: from.y + seen.minY - slot.minY, width: seen.width, height: seen.height)
        CroppedPhoto(url: url, crop: CGRect(x: 0, y: 0, width: 1, height: 1), size: full).id(url).opacity(0.35)
            .mask { Path { p in p.addRect(CGRect(origin: .zero, size: full)); p.addRect(hole) }.fill(style: FillStyle(eoFill: true)) }
            .overlay(alignment: .topLeading) { Rectangle().strokeBorder(.orange, lineWidth: 3).frame(width: hole.width, height: hole.height).offset(x: hole.minX, y: hole.minY) }
            .offset(x: slot.minX - from.x, y: slot.minY - from.y).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Das angeklickte Foto groß, darunter Name, Aufnahme und Ort. Den Ausschnitt wählt man am Foto selbst, siehe `HiddenPart` und `PhotoGestures`. Steht in „Layout“ und „Fotos“ ganz oben und sieht dort gleich aus.
struct PhotoDetails: View {
    @ObservedObject var design: BookDesign
    let file: String
    @AppStorage(BookDesign.swapFillsKey) private var fills = false
    @ObservedObject private var places = PlaceNames.shared
    @State private var date: Date?
    @State private var ready = false
    var body: some View {
        let url = design.url(file), shown = design.showsCaption(file), place = PhotoNotes.shared[url]?.place ?? places.places[url]
        // Steht es im Buch, dann mit seinem Ausschnitt.
        let photo = design.photo.flatMap { $0.file == file ? $0 : nil }, frame = photo == nil ? nil : design.frame
        VStack(alignment: .leading, spacing: 10) {
        PanelHead("Foto")
        picture(url, photo, frame)
        if let photo, let frame {
            if design.coarse(photo, frame) { Label("Zu wenig Bildpunkte für diese Größe. Nimm ein kleineres Feld oder verkleinere den Zoom.", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            moves
        }
        if let text = design.twice(file) { PanelNote(text) }
        PanelPart("Aufnahme").padding(.top, 4)
        VStack(alignment: .leading, spacing: 4) {
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(url.path)
            if ready { Label(date?.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "de_DE"))) ?? "Kein Aufnahmedatum", systemImage: "calendar") }
            if let place { Label(place.text(country: true), systemImage: "mappin") } else if places.knows(url) { Label("Kein Ort bekannt", systemImage: "mappin.slash") }
        }.font(.callout)
            .task(id: "\(file)|\(design.renewed)") { let found = await Task.detached { captureDate(url) }.value; if !Task.isCancelled { date = found; ready = true } }
        Button("Ort und Datum festlegen …") { design.note(file) }.controlSize(.small)
        // Auf dem Cover gibt es keine Ortsnamen.
        if photo != nil, design.page != BookCover.id {
            PanelPart("Unter dem Foto").padding(.top, 4).id(BookPanel.below)
            Toggle("Ortsbeschriftung zeigen", isOn: Binding(get: { shown }, set: { design.setCaption(file, $0) })).help("Den Ortsnamen zu diesem Foto schreiben. Dafür gehen seine Koordinaten an Apple.")
            // Immer zu sehen, damit der Schalter nicht gesucht werden muss. Geht er gerade nicht, steht der Grund darunter.
            let land = design.land(file)
            Toggle("Land zum Ort schreiben", isOn: Binding(get: { land != nil && design.showsCountry(file) }, set: { design.setCountry(file, $0) })).disabled(land == nil)
                .help(land.map { "Im Buch steht dann „\($0.text(country: true))“" } ?? "Das Land steht hinter dem Ortsnamen")
            if land == nil {
                Text(!design.book.labels(file) ? "Schalte zuerst „Ortsbeschriftung zeigen“ ein." : places.knows(url) ? "Zu diesem Foto ist kein Land bekannt. Mit „Ort und Datum festlegen …“ trägst du es ein." : "Der Ort wird noch gesucht.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if design.oneCaption(file) { Text("Alle Fotos dieser Seite sind am selben Ort. Der Name steht deshalb nur einmal da, " + (shown ? "bei diesem Foto." : "bei einem anderen Foto. Schaltest du ihn hier ein, wandert er zu diesem.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        if photo != nil, design.page != BookCover.id {
            SideField(design: design, file: file)
            if design.canRepeat(file) {
                Toggle("Bei jedem Foto wiederholen", isOn: Binding(get: { design.repeats(file) }, set: { design.setRepeats(file, $0) })).help("Gleicher Ort und gleiches Datum stehen auf dieser Seite dann unter jedem Foto, nicht nur unter einem. Für das ganze Buch stellst du es unter „Text“ ein.")
            }
        }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    /// Tauschen und Herausnehmen, solange das Foto im Buch steht.
    @ViewBuilder private var moves: some View {
        HStack {
            Button(design.swapping == nil ? "Tauschen" : "Abbrechen") { design.swapping = design.swapping == nil ? design.page.flatMap { page in design.slot.map { .init(page: page, slot: $0) } } : nil }.help("Danach auf das andere Foto klicken")
            Button("Herausnehmen") { design.clearSlot() }.help("Das Foto bleibt im Fotobuch und steht unter „Nicht platziert“")
        }.controlSize(.small)
        // Dasselbe wie der Doppelklick im Buch, für alle, die ihn nicht kennen.
        HStack {
            Button(design.framing ? "Ausschnitt fertig" : "Ausschnitt ändern") { design.swapping = nil; design.framing.toggle() }.help("Oder doppelt auf das Foto klicken")
            if let photo = design.photo {
                let own = design.aspect(photo.file)
                if let form = design.heldForm, abs((photo.shape ?? own ?? form)/form - 1) > 0.01 { Button("Feld füllen") { design.adjust { $0.shape = form } }.help("Das Foto füllt sein Feld ganz und wird dafür angeschnitten") }
                else if design.heldForm != nil, photo.shape != nil { Button("Ganz zeigen") { design.adjust { $0.shape = nil; $0.x = 0.5; $0.y = 0.5; $0.zoom = 1 } }.help("Das Foto ist wieder ohne Zuschnitt zu sehen") }
                else if photo.shape != nil { Button("Feld füllen") { design.adjust { $0.shape = nil } }.help("Das Foto füllt sein Feld wieder ganz und wird dafür angeschnitten") }
                else if photo.x != 0.5 || photo.y != 0.5 || photo.zoom != 1 { Button("Zurücksetzen") { design.adjust { $0.x = 0.5; $0.y = 0.5; $0.zoom = 1 } }.help("Ausschnitt zurücksetzen") }
            }
        }.controlSize(.small)
        if design.framing { Text("Auf dem Foto zwei Finger spreizen zum Zoomen und mit zwei Fingern schieben. Mit der Maus: Mausrad zum Zoomen, ziehen zum Verschieben. Ganz fein zoomst du mit den Tasten + und −. Ein Doppelklick oder Escape beendet das.").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        // Das Cover hat feste Felder, dort füllen Fotos sie immer.
        if design.page != BookCover.id { Toggle("Beim Tauschen Felder ausfüllen", isOn: $fills).font(.callout).help("Aus: Beim Tauschen bleiben alle Felder stehen, und jedes Foto behält seinen Ausschnitt. Hat das neue Feld eine andere Form, bleibt daneben etwas Rand frei. Ein: Die Fotos füllen das neue Feld ganz und werden dafür anders angeschnitten. Auf Seiten mit ganzen Fotos ordnen sich die Felder neu an.") }
        if design.swapping != nil { Text("Klicke jetzt auf das Foto, mit dem du tauschen willst.").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }
    static let room = CGSize(width: 240, height: 190)
    private func picture(_ url: URL, _ photo: BookPhoto?, _ frame: CGRect?) -> some View {
        let own = design.aspect(file) ?? 1.5, ratio = frame.map { $0.width/$0.height } ?? own
        let size = ratio > Self.room.width/Self.room.height ? CGSize(width: Self.room.width, height: Self.room.width/ratio) : CGSize(width: Self.room.height*ratio, height: Self.room.height)
        let part = photo?.crop(image: own, slot: ratio) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        return CroppedPhoto(url: url, crop: part, size: size).frame(maxWidth: .infinity).frame(height: Self.room.height).help(url.lastPathComponent)
    }
}

/// Eingabe einer Seitenzahl, die sich drucken lässt.
struct PageCountField: View {
    @Binding var count: Int
    let format: BookFormat
    /// Eingabetaste im Feld.
    var submit: () -> Void = {}
    @State private var text = ""
    var body: some View {
        HStack(spacing: 6) {
            // Zählt schon beim Tippen, weil ein Klick auf einen Knopf das Feld sonst nicht übernimmt.
            TextField("Seiten", text: $text).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 56)
                .onChange(of: text) { _, now in if let n = Int(now), n != count { count = n } }
                .onChange(of: count) { _, now in if Int(text) != now { text = String(now) } }
                .onAppear { text = String(count) }.onSubmit { count = format.allowed(count); submit() }
            Stepper("Seiten", value: Binding(get: { format.allowed(count) }, set: { count = format.allowed($0) }), in: format.pages, step: format.step).labelsHidden()
        }
    }
    /// Was die Zahl für die Fotos bedeutet.
    static func hint(_ photos: Int, _ pages: Int) -> String {
        guard photos > 0 else { return "Die App verteilt die Fotos auf so viele Seiten, sobald welche im Buch sind." }
        let room = pages*BookLayout.most
        if photos > room { return "Auf \(pages) Seiten passen höchstens \(room) Fotos. \(photos - room == 1 ? "1 Foto bleibt" : "\(photos - room) Fotos bleiben") übrig und \(photos - room == 1 ? "steht" : "stehen") rechts unter „Fotos“." }
        if photos < pages { return "Mit \(photos == 1 ? "1 Foto" : "\(photos) Fotos") \(pages - photos == 1 ? "bleibt die letzte Seite" : "bleiben die letzten \(pages - photos) Seiten") leer." }
        return "Das sind im Schnitt \((Double(photos)/Double(pages)).formatted(.number.precision(.fractionLength(0...1)))) Fotos je Seite."
    }
}

/// Seitenzahl des geöffneten Buchs ändern.
struct PageCountPanel: View {
    @ObservedObject var design: BookDesign
    let close: () -> Void
    @State private var count: Int
    init(design: BookDesign, close: @escaping () -> Void) {
        self.design = design; self.close = close
        _count = State(initialValue: design.format.allowed(design.book.bare ? design.book.wanted ?? design.book.pages.count : design.book.pages.count))
    }
    private func run(_ action: (Int) -> Void) { action(design.format.allowed(count)); close() }
    /// Ob sich die Zahl erreichen lässt, ohne Seiten mit Fotos anzufassen.
    private var fits: Bool { let n = design.format.allowed(count), now = design.book.pages.count; return now > 0 && n >= now - design.spare }
    /// Hängt fehlende Seiten an oder nimmt leere am Ende weg. Verteilt nie von selbst neu.
    private func take() { if early { run { design.want($0) } } else if fits { run(design.resize) } }
    /// Noch keine Fotos im Buch: Die Zahl wird nur vorgemerkt.
    private var early: Bool { design.picks.isEmpty && design.book.bare }
    /// Was „Übernehmen“ bewirkt.
    static func effect(_ now: Int, _ next: Int, spare: Int) -> String {
        func pages(_ n: Int) -> String { n == 1 ? "1 leere Seite" : "\(n) leere Seiten" }
        if next == now { return "So viele Seiten hat dein Buch schon." }
        if next > now { return "Am Ende \(next - now == 1 ? "kommt" : "kommen") \(pages(next - now)) dazu. Deine Anordnung bleibt, wie sie ist." }
        if next >= now - spare { return "Am Ende \(now - next == 1 ? "fällt" : "fallen") \(pages(now - next)) weg. Deine Anordnung bleibt, wie sie ist." }
        return "Für weniger Seiten müssen die Fotos neu verteilt werden."
    }
    var body: some View {
        let now = design.book.pages.count, next = design.format.allowed(count), cards = design.book.kept
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Anzahl der Seiten").font(.headline); Spacer(); PageCountField(count: $count, format: design.format, submit: take) }
            if now > 0, now <= design.format.pages.upperBound, now % design.format.step != 0 {
                Label("Dein Buch hat jetzt \(now) Seiten. Drucken lässt sich nur eine gerade Zahl.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if now > design.format.pages.upperBound { Label("Dein Buch hat \(now) Seiten. So lässt es sich nicht drucken, möglich sind höchstens \(design.format.pages.upperBound).", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Text("Möglich sind \(design.format.pages.lowerBound) bis \(design.format.pages.upperBound) Seiten. " + (cards == 0 ? "" : "Davon \(cards == 1 ? "ist 1 eine Karte oder Textseite" : "sind \(cards) Karten oder Textseiten"). ") + (next > cards ? PageCountField.hint(design.picks.count, next - cards) : "Für Fotos bleibt so keine Seite.")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            if early {
                Button("Übernehmen", action: take).keyboardShortcut(.defaultAction)
            } else {
                Button("Übernehmen", action: take).keyboardShortcut(.defaultAction).disabled(!fits)
                note(Self.effect(now, next, spare: design.spare))
                Divider()
                Button("Alle Fotos auf \(next) Seiten verteilen") { run { design.distribute($0) } }.disabled(design.picks.isEmpty || next <= cards)
                Button("Seitenzahl automatisch wählen") { design.distribute(nil); close() }.disabled(design.picks.isEmpty)
                if now > 0 { note("Beides ordnet alle Seiten neu an. Mit „Rückgängig“ kommst du zurück, solange das Buch offen ist.") }
            }
        }.padding(16).frame(width: 330)
    }
    private func note(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
