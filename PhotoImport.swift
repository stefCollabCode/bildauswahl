import AppKit
import Photos
import PhotosUI
import SwiftUI

// Kopiert Bilder eines Albums oder einzeln gewählte Bilder aus der Fotos-App in einen normalen Ordner.
// Die Mediathek wird nur gelesen, nie verändert.

struct Album: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let count: Int
}

/// Merkt sich je Importordner, welche Datei zu welchem Foto gehört. So behalten Bilder
/// beim erneuten Import ihren Namen, und damit bleiben Auswahl und Bewertungen erhalten.
struct ImportIndex: Codable {
    struct Item: Codable { var file: String; var modified: Date?; var place: [Double]? }
    static let fileName = ".bildauswahl-import.json"
    var album: String
    var items = [String: Item]()

    static func load(_ folder: URL) -> ImportIndex? {
        (try? Data(contentsOf: folder.appendingPathComponent(fileName))).flatMap { try? JSONDecoder().decode(ImportIndex.self, from: $0) }
    }
    func save(_ folder: URL) throws {
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }
}

struct ImportResult: Sendable {
    let folder: URL
    let total: Int
    let failed: Int
    let reason: String?
}

func safeFileName(_ raw: String, fallback: String) -> String {
    var name = raw.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)).joined(separator: "-")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    while name.hasPrefix(".") { name.removeFirst() }
    return name.isEmpty ? fallback : String(name.prefix(120))
}

/// Liefert "IMG_1.HEIC", bei Namensgleichheit "IMG_1 (2).HEIC". `taken` enthält Kleinschreibung.
func uniqueFileName(_ stem: String, _ ext: String, taken: Set<String>) -> String {
    var n = 1
    while true {
        let name = stem + (n == 1 ? "" : " (\(n))") + (ext.isEmpty ? "" : "." + ext)
        if !taken.contains(name.lowercased()) { return name }
        n += 1
    }
}

/// Findet den Ordner dieses Albums wieder oder legt einen neuen an. Fremde Ordner bleiben unberührt.
func importFolder(for album: Album, in root: URL) throws -> (URL, ImportIndex) {
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let base = safeFileName(album.name, fallback: "Album")
    var n = 1
    while true {
        let folder = root.appendingPathComponent(n == 1 ? base : "\(base) (\(n))", isDirectory: true)
        if !fm.fileExists(atPath: folder.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let index = ImportIndex(album: album.id)
            try index.save(folder)
            return (folder, index)
        }
        if let index = ImportIndex.load(folder), index.album == album.id { return (folder, index) }
        n += 1
    }
}

/// Lädt eine Originaldatei und lässt sich auch während eines iCloud-Downloads abbrechen.
private final class ResourceDownload: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var request: PHAssetResourceDataRequestID?
    private var finished = false
    private var writeError: Error?

    private func finish(_ error: Error?) {
        lock.lock()
        let waiting = finished ? nil : continuation
        finished = true
        continuation = nil
        lock.unlock()
        if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
    }
    private func cancel() {
        lock.lock(); let id = request; lock.unlock()
        if let id { PHAssetResourceManager.default().cancelDataRequest(id) }
        finish(CancellationError())
    }
    func run(_ resource: PHAssetResource, to file: URL) async throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock(); continuation = c; lock.unlock()
                let id = PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { [self] data in
                    lock.lock(); defer { lock.unlock() }
                    guard !finished, writeError == nil else { return }
                    do { try handle.write(contentsOf: data) } catch { writeError = error }
                }, completionHandler: { [self] error in
                    lock.lock(); let failure = writeError ?? error; lock.unlock()
                    finish(failure)
                })
                lock.lock(); request = id; lock.unlock()
                if Task.isCancelled { cancel() }
            }
        } onCancel: { self.cancel() }
    }
}

