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
    func run(book: BookLayout, to target: URL, edits: [URL: PhotoEdit], places: PlaceBook? = nil, maps: [UUID: StageMap] = [:], tables: [UUID: StageTable] = [:]) async throws -> Bool {
        paging = true; defer { paging = false }
        return try await start(book.used.map(BookPhoto.url), steps: book.pages.count + (book.cover == nil ? 0 : 1), places: book.captions ? places : nil) { labels, report in
            // Kartendaten zuerst holen, damit ohne Internet gar nicht erst halbe Bücher entstehen.
            let ready = try await PreparedMap.all(book, maps)
            try BookPrint.write(book, to: target, edits: edits, labels: labels, maps: ready, tables: tables, progress: report)
        }
    }
    private func start(_ photos: [URL], steps: Int, places: PlaceBook?, _ job: @escaping @Sendable ([URL: Place], (Int) -> Void) async throws -> Void) async throws -> Bool {
        guard !running else { return false }
        running = true; stopping = false; done = 0; total = steps; searching = places != nil; named = 0
        defer { running = false; stopping = false; searching = false; work = nil }
        let copy = Task.detached(priority: .userInitiated) {
            var labels = [URL: Place]()
            if let places {
                labels = try await places.places(photoCoordinates(photos)) { count, all in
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

/// Karte über den Bildern, solange exportiert wird.
struct ExportCard: View {
    @ObservedObject var job: ExportJob
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(job.stopping ? "Export wird abgebrochen …" : job.searching ? "Orte werden gesucht …" : job.paging ? "Buchseiten werden erstellt …" : job.total == 1 ? "Foto wird exportiert …" : "Fotos werden exportiert …").font(.headline)
                Spacer()
                if job.total > 1 { Text("\(job.done) von \(job.total)").monospacedDigit().foregroundStyle(.secondary) }
            }
            // Bei einem einzelnen Bild gibt es keine Zwischenschritte, dann läuft der Balken einfach durch.
            Group {
                if job.total > 1 { ProgressView(value: Double(min(job.done, job.total)), total: Double(job.total)) } else { ProgressView() }
            }.progressViewStyle(.linear).accessibilityLabel("Exportfortschritt").accessibilityValue("\(job.done) von \(job.total)")
            HStack {
                Text("Danach öffnet sich der neue Ordner.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen") { job.stop() }.disabled(job.stopping)
            }
        }
        .padding(16).frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
    }
}
