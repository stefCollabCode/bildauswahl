import SwiftUI

/// Findet Fotos, die in keinem Fotobuch auf einer Seite oder dem Cover stehen, und legt sie in den Papierkorb.
struct FolderCleanup: Identifiable {
    /// Der aufgeräumte Ordner oder das Buch, dessen nicht platzierte Fotos gemeint sind.
    enum Source: Equatable { case folder(URL), book(UUID) }
    let source: Source
    /// Fotos ohne Platz in irgendeinem Buch.
    let photos: [URL]
    /// Wie viele davon in einem Buch unter „Nicht platziert“ stehen.
    let waiting: Int
    /// Fotos, die bleiben, weil ein Buch sie zeigt, und die Namen dieser Bücher. Bei einem Buch zählen hier nur nicht platzierte, die ein anderes Buch zeigt.
    let kept: Int, books: [String]
    /// Breite durch Höhe für die Vorschau.
    let aspects: [URL: Double]
    var id: String { switch source { case .folder(let url): return url.path; case .book(let id): return id.uuidString } }
    /// Alle beteiligten Ordner.
    var folders: Set<URL> { Set(photos.map { $0.deletingLastPathComponent().standardizedFileURL }) }

    /// Groß- und Kleinschreibung zählt nicht, wie auf der Festplatte. So bleibt im Zweifel ein Foto eher liegen.
    private static func key(_ path: String) -> String { path.lowercased() }
    private static func key(_ url: URL) -> String { key(url.standardizedFileURL.path) }

    /// Wirft, wenn sich nicht sicher sagen lässt, welche Fotos gebraucht werden.
    @MainActor private static func readable(_ shelf: BookShelf) throws -> [(UUID, BookLayout)] {
        guard try shelf.unreadable().isEmpty else { throw ReviewError("Ein Fotobuch ist nicht lesbar. Deshalb ist nicht sicher, welche Fotos es braucht, und es wird nichts gelöscht.") }
        return try shelf.contents()
    }
    @MainActor private static func shapes(_ photos: [URL], shelf: BookShelf, edits: EditStore) throws -> [URL: Double] {
        for folder in Set(photos.map { $0.deletingLastPathComponent() }) { try edits.prepare(folder) }
        return Dictionary(uniqueKeysWithValues: photos.map { url -> (URL, Double) in
            let size = shelf.sizes[url.standardizedFileURL.path]?.size ?? photoSize(url, edits[url])
            return (url, size.map { $0.height > 0 ? $0.width/$0.height : 1.4 } ?? 1.4)
        })
    }
    /// Die Fotos eines Buchs, die dort keinen Platz haben, auch aus mehreren Ordnern.
    @MainActor static func find(book id: UUID, shelf: BookShelf, edits: EditStore) throws -> FolderCleanup {
        let all = try readable(shelf)
        guard let book = all.first(where: { $0.0 == id })?.1 else { throw ReviewError("Das Fotobuch gibt es nicht mehr.") }
        guard !book.printed.isEmpty else { throw ReviewError("In diesem Fotobuch ist noch kein Foto platziert. Damit nicht alles gelöscht wird, passiert hier nichts.") }
        let own = Set(book.printed.map(key)), needed = Set(all.flatMap(\.1.printed).map(key))
        var seen = Set<String>()
        let rest = book.album.filter { !own.contains(key($0)) && seen.insert(key($0)).inserted && FileManager.default.fileExists(atPath: $0) }.map(BookPhoto.url)
        let free = rest.filter { !needed.contains(key($0)) }
        return FolderCleanup(source: .book(id), photos: free, waiting: free.count, kept: rest.count - free.count, books: [book.name], aspects: try shapes(free, shelf: shelf, edits: edits))
    }
    @MainActor static func find(_ folder: URL, shelf: BookShelf, edits: EditStore) throws -> FolderCleanup {
        let contents = try readable(shelf).map(\.1), files = try catalog(folder), here = Set(files.map(key))
        let shown = contents.map { book in (book.name, Set(book.printed.map(key)).intersection(here)) }.filter { !$0.1.isEmpty }
        guard !shown.isEmpty else { throw ReviewError("Kein Fotobuch zeigt Fotos aus diesem Ordner. Damit nicht alles gelöscht wird, passiert hier nichts.") }
        let needed = shown.reduce(into: Set<String>()) { $0.formUnion($1.1) }, album = Set(contents.flatMap(\.album).map(key))
        let free = files.filter { !needed.contains(key($0)) }
        return FolderCleanup(source: .folder(folder), photos: free, waiting: free.filter { album.contains(key($0)) }.count, kept: files.count - free.count, books: shown.map(\.0), aspects: try shapes(free, shelf: shelf, edits: edits))
    }