enum PhotosImport {
    static let rootKey = "photosImportFolder"
    static var defaultRoot: URL { defaultRoot(in: FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]) }
    /// Die App hieß früher „Bildauswahl“. Gibt es deren Ordner schon, kommen neue Fotos weiter dorthin, sonst kopierte ein erneuter Import alles doppelt.
    static func defaultRoot(in pictures: URL) -> URL {
        let old = pictures.appendingPathComponent("Bildauswahl", isDirectory: true)
        return FileManager.default.fileExists(atPath: old.path) ? old : pictures.appendingPathComponent("Fotobuch", isDirectory: true)
    }
    /// Der Ordner hieß früher „Einzelne Bilder“. Gibt es ihn schon, kommen neue Fotos weiter dorthin.
    static var singlesName: String {
        FileManager.default.fileExists(atPath: defaultRoot.appendingPathComponent("Einzelne Bilder").path) ? "Einzelne Bilder" : "Einzelne Fotos"
    }
    /// Ein selbst gewählter Ordner muss vorhanden sein, sonst fehlt vielleicht nur die externe Festplatte.
    static func customRoot() throws -> URL? {
        guard let path = UserDefaults.standard.string(forKey: rootKey), !path.isEmpty else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            throw ReviewError("Der Zielordner „\(path)“ ist nicht erreichbar. Schließe die Festplatte an oder wähle einen anderen Ordner.")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    private static var imagesOnly: PHFetchOptions {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        return options
    }

    static func albums() -> [Album] {
        func read(_ result: PHFetchResult<PHAssetCollection>) -> [Album] {
            var found = [Album]()
            result.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: imagesOnly).count
                if count > 0 { found.append(Album(id: collection.localIdentifier, name: collection.localizedTitle ?? "Album ohne Namen", count: count)) }
            }
            return found
        }
        let special = [PHAssetCollectionSubtype.smartAlbumFavorites, .smartAlbumRecentlyAdded].flatMap {
            read(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: $0, options: nil))
        }
        let own = read(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil))
        return special + own.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func outOfSpace(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError { return true }
        if e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC) { return true }
        return (e.userInfo[NSUnderlyingErrorKey] as? Error).map(outOfSpace) ?? false
    }

    static func run(_ album: Album, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> ImportResult {
        guard let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album.id], options: nil).firstObject else {
            throw ReviewError("Das Album wurde in der Fotos-App nicht mehr gefunden.")
        }
        let (folder, index) = try destination(for: album)
        return try await copy(PHAsset.fetchAssets(in: collection, options: imagesOnly), to: folder, index: index, progress: progress)
    }

    /// Einzeln gewählte Bilder sammeln sich in einem gemeinsamen Ordner.
    static func run(picked ids: [String], progress: @escaping @MainActor (Int, Int) -> Void) async throws -> ImportResult {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: imagesOnly)
        guard assets.count > 0 else {
            throw ReviewError("Die App „Fotobuch“ hat auf die gewählten Fotos keinen Zugriff. Erlaube in den Systemeinstellungen unter „Datenschutz & Sicherheit“ → „Fotos“ den vollen Zugriff.")
        }
        let (folder, index) = try destination(for: Album(id: "einzelne-bilder", name: singlesName, count: assets.count))
        let result = try await copy(assets, to: folder, index: index, progress: progress)
        let missing = ids.count - assets.count
        guard missing > 0 else { return result }
        return ImportResult(folder: folder, total: ids.count, failed: result.failed + missing,
                            reason: result.reason ?? "Auf einige Fotos hat die App „Fotobuch“ keinen Zugriff.")
    }

    /// Ein selbst gewählter Zielordner nimmt alle Bilder direkt auf, ohne Unterordner.
    /// Nur im Standardordner bekommt jedes Album einen eigenen Ordner.
    static func destination(for album: Album) throws -> (URL, ImportIndex) {
        guard let folder = try customRoot() else { return try importFolder(for: album, in: defaultRoot) }
        return (folder, ImportIndex.load(folder) ?? ImportIndex(album: ""))
    }

    private static func copy(_ assets: PHFetchResult<PHAsset>, to folder: URL, index start: ImportIndex,
                             progress: @escaping @MainActor (Int, Int) -> Void) async throws -> ImportResult {
        let fm = FileManager.default
        var index = start
        var taken = Set(try fm.contentsOfDirectory(atPath: folder.path).map { $0.lowercased() })
        taken.formUnion(index.items.values.map { $0.file.lowercased() })
        var failed = 0
        var reason: String?
        // Auch nach Abbruch oder Fehler merken, was schon kopiert ist.
        defer { try? index.save(folder) }

        for i in 0..<assets.count {
            try Task.checkCancellation()
            await progress(i, assets.count)
            let asset = assets.object(at: i)
            let known = index.items[asset.localIdentifier]
            let place = asset.location.map { [$0.coordinate.latitude, $0.coordinate.longitude] }
            if let known, known.modified == asset.modificationDate, fm.fileExists(atPath: folder.appendingPathComponent(known.file).path) {
                index.items[asset.localIdentifier]?.place = place
                continue
            }

            let resources = PHAssetResource.assetResources(for: asset)
            let original = resources.first { $0.type == .photo }
            // fullSizePhoto ist die in der Fotos-App bearbeitete Fassung.
            guard let source = resources.first(where: { $0.type == .fullSizePhoto }) ?? original else {
                failed += 1; reason = reason ?? "Zu einem Foto fehlt die Datei."; continue
            }
            let part = folder.appendingPathComponent(".import-" + UUID().uuidString)
            defer { try? fm.removeItem(at: part) }
            do {
                try await ResourceDownload().run(source, to: part)
                let ext = (source.originalFilename as NSString).pathExtension
                let name: String
                if let known, (known.file as NSString).pathExtension.lowercased() == ext.lowercased() {
                    name = known.file
                } else {
                    let stem = known.map { ($0.file as NSString).deletingPathExtension }
                        ?? safeFileName(((original ?? source).originalFilename as NSString).deletingPathExtension, fallback: "Foto")
                    name = uniqueFileName(stem, ext, taken: taken)
                }
                let target = folder.appendingPathComponent(name)
                if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: part) }
                else { try fm.moveItem(at: part, to: target) }
                if let known, known.file != name { try? fm.removeItem(at: folder.appendingPathComponent(known.file)) }
                taken.insert(name.lowercased())
                index.items[asset.localIdentifier] = .init(file: name, modified: asset.modificationDate, place: place)
                if index.items.count % 20 == 0 { try index.save(folder) }
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                if outOfSpace(error) { throw ReviewError("Auf deinem Mac ist nicht genug Speicherplatz frei.") }
                failed += 1
                reason = reason ?? error.localizedDescription
            }
        }
        await progress(assets.count, assets.count)
        return ImportResult(folder: folder, total: assets.count, failed: failed, reason: reason)
    }
}

