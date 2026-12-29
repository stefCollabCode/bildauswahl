import SwiftUI

/// Findet die Fotos eines Ordners, die in keinem Fotobuch auf einer Seite oder dem Cover stehen, und legt sie in den Papierkorb.
struct FolderCleanup: Identifiable {
    let folder: URL
    /// Fotos ohne Platz in irgendeinem Buch.
    let photos: [URL]
    /// Wie viele davon in einem Buch unter „Nicht platziert“ stehen.
    let waiting: Int
    /// Fotos, die bleiben, weil ein Buch sie zeigt, und die Namen dieser Bücher.
    let kept: Int, books: [String]
    /// Breite durch Höhe für die Vorschau.
    let aspects: [URL: Double]
    var id: String { folder.path }

    /// Groß- und Kleinschreibung zählt nicht, wie auf der Festplatte. So bleibt im Zweifel ein Foto eher liegen.
    private static func key(_ path: String) -> String { path.lowercased() }
    private static func key(_ url: URL) -> String { key(url.standardizedFileURL.path) }

    /// Wirft, wenn sich nicht sicher sagen lässt, welche Fotos gebraucht werden.
    @MainActor static func find(_ folder: URL, shelf: BookShelf, edits: EditStore) throws -> FolderCleanup {
        guard try shelf.unreadable().isEmpty else { throw ReviewError("Ein Fotobuch ist nicht lesbar. Deshalb ist nicht sicher, welche Fotos es braucht, und es wird nichts gelöscht.") }
        let files = try catalog(folder), here = Set(files.map(key)), contents = try shelf.contents().map(\.1)
        let shown = contents.map { book in (book.name, Set(book.printed.map(key)).intersection(here)) }.filter { !$0.1.isEmpty }
        guard !shown.isEmpty else { throw ReviewError("Kein Fotobuch zeigt Fotos aus diesem Ordner. Damit nicht alles gelöscht wird, passiert hier nichts.") }
        let needed = shown.reduce(into: Set<String>()) { $0.formUnion($1.1) }, album = Set(contents.flatMap(\.album).map(key))
        let free = files.filter { !needed.contains(key($0)) }
        try edits.prepare(folder)
        let aspects = Dictionary(uniqueKeysWithValues: free.map { url -> (URL, Double) in
            let size = shelf.sizes[url.standardizedFileURL.path]?.size ?? photoSize(url, edits[url])
            return (url, size.map { $0.height > 0 ? $0.width/$0.height : 1.4 } ?? 1.4)
        })
        return FolderCleanup(folder: folder, photos: free, waiting: free.filter { album.contains(key($0)) }.count, kept: files.count - free.count, books: shown.map(\.0), aspects: aspects)
    }

    /// Legt die gewählten Fotos in den Papierkorb und nimmt sie aus den Büchern. Prüft vorher noch einmal, dass keins gebraucht wird.
    @MainActor static func run(_ chosen: Set<URL>, in folder: URL, shelf: BookShelf, edits: EditStore, defaults: UserDefaults = .standard, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> (gone: Int, failed: String?) {
        let free = try find(folder, shelf: shelf, edits: edits).photos.filter(chosen.contains)
        var gone = [URL](), paths = Set<String>(), failed: String?
        // Den Pfad vorher bestimmen, denn macOS schreibt ihn bei fehlenden Dateien manchmal anders.
        for url in free { let path = key(url); do { try trash(url); gone.append(url); paths.insert(path) } catch { failed = failed ?? error.localizedDescription } }
        guard !gone.isEmpty else { return (0, failed) }
        // Bearbeitungen bleiben gemerkt. Holst du ein Foto aus dem Papierkorb zurück, gelten sie wieder.
        let names = Set(gone.map(\.lastPathComponent)), base = Library.folderKey(folder)
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(base) && key.hasSuffix(".rejected") {
            if let list = value as? [String] { defaults.set(list.filter { !names.contains($0) }, forKey: key) }
        }
        for (id, book) in try shelf.contents() {
            var next = book
            next.album.removeAll { paths.contains(key($0)) }; next.countries?.removeAll { paths.contains(key($0)) }
            next.own = next.own?.filter { !paths.contains(key($0.key)) }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Nicht verwendete Fotos löschen").font(.title2.bold())
            if plan.photos.isEmpty {
                Text("Alle \(plan.kept) Fotos dieses Ordners werden in \(books) verwendet. Es gibt nichts zu löschen.").fixedSize(horizontal: false, vertical: true)
            } else {
                Text((plan.photos.count == 1 ? "Ein Foto steht" : "\(plan.photos.count) Fotos stehen") + " auf keiner Seite und keinem Cover. \(plan.kept) verwendete Fotos in \(books) bleiben. Klicke ein Foto an, um es zu behalten.").fixedSize(horizontal: false, vertical: true)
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
                Text((plan.waiting == 0 ? "" : "\(plan.waiting) davon \(plan.waiting == 1 ? "steht" : "stehen") im Fotobuch unter „Nicht platziert“ und \(plan.waiting == 1 ? "verschwindet" : "verschwinden") auch dort. ") + "Gelöschte Fotos liegen im Papierkorb, bis du ihn leerst. Die Fotos-App bleibt unverändert.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
