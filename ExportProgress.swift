import SwiftUI

/// Kopiert die Auswahl im Hintergrund und meldet, wie weit es ist.
@MainActor final class ExportJob: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var stopping = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    /// Solange die Ortsnamen gesucht werden, zählt der Balken Orte statt Bilder.
    @Published private(set) var searching = false
    /// Bilder, die beim letzten Export einen Ortsnamen bekommen haben.
    @Published private(set) var named = 0
    /// Es entstehen Buchseiten statt einzelner Kopien.
    @Published private(set) var paging = false
    private var work: Task<Void, Error>?

    /// Liefert `false`, wenn abgebrochen wurde. Dann bleibt kein halber Ordner zurück.
    func run(_ photos: [URL], to target: URL, best: URL?, edits: [URL: PhotoEdit], places: PlaceBook? = nil) async throws -> Bool {
        try await start(photos, steps: photos.count, places: places) { labels, report in
            try copySelection(photos, to: target, best: best, edits: edits, labels: labels.mapValues { $0.text(home: Place.home) }.filter { !$0.value.isEmpty }, progress: report)
        }
    }
    func run(book: BookLayout, to target: URL, edits: [URL: PhotoEdit], places: PlaceBook? = nil, maps: [UUID: StageMap] = [:], tables: [UUID: StageTable] = [:], only: ExportPages? = nil) async throws -> Bool {
        paging = true; defer { paging = false }
        let wanted = only ?? ExportPages(book), shown = Set(book.pages.enumerated().filter { wanted.pages.contains($0.offset) }.flatMap { $0.element.photos.compactMap { $0?.file } })
        return try await start(shown.map(BookPhoto.url), steps: wanted.count, places: book.labelled ? places : nil) { labels, report in
            // Kartendaten zuerst holen, damit ohne Internet gar nicht erst halbe Bücher entstehen.
            let ready = try await PreparedMap.all(book, maps, only: wanted)
            try BookPrint.write(book, to: target, edits: edits, labels: labels, maps: ready, tables: tables, only: wanted, progress: report)
        }
    }
    /// Das ganze Buch als eine PDF-Datei zum Ansehen.
    func run(digital book: BookLayout, to file: URL, edits: [URL: PhotoEdit], places: PlaceBook? = nil, maps: [UUID: StageMap] = [:], tables: [UUID: StageTable] = [:]) async throws -> Bool {
        paging = true; defer { paging = false }
        return try await start(Set(book.pages.flatMap { $0.photos.compactMap { $0?.file } }).map(BookPhoto.url), steps: ExportPages(book).count, places: book.labelled ? places : nil) { labels, report in
            let ready = try await PreparedMap.all(book, maps)
            try DigitalBook.write(book, to: file, edits: edits, labels: labels, maps: ready, tables: tables, progress: report)
        }
    }
    private func start(_ photos: [URL], steps: Int, places: PlaceBook?, _ job: @escaping @Sendable ([URL: Place], (Int) -> Void) async throws -> Void) async throws -> Bool {
        guard !running else { return false }
        running = true; stopping = false; done = 0; total = steps; searching = places != nil; named = 0
        defer { running = false; stopping = false; searching = false; work = nil }
        let copy = Task.detached(priority: .userInitiated) {
            var labels = [URL: Place]()
            if let places {
                labels = try await places.places(of: photos) { count, all in
                    DispatchQueue.main.async { self.done = count; self.total = all }
                }
                let found = photos.filter { labels[$0] != nil }.count
                DispatchQueue.main.async { self.searching = false; self.named = found; self.done = 0; self.total = steps }
            }
            try await job(labels) { count in DispatchQueue.main.async { self.done = count } }
        }
        work = copy
        do { try await copy.value; return true } catch is CancellationError { return false }
    }
    func stop() { stopping = true; work?.cancel() }
}

// MARK: Welche Buchseiten

