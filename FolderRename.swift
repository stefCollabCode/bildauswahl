import SwiftUI

/// Benennt einen Fotoordner auf der Festplatte um und zieht alles mit, was sich die App zu seinem Pfad gemerkt hat:
/// Auswahl, Bearbeitungen, Bewertungen und die Fotos in den Fotobüchern.
@MainActor enum FolderRename {
    /// Neuer Pfad, falls `path` der umbenannte Ordner ist oder darin liegt.
    nonisolated static func moved(_ path: String, _ old: String, _ new: String) -> String? {
        path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : nil
    }
    /// Warum ein Ordner nicht umbenannt werden darf, sonst nil.
    static func obstacle(_ folder: URL) -> String? {
        let fm = FileManager.default, path = folder.standardizedFileURL.path, home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return "Der Ordner ist gerade nicht erreichbar." }
        let fixed = ["", "Pictures", "Downloads", "Documents", "Desktop", "Movies", "Music", "Public", "Library", "Applications"].map { $0.isEmpty ? home.path : home.appendingPathComponent($0).path }
        let parent = folder.standardizedFileURL.deletingLastPathComponent().path
        if fixed.contains(path) || ["/", "/Volumes", "/Users"].contains(parent) { return "Diesen Ordner braucht macOS unter seinem jetzigen Namen." }
        return nil
    }
    static func run(_ folder: URL, to name: String, sources: Sources, shelf: BookShelf, edits: EditStore, notes: PhotoNotes = .shared, defaults: UserDefaults = .standard) throws -> URL {
        let fm = FileManager.default, source = folder.standardizedFileURL, old = source.path, parent = source.deletingLastPathComponent()
        if name == source.lastPathComponent { return source }
        if let reason = obstacle(source) { throw ReviewError(reason) }
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":") else { throw ReviewError("Der Name darf nicht leer sein, nicht mit einem Punkt beginnen und weder / noch : enthalten.") }
        let wanted = parent.appendingPathComponent(name, isDirectory: true)
        // Nur die Groß- und Kleinschreibung zu ändern ist erlaubt, obwohl der Name dann schon „vorhanden“ ist.
        if fm.fileExists(atPath: wanted.path), name.lowercased() != source.lastPathComponent.lowercased() { throw ReviewError("Daneben gibt es schon etwas mit dem Namen „\(name)“.") }
        let books = try shelf.contents()
        let known = Set([old] + sources.paths + books.flatMap { $0.1.album.map { BookPhoto.url($0).deletingLastPathComponent().standardizedFileURL.path } }).filter { moved($0, old, old) != nil }

        // Bewertungen hängen am genauen Pfad jedes Fotos, deshalb vorher merken.
        let before = Dictionary(uniqueKeysWithValues: known.map { path in (path, ((try? catalog(URL(fileURLWithPath: path, isDirectory: true))) ?? []).reduce(into: [String: String]()) { $0[$1.lastPathComponent] = $1.path }) })

        try fm.moveItem(at: source, to: wanted)
        // macOS schreibt Umlaute manchmal anders auf als eingetippt. Es zählt der Name, der wirklich auf der Festplatte steht.
        let actual = (try? fm.contentsOfDirectory(atPath: parent.path))?.first { $0 == name } ?? name
        let target = parent.appendingPathComponent(actual, isDirectory: true).standardizedFileURL, new = target.path
        do {
            try shelf.relocate(old, new)
            for path in known {
                let from = URL(fileURLWithPath: path, isDirectory: true), to = URL(fileURLWithPath: moved(path, old, new)!, isDirectory: true)
                try edits.copy(from, to: to); try notes.copy(from, to: to)
            }
        } catch {
            try? fm.moveItem(at: target, to: source)
            for (id, book) in books { try? shelf.write(id, book) }
            throw ReviewError("Der Ordner heißt weiter wie bisher, weil sich nicht alle Angaben übernehmen ließen.\n\n" + error.localizedDescription)
        }
        let stored = defaults.dictionaryRepresentation()
        for path in known {
            let from = URL(fileURLWithPath: path, isDirectory: true), to = URL(fileURLWithPath: moved(path, old, new)!, isDirectory: true)
            let a = Library.folderKey(from), b = Library.folderKey(to)
            for (key, value) in stored where key.hasPrefix(b) { _ = value; defaults.removeObject(forKey: key) }
            for (key, value) in stored where key.hasPrefix(a) { defaults.set(value, forKey: b + key.dropFirst(a.count)); defaults.removeObject(forKey: key) }
            edits.forget(from); notes.forget(from)
            BookShelf.renameMoved(a, b, defaults)
            for photo in (try? catalog(to)) ?? [] { if let was = before[path]?[photo.lastPathComponent] { for provider in Provider.allCases { PhotoReview.carry(photo, from: was, provider: provider) } } }
        }
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("Auswahl.") && key.hasSuffix(".export") || ["lastImageFolder", "exportParent", PhotosImport.rootKey].contains(key) {
            if let path = value as? String, let next = moved(path, old, new) { defaults.set(next, forKey: key) }
        }
        sources.relocate(old, new)
        return target
    }
}

/// Fenster zum Umbenennen eines Fotoordners oder Fotobuchs.
struct RenamePanel: View {
    /// Nur bei Fotoordnern, dann gibt es den Schalter für den Finder.
    let folder: URL?
    @State var name: String
    /// Liefert eine Fehlermeldung oder nil.
    let save: (String, Bool) -> String?
    let close: () -> Void
    @AppStorage("renameInFinder") private var inFinder = false
    @State private var message: String?
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        let obstacle = folder.flatMap(FolderRename.obstacle)
        VStack(alignment: .leading, spacing: 14) {
            Text(folder == nil ? "Fotobuch umbenennen" : "Fotos umbenennen").font(.title2.bold())
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            if let folder {
                Toggle("Ordner im Finder auch so nennen", isOn: Binding(get: { inFinder && obstacle == nil }, set: { inFinder = $0 })).toggleStyle(.switch).disabled(obstacle != nil)
                Text(obstacle ?? (inFinder ? "Auswahl, Bearbeitungen und Fotobücher bleiben erhalten." : "Der Name gilt nur in der App. Im Finder heißt der Ordner weiter „\(folder.lastPathComponent)“."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let message { Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Abbrechen", action: close).keyboardShortcut(.cancelAction)
                Button("Sichern") { message = save(title, folder != nil && inFinder && obstacle == nil); if message == nil { close() } }.keyboardShortcut(.defaultAction).disabled(title.isEmpty)
            }
        }.padding(24).frame(width: 420)
    }
}