struct PhotosImportPanel: View {
    let done: (ImportResult) -> Void
    let close: () -> Void
    private enum Phase { case loading, denied, list, period, ready, importing }
    @State private var phase = Phase.loading
    @State private var albums = [Album]()
    @State private var chosen: Album.ID?
    @State private var picking = false
    @AppStorage(PhotosImport.rootKey) private var customRoot = ""
    @State private var picked = [PhotosPickerItem]()
    @State private var pickedIDs = [String]()
    @State private var period = PeriodChoice()
    @State private var periodIDs = [String]()
    @State private var fromPeriod = false
    @State private var query = ""
    @State private var processed = 0
    @State private var total = 0
    @State private var message: String?
    @State private var work: Task<Void, Never>?

    private var shown: [Album] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? albums : albums.filter { $0.name.localizedStandardContains(term) }
    }
    private var album: Album? { shown.first { $0.id == chosen } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Aus der Fotos-App importieren", systemImage: "photo.on.rectangle.angled").font(.title2.bold())
            switch phase {
            case .loading:
                HStack { ProgressView().controlSize(.small); Text("Lese deine Alben …") }.frame(maxWidth: .infinity, minHeight: 200)
            case .denied:
                Text("Die App „Fotobuch“ darf nicht auf deine Fotos zugreifen. Erlaube den Zugriff in den Systemeinstellungen unter „Datenschutz & Sicherheit“ → „Fotos“ und öffne dieses Fenster dann neu.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Systemeinstellungen öffnen") {
                    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") { NSWorkspace.shared.open(u) }
                }
            case .list:
                HStack {
                    Text("Einzelne Fotos aus der ganzen Mediathek")
                    Spacer()
                    Button("Fotos auswählen …") { picking = true }
                }
                HStack {
                    Text("Fotos aus einem Zeitraum")
                    Spacer()
                    Button("Zeitraum wählen …") { message = nil; phase = .period }
                }
                Divider()
                Text("Oder ein ganzes Album")
                TextField("Album suchen", text: $query).textFieldStyle(.roundedBorder)
                List(shown, selection: $chosen) { a in
                    HStack { Text(a.name).lineLimit(1); Spacer(); Text("\(a.count)").foregroundStyle(.secondary).monospacedDigit() }
                }.frame(height: 260).overlay {
                    if shown.isEmpty { Text(albums.isEmpty ? "Keine Alben mit Fotos gefunden." : "Kein passendes Album").foregroundStyle(.secondary) }
                }
                Divider()
                targetRow
                Text((customRoot.isEmpty ? "Für jedes Album entsteht dort ein eigener Ordner." : "Die Fotos kommen direkt in diesen Ordner, zu den schon vorhandenen.") + " Deine Fotos-App bleibt unverändert.")
                    .font(.caption).foregroundStyle(.secondary)
            case .period:
                PeriodPicker(choice: $period, ids: $periodIDs)
            case .ready:
                HStack {
                    Text(pickedIDs.count == 1 ? "1 Foto ausgewählt" : "\(pickedIDs.count) Fotos ausgewählt").font(.headline)
                    Spacer()
                    Button("Andere Fotos …") { if fromPeriod { message = nil; phase = .period } else { picking = true } }
                }
                Divider()
                targetRow
                Text((customRoot.isEmpty ? "Die Fotos sammeln sich dort im Ordner „\(PhotosImport.singlesName)“." : "Die Fotos kommen direkt in diesen Ordner, zu den schon vorhandenen.") + " Deine Fotos-App bleibt unverändert.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .importing:
                ProgressView(value: Double(processed), total: Double(max(total, 1))) { Text("Kopiere Fotos …") } currentValueLabel: { Text("\(processed) von \(total)").monospacedDigit() }
                Text("Fotos aus iCloud werden zuerst geladen. Das kann etwas dauern.").font(.caption).foregroundStyle(.secondary)
            }
            if let message { Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(phase == .denied ? "Schließen" : "Abbrechen") { work?.cancel(); close() }.keyboardShortcut(.cancelAction)
                if phase == .ready {
                    Button("Zurück") { pickedIDs = []; message = nil; phase = fromPeriod ? .period : .list }
                    Button("Importieren") {
                        let ids = pickedIDs
                        start(count: ids.count) { try await PhotosImport.run(picked: ids, progress: $0) }
                    }.keyboardShortcut(.defaultAction)
                }
                if phase == .period {
                    Button("Zurück") { message = nil; phase = .list }
                    Button("Weiter") { pickedIDs = periodIDs; fromPeriod = true; message = nil; phase = .ready }
                        .keyboardShortcut(.defaultAction).disabled(periodIDs.isEmpty)
                }
                if phase == .list {
                    Button("Album importieren") { if let album { pickedIDs = []; start(album) } }.keyboardShortcut(.defaultAction).disabled(album == nil)
                }
            }
        }.padding(24).frame(width: phase == .period ? 640 : 440).interactiveDismissDisabled(phase == .importing)
        .task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard status == .authorized || status == .limited else { phase = .denied; return }
            albums = await Task.detached { PhotosImport.albums() }.value
            phase = .list
        }
        .onDisappear { work?.cancel() }
        // .shared() ist nötig, damit die Auswahl Kennungen aus der Mediathek enthält.
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images, photoLibrary: .shared())
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []; fromPeriod = false
            pickedIDs = items.compactMap(\.itemIdentifier)
            message = pickedIDs.isEmpty ? "Die gewählten Fotos konnten nicht zugeordnet werden." : nil
            phase = pickedIDs.isEmpty ? .list : .ready
        }
    }

    private var targetRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Kopieren nach")
                Text((targetPath as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(targetPath)
            }
            Spacer()
            if !customRoot.isEmpty { Button("Zurücksetzen") { customRoot = ""; message = nil }.help("Wieder den Ordner Bilder/\(PhotosImport.defaultRoot.lastPathComponent) verwenden") }
            Button("Ändern …", action: chooseTarget)
        }
    }
    private var targetPath: String { customRoot.isEmpty ? PhotosImport.defaultRoot.path : customRoot }
    private func chooseTarget() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.message = "In welchen Ordner sollen die Fotos kopiert werden?"
        panel.prompt = "Auswählen"
        if FileManager.default.fileExists(atPath: targetPath) { panel.directoryURL = URL(fileURLWithPath: targetPath, isDirectory: true) }
        if panel.runModal() == .OK, let url = panel.url { customRoot = url.path; message = nil }
    }
    private func start(_ album: Album) {
        start(count: album.count) { try await PhotosImport.run(album, progress: $0) }
    }
    private func start(count: Int, _ job: @escaping (@escaping @MainActor (Int, Int) -> Void) async throws -> ImportResult) {
        message = nil; processed = 0; total = count; phase = .importing
        work = Task {
            do {
                let result = try await job { processed = $0; total = $1 }
                if result.failed == result.total {
                    phase = pickedIDs.isEmpty ? .list : .ready
                    message = "Es konnte kein Foto kopiert werden. " + (result.reason ?? "")
                } else { done(result) }
            } catch is CancellationError {
            } catch {
                phase = pickedIDs.isEmpty ? .list : .ready
                message = error.localizedDescription
            }
        }
    }
}