/// Seiten eines Fotobuchs für den Export, von 0 an gezählt.
struct ExportPages: Equatable, Sendable {
    var pages = Set<Int>(), cover = false
    var count: Int { pages.count + (cover ? 1 : 0) }
    init(pages: Set<Int> = [], cover: Bool = false) { self.pages = pages; self.cover = cover }
    /// Das ganze Buch.
    init(_ book: BookLayout) { self.init(pages: Set(book.pages.indices), cover: book.cover != nil) }
    /// Liest Angaben wie „5, 8–12“. `last` ist die letzte Seite des Buchs.
    static func read(_ text: String, last: Int) throws -> Set<Int> {
        var plain = text
        for dash in ["–", "—", "−", "‑"] { plain = plain.replacingOccurrences(of: dash, with: "-") }
        plain = plain.replacingOccurrences(of: "\\s*-\\s*", with: "-", options: .regularExpression)
        let parts = plain.split { $0 == "," || $0 == ";" || $0.isWhitespace }
        guard !parts.isEmpty else { throw ReviewError("Gib die Seiten an, zum Beispiel 5, 8–12.") }
        var result = Set<Int>()
        for part in parts {
            let ends = part.split(separator: "-", omittingEmptySubsequences: false)
            let numbers = ends.compactMap { $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
            guard (1...2).contains(ends.count), numbers.count == ends.count else { throw ReviewError("„\(part)“ ist keine Seitenangabe. Schreibe zum Beispiel 5, 8–12.") }
            let low = numbers.min()!, high = numbers.max()!
            guard low >= 1 else { throw ReviewError("Die erste Seite ist Seite 1.") }
            guard high <= last else { throw ReviewError(last == 1 ? "Das Buch hat nur eine Seite." : "Das Buch hat nur \(last) Seiten.") }
            result.formUnion(low - 1 ... high - 1)
        }
        return result
    }
}

/// Die Auswahl im Export-Fenster. Beginnt immer mit dem ganzen Buch.
@MainActor final class PageChoice: ObservableObject {
    enum Mode { case all, current, some }
    @Published var mode = Mode.all
    @Published var text = ""
    @Published var cover = false
    let book: BookLayout, current: ExportPages?, currentName: String
    private let notes: (ExportPages) -> [String]
    init(_ design: BookDesign) {
        book = design.book; notes = design.exportNotes
        if design.page == BookCover.id, design.book.cover != nil { current = ExportPages(cover: true); currentName = "Cover" }
        else if let i = design.book.pages.firstIndex(where: { $0.id == design.page }) { current = ExportPages(pages: [i]); currentName = "Seite \(i + 1)" }
        else { current = nil; currentName = "keine markiert" }
    }
    func wanted() throws -> ExportPages {
        switch mode {
        case .all: return ExportPages(book)
        case .current: if let current { return current }; throw ReviewError("Es ist keine Seite markiert.")
        case .some:
            // Nur das Cover geht auch, dann bleibt das Feld leer.
            if cover, text.allSatisfy(\.isWhitespace) { return ExportPages(cover: true) }
            return ExportPages(pages: try ExportPages.read(text, last: book.pages.count), cover: cover && book.cover != nil)
        }
    }
    var problem: String? { do { _ = try wanted(); return nil } catch { return error.localizedDescription } }
    var hints: [String] {
        guard let pages = try? wanted() else { return [] }
        return [pages.count == 1 ? "Es wird eine Datei gespeichert." : "Es werden \(pages.count) Dateien gespeichert."] + notes(pages)
    }
}

/// Fragt vor dem Speichern-Fenster, wofür der Export ist und welche Seiten gedruckt werden. `done` bekommt nil bei „Abbrechen“.
struct PageExportPanel: View {
    @StateObject private var choice: PageChoice
    @State private var digital: Bool
    /// Das ganze Buch als PDF zum Ansehen.
    let view: () -> Void
    let done: (ExportPages?) -> Void
    init(design: BookDesign, digital: Bool = false, view: @escaping () -> Void = {}, done: @escaping (ExportPages?) -> Void) { _choice = StateObject(wrappedValue: PageChoice(design)); _digital = State(initialValue: digital); self.view = view; self.done = done }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Fotobuch exportieren").font(.headline)
            Picker("Wofür", selection: $digital) { Text("Zum Drucken (JPG)").tag(false); Text("Zum Ansehen (PDF)").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            if digital { about } else { PageChoiceView(choice: choice) }
            HStack {
                Spacer()
                Button("Abbrechen") { done(nil) }.keyboardShortcut(.cancelAction)
                if digital { Button("Speichern …", action: view).keyboardShortcut(.defaultAction) }
                else { Button("Ordner wählen …") { if let pages = try? choice.wanted() { done(pages) } }.keyboardShortcut(.defaultAction).disabled(choice.problem != nil) }
            }
        }.padding(16)
    }
    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dein ganzes Buch in einer PDF-Datei, je zwei Seiten nebeneinander wie im aufgeschlagenen Buch\(choice.book.cover == nil ? "." : ", vorne und hinten das Cover.")")
            Text("Sie öffnet sich ohne diese App auf jedem Mac, PC, Handy und Tablet.")
            Text("Zum Bestellen nimm „Zum Drucken“, dort sind die Fotos in voller Druckgröße.").font(.callout).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true).padding(.top, 4).frame(width: 400, alignment: .leading).frame(minHeight: 120, alignment: .top)
    }
}