    /// Legt die gewählten Fotos in den Papierkorb und nimmt sie aus den Büchern. Prüft vorher noch einmal, dass keins gebraucht wird.
    @MainActor static func run(_ plan: FolderCleanup, _ chosen: Set<URL>, shelf: BookShelf, defaults: UserDefaults = .standard, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> (gone: Int, failed: String?) {
        let needed = Set(try readable(shelf).flatMap(\.1.printed).map(key)), free = plan.photos.filter { chosen.contains($0) && !needed.contains(key($0)) }
        var gone = [URL](), paths = Set<String>(), failed: String?
        // Den Pfad vorher bestimmen, denn macOS schreibt ihn bei fehlenden Dateien manchmal anders.
        for url in free { let path = key(url); do { try trash(url); gone.append(url); paths.insert(path) } catch { failed = failed ?? error.localizedDescription } }
        guard !gone.isEmpty else { return (0, failed) }
        // Bearbeitungen bleiben gemerkt. Holst du ein Foto aus dem Papierkorb zurück, gelten sie wieder.
        for (folder, photos) in Dictionary(grouping: gone, by: { $0.deletingLastPathComponent() }) {
            let names = Set(photos.map(\.lastPathComponent)), base = Library.folderKey(folder)
            for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(base) && key.hasSuffix(".rejected") {
                if let list = value as? [String] { defaults.set(list.filter { !names.contains($0) }, forKey: key) }
            }
        }
        for (id, book) in try shelf.contents() {
            var next = book
            next.album.removeAll { paths.contains(key($0)) }; next.countries?.removeAll { paths.contains(key($0)) }
            next.own = next.own?.filter { !paths.contains(key($0.key)) }; next.notes = next.notes?.filter { !paths.contains(key($0.key)) }; next.days = next.days?.filter { !paths.contains(key($0.key)) }
            if next != book { try shelf.write(id, next) }
        }
        return (gone.count, failed)
    }
}

/// Zeigt die nicht verwendeten Fotos. Ein Klick behält ein Foto.
struct FolderCleanupPanel: View {
    let plan: FolderCleanup
    let delete: (Set<URL>) -> Void
    let close: () -> Void
    @State private var spared = Set<URL>()
    private var chosen: Set<URL> { Set(plan.photos).subtracting(spared) }
    private var books: String { plan.books.map { "„\($0)“" }.formatted(.list(type: .and).locale(Locale(identifier: "de_DE"))) }
    private var inBook: Bool { if case .book = plan.source { return true }; return false }
    private var spare: String { plan.kept == 1 ? "Ein weiteres Foto bleibt, weil ein anderes Fotobuch es verwendet." : "\(plan.kept) weitere bleiben, weil ein anderes Fotobuch sie verwendet." }
    private var nothing: String {
        if !inBook { return "Alle \(plan.kept) Fotos dieses Ordners werden in \(books) verwendet. Es gibt nichts zu löschen." }
        return "Es gibt nichts zu löschen." + (plan.kept == 0 ? "" : plan.kept == 1 ? " Das nicht platzierte Foto wird in einem anderen Fotobuch verwendet." : " Die \(plan.kept) nicht platzierten Fotos werden in einem anderen Fotobuch verwendet.")
    }
    private var intro: String {
        let n = plan.photos.count, tail = " Klicke ein Foto an, um es zu behalten."
        if inBook { return (n == 1 ? "Ein Foto ist" : "\(n) Fotos sind") + " in \(books) nicht platziert." + (plan.kept == 0 ? "" : " " + spare) + tail }
        return (n == 1 ? "Ein Foto steht" : "\(n) Fotos stehen") + " auf keiner Seite und keinem Cover. \(plan.kept) verwendete Fotos in \(books) bleiben." + tail
    }
    private var outro: String {
        let first = inBook ? "Die Fotos werden aus dem Ordner gelöscht und verschwinden aus dem Fotobuch. " : plan.waiting == 0 ? "" : "\(plan.waiting) davon \(plan.waiting == 1 ? "steht" : "stehen") im Fotobuch unter „Nicht platziert“ und \(plan.waiting == 1 ? "verschwindet" : "verschwinden") auch dort. "
        return first + "Sie liegen dann im Papierkorb, bis du ihn leerst. Die Fotos-App bleibt unverändert."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(inBook ? "Nicht platzierte Fotos löschen" : "Nicht verwendete Fotos löschen").font(.title2.bold())
            if plan.photos.isEmpty {
                Text(nothing).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(intro).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(120), spacing: 10), count: 5), spacing: 10) {
                        ForEach(plan.photos, id: \.self) { url in
                            let keep = spared.contains(url)
                            Button { if keep { spared.remove(url) } else { spared.insert(url) } } label: {
                                CroppedPhoto(url: url, crop: BookPhoto(file: url.path).crop(image: plan.aspects[url] ?? 1.4, slot: 1.4), size: CGSize(width: 120, height: 120/1.4))
                                    .opacity(keep ? 1 : 0.55)
                                    .overlay(alignment: .bottomTrailing) {
                                        Image(systemName: keep ? "checkmark.circle.fill" : "trash.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, keep ? Color.green : .red).font(.title2).padding(4)
                                    }
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).help(url.lastPathComponent + (keep ? " bleibt" : " wird gelöscht")).accessibilityLabel(url.lastPathComponent).accessibilityValue(keep ? "bleibt" : "wird gelöscht")
                        }
                    }.padding(2)
                }.frame(height: 330)
                Text(outro).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if plan.photos.isEmpty { Button("OK", action: close).keyboardShortcut(.defaultAction) } else {
                    Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                    // Ohne Eingabetaste, damit niemand aus Versehen löscht.
                    Button(chosen.count == 1 ? "1 Foto in den Papierkorb" : "\(chosen.count) Fotos in den Papierkorb", role: .destructive) { delete(chosen) }.disabled(chosen.isEmpty)
                }
            }
        }.padding(24).frame(width: 690)
    }
}