struct PageChoiceView: View {
    @ObservedObject var choice: PageChoice
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Exportieren", selection: $choice.mode) {
                Text(choice.book.cover == nil ? "Alle Seiten" : "Alle Seiten und das Cover").tag(PageChoice.Mode.all)
                Text("Nur die markierte Seite (\(choice.currentName))").tag(PageChoice.Mode.current).disabled(choice.current == nil)
                Text("Bestimmte Seiten:").tag(PageChoice.Mode.some)
            }.pickerStyle(.radioGroup).labelsHidden()
            HStack(spacing: 14) {
                // Wer hier tippt, meint diese Auswahl.
                TextField("z. B. 5, 8–12", text: $choice.text).textFieldStyle(.roundedBorder).frame(width: 190).accessibilityLabel("Seiten")
                    .onChange(of: choice.text) { choice.mode = .some }
                if choice.book.cover != nil { Toggle("Cover dazu", isOn: $choice.cover).onChange(of: choice.cover) { choice.mode = .some } }
            }.padding(.leading, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if let problem = choice.problem { Text(problem).foregroundStyle(choice.text.isEmpty ? Color.secondary : .orange) }
                    ForEach(choice.hints, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }.font(.caption).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 78)
        }.frame(width: 400, alignment: .leading)
    }
}

/// Karte über den Bildern, solange exportiert wird.
struct ExportCard: View {
    @ObservedObject var job: ExportJob
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(job.stopping ? "Export wird abgebrochen …" : job.searching ? "Orte werden gesucht …" : job.paging ? (job.total == 1 ? "Buchseite wird erstellt …" : "Buchseiten werden erstellt …") : job.total == 1 ? "Foto wird exportiert …" : "Fotos werden exportiert …").font(.headline)
                Spacer()
                if job.total > 1 { Text("\(job.done) von \(job.total)").monospacedDigit().foregroundStyle(.secondary) }
            }
            // Bei einem einzelnen Bild gibt es keine Zwischenschritte, dann läuft der Balken einfach durch.
            Group {
                if job.total > 1 { ProgressView(value: Double(min(job.done, job.total)), total: Double(job.total)) } else { ProgressView() }
            }.progressViewStyle(.linear).accessibilityLabel("Exportfortschritt").accessibilityValue("\(job.done) von \(job.total)")
            HStack {
                Text(job.paging ? "Gleich geht es weiter." : "Danach öffnet sich der neue Ordner.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen") { job.stop() }.disabled(job.stopping)
            }
        }
        .padding(16).frame(width: 340)
        .glassPanel()
    }
}
