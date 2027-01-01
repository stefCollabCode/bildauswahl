import CryptoKit
import SwiftUI

// Schaut sich die Fotos des geöffneten Ordners einmal an und merkt sich das Ergebnis. Davon leben die Suche nach Inhalten und die Serien.

/// Fast gleiche Fotos, die kurz nacheinander entstanden sind.
struct PhotoSeries: Identifiable, Equatable {
    var photos: [URL], best: URL
    var id: URL { photos[0] }
    /// So ähnlich müssen sich zwei Aufnahmen sein, die höchstens `pause` Sekunden auseinanderliegen.
    static let alike = 0.5, pause = 120.0
    /// Ohne Aufnahmezeit zählt nur das Aussehen, dann strenger.
    static let same = 0.3

    /// `photos` in ihrer zeitlichen Reihenfolge. Verglichen wird mit der vorigen Aufnahme und mit der ersten, damit eine Serie nicht langsam zu einem anderen Motiv wandert.
    static func find(_ photos: [URL], _ looks: [URL: PhotoLook]) -> [PhotoSeries] {
        let order = photos.enumerated().filter { looks[$0.element] != nil }.sorted {
            let a = looks[$0.element]!.date ?? .distantFuture, b = looks[$1.element]!.date ?? .distantFuture
            return a == b ? $0.offset < $1.offset : a < b
        }.map(\.element)
        var groups = [[URL]]()
        for url in order {
            if let first = groups.last?.first, let last = groups.last?.last {
                let now = looks[url]!, before = looks[last]!
                let near = now.date.flatMap { d in before.date.map { abs(d.timeIntervalSince($0)) <= pause } }
                let limit = near == true ? alike : near == nil ? same : 0
                if now.distance(before) <= limit, now.distance(looks[first]!) <= limit*1.25 { groups[groups.count - 1].append(url); continue }
            }
            groups.append([url])
        }
        return groups.filter { $0.count > 1 }.map { PhotoSeries(photos: $0, best: best($0, looks)) }
    }
    /// Zuerst zählen offene Augen, dann Schärfe und bei Menschen, wie gut sie getroffen sind. Bei Gleichstand gewinnt das frühere Foto.
    static func best(_ photos: [URL], _ looks: [URL: PhotoLook]) -> URL {
        func rank(_ url: URL) -> Double {
            guard let look = looks[url] else { return -100 }
            return -Double(look.shut)*10 + look.sharp + (look.portrait ?? 0)
        }
        // Sind auf einem Foto weniger Menschen zu sehen, hat sich dort meist jemand weggedreht.
        let most = photos.compactMap { looks[$0]?.faces }.max() ?? 0, full = photos.filter { looks[$0]?.faces == most }
        return (full.isEmpty ? photos : full).reduce(nil as URL?) { best, url in best.map { rank(url) > rank($0) + 0.01 ? url : $0 } ?? url }!
    }
}

@MainActor final class PhotoSense: ObservableObject {
    /// Ergebnisse des geöffneten Ordners.
    @Published private(set) var looks = [URL: PhotoLook]()
    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    /// Fotos, die nur in der Cloud liegen. Sie müssten erst geladen werden und bleiben deshalb außen vor.
    @Published private(set) var remote = 0
    private var files = [URL](), locked = Set<String>(), key = ""
    private var worker: Task<Void, Never>?
    /// Was gelesen wird, solange niemand etwas anderes angibt. Tests setzen hier eigene Ergebnisse ein.
    var read: @Sendable (URL) -> PhotoLook? = { PhotoLook.read($0) }

    private static var folder: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("io.github.stefcollabcode.bildauswahl") }
    nonisolated private static func stamp(_ url: URL) -> (Date?, Int?) {
        // Ein neuer Verweis, weil URL gelesene Angaben selbst behält.
        let v = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]); return (v?.contentModificationDate, v?.fileSize)
    }

    /// `locked` nennt Fotos, die für KI gesperrt sind. Sie werden nicht angesehen, und was über sie bekannt war, gilt nicht mehr.
    func use(_ next: [URL], locked: Set<String>) {
        guard next != files || locked != self.locked else { return }
        let again = running
        stop(); files = next; self.locked = locked; looks = [:]; remote = 0
        guard let first = next.first else { key = ""; return }
        key = SHA256.hash(data: Data(first.deletingLastPathComponent().standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        // Was schon bekannt ist, steht gleich bereit, ohne neu zu rechnen.
        work(fresh: again)
    }
    /// Alle Fotos kennen oder gerade kennenlernen.
    func start() { if !running, !files.isEmpty, done < total || total == 0 { work(fresh: true) } }
    func stop() { worker?.cancel(); worker = nil; if running { running = false }; done = 0; total = 0 }
    var ready: Bool { !running && total > 0 && done == total }

    private func work(fresh: Bool) {
        worker?.cancel()
        let all = files.filter { !locked.contains($0.lastPathComponent) }, file = Self.folder.appendingPathComponent(key + "-inhalt1.plist"), read = read, held = locked
        if fresh { running = true; done = 0; total = all.count }
        worker = Task { [weak self] in
            let (known, open, far) = await Task.detached(priority: .userInitiated) { () -> ([URL: PhotoLook], [URL], Int) in
                let old = (try? PropertyListDecoder().decode([String: PhotoLook].self, from: Data(contentsOf: file))) ?? [:]
                var known = [URL: PhotoLook](), open = [URL](), far = 0
                for url in all {
                    let (modified, size) = Self.stamp(url)
                    if var look = old[url.lastPathComponent], modified != nil, look.modified == modified, look.size == size {
                        // Ein selbst festgelegtes Datum kann sich ändern, ohne dass die Datei es tut.
                        if let own = PhotoNotes.shared[url]?.date { look.date = own }
                        known[url] = look
                    } else if Loading.isRemote(url) { far += 1 } else { open.append(url) }
                }
                return (known, open, far)
            }.value
            guard !Task.isCancelled, let self else { return }
            looks = known; remote = far
            guard fresh || open.isEmpty else { return }
            total = known.count + open.count; done = known.count
            guard !open.isEmpty else { running = false; return }
            // `all` ist der ganze Stand dieses Ordners, `fresh` sind die Fotos, die noch nicht angezeigt werden.
            var all = known, fresh = [URL: PhotoLook](), next = 0, count = known.count
            await withTaskGroup(of: (URL, PhotoLook?).self) { group in
                func add() {
                    guard next < open.count, !Task.isCancelled else { return }
                    let url = open[next]; next += 1
                    group.addTask(priority: .utility) {
                        guard !Task.isCancelled else { return (url, nil) }
                        let (modified, size) = Self.stamp(url)
                        var look = autoreleasepool { read(url) }
                        look?.modified = modified; look?.size = size
                        return (url, look)
                    }
                }
                // Drei gleichzeitig lassen dem Rechner noch Luft.
                for _ in 0..<3 { add() }
                for await (url, look) in group {
                    if Task.isCancelled { break }
                    if let look { fresh[url] = look; all[url] = look }
                    count += 1; add()
                    if fresh.count >= 24 || count == self.total { self.looks.merge(fresh) { _, new in new }; fresh = [:] }
                    if count % 4 == 0 || count == self.total { self.done = count }
                    if count % 200 == 0 { Self.save(all, file, held) }
                }
            }
            if !Task.isCancelled { self.looks.merge(fresh) { _, new in new }; done = total; running = false }
            // Auch nach einem Abbruch merken, dann geht es beim nächsten Mal dort weiter.
            Self.save(all, file, held)
        }
    }
    private static func save(_ looks: [URL: PhotoLook], _ file: URL, _ locked: Set<String>) {
        guard !looks.isEmpty else { return }
        let all = Dictionary(looks.map { ($0.key.lastPathComponent, $0.value) }, uniquingKeysWith: { a, _ in a }).filter { !locked.contains($0.key) }
        Task.detached(priority: .utility) {
            let coder = PropertyListEncoder(); coder.outputFormat = .binary
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? coder.encode(all).write(to: file, options: .atomic)
        }
    }
    /// Ob ein Foto vielleicht unscharf ist. Ohne Ergebnis nein.
    func blurry(_ url: URL) -> Bool { looks[url]?.blurry == true }
}

// MARK: Fenster

/// Serien und unscharfe Fotos durchsehen. Die App schlägt vor, entschieden wird hier per Klick.
struct SeriesPanel: View {
    @ObservedObject var sense: PhotoSense
    /// Fotos in der angezeigten Reihenfolge, ohne aussortierte.
    let photos: [URL]
    let picked: (URL) -> Bool
    /// Behalten in die Auswahl aufnehmen, die übrigen aussortieren.
    let add: ([URL]) -> Void, drop: ([URL]) -> Void, close: () -> Void
    enum Part { case series, blurry }
    @State private var part = Part.series
    @State private var series = [PhotoSeries]()
    @State private var soft = [URL]()
    /// Fotos, die bleiben sollen, und unscharfe, die weg sollen.
    @State private var keep = Set<URL>()
    @State private var away = Set<URL>()
    @State private var large: URL?
    /// Es wurde schon etwas aussortiert, dann heißt „Schließen“ „Fertig“.
    @State private var acted = false

    /// Was am Anfang bleibt: Hast du aus einer Serie schon gewählt, gilt deine Wahl, sonst der Vorschlag.
    static func first(_ series: [PhotoSeries], picked: (URL) -> Bool) -> Set<URL> {
        Set(series.flatMap { s in let own = s.photos.filter(picked); return own.isEmpty ? [s.best] : own })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Fotos aufräumen").font(.title2.bold())
                Text(part == .series ? "Fast gleiche Aufnahmen stehen hier nebeneinander. Die App schlägt je Serie ein Foto vor: offene Augen, dann Schärfe. Ein Klick ändert, was bleibt."
                     : "Diese Fotos sind vielleicht unscharf. Manches davon ist gewollt, etwa Nebel oder Bewegung. Ein Klick nimmt den Haken weg, wenn ein Foto weg soll.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("Bereich", selection: $part) { Text("Serien (\(series.count))").tag(Part.series); Text("Vielleicht unscharf (\(soft.count))").tag(Part.blurry) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }.padding(20)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            foot.padding(16)
        }.frame(width: 860, height: 640)
            .overlay { if let large { enlarged(large) } }
            .onAppear { sense.start(); renew() }
            .onChange(of: sense.running) { _, on in if !on { renew() } }
            .onChange(of: photos) { _, _ in renew() }
    }
    private func renew() {
        guard !sense.running else { return }
        series = PhotoSeries.find(photos, sense.looks); soft = photos.filter(sense.blurry)
        let old = keep; keep = Self.first(series) { picked($0) || old.contains($0) }; away = away.intersection(soft)
        if series.isEmpty, !soft.isEmpty { part = .blurry }
    }
    @ViewBuilder private var content: some View {
        if sense.running {
            VStack(spacing: 12) {
                ProgressView(value: Double(sense.done), total: Double(max(1, sense.total))).frame(width: 300)
                Text("Fotos werden angesehen: \(sense.done) von \(sense.total)").monospacedDigit()
                Text("Alles bleibt auf diesem Mac. Beim nächsten Mal geht es schneller.").font(.callout).foregroundStyle(.secondary)
            }
        } else if part == .series, series.isEmpty {
            ContentUnavailableView(acted ? "Keine Serien mehr" : "Keine Serien gefunden", systemImage: "square.stack", description: Text(acted ? "Doppelte Fotos sind aussortiert. Weiter geht es mit „Bewerten“." : "In diesem Ordner gibt es keine fast gleichen Fotos, die kurz nacheinander entstanden sind."))
        } else if part == .blurry, soft.isEmpty {
            ContentUnavailableView("Keine unscharfen Fotos gefunden", systemImage: "camera.aperture")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if part == .series { ForEach(series) { group($0) } }
                    else { tiles(soft) { tile($0, on: !away.contains($0), note: nil) { u in if away.remove(u) == nil { away.insert(u) } } } }
                }.padding(20)
            }
        }
    }
    private func tiles<V: View>(_ list: [URL], @ViewBuilder _ tile: @escaping (URL) -> V) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 12)], alignment: .leading, spacing: 12) { ForEach(list, id: \.self) { tile($0) } }
    }
    private func group(_ s: PhotoSeries) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { PanelPart(title(s)); Spacer(); if s.photos.contains(where: { !keep.contains($0) }) { Button("Alle behalten") { keep.formUnion(s.photos) }.controlSize(.small) } }
            tiles(s.photos) { u in tile(u, on: keep.contains(u), note: note(u, s)) { if keep.remove($0) == nil { keep.insert($0) } } }
        }
    }
    private func title(_ s: PhotoSeries) -> String {
        "\(s.photos.count) Fotos" + (sense.looks[s.photos[0]]?.date.map { " · " + $0.formatted(.dateTime.day().month(.wide).hour().minute().locale(Locale(identifier: "de_DE"))) } ?? "")
    }
    private func note(_ u: URL, _ s: PhotoSeries) -> String? {
        let look = sense.looks[u]
        if u == s.best { return "Vorschlag" }
        return look.map { $0.shut > 0 ? "Augen zu" : $0.blurry ? "Unscharf" : nil } ?? nil
    }
    private func tile(_ u: URL, on: Bool, note: String?, _ act: @escaping (URL) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Photograph(url: u, pixels: 800, guide: .off, turns: 0, backdrop: Color.primary.opacity(0.05)).allowsHitTesting(false)
                .aspectRatio(1.4, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).opacity(on ? 1 : 0.4)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "xmark.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.accentColor : .gray).padding(6)
                }
                .overlay(alignment: .bottomTrailing) {
                    Button { large = u } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.bold)).foregroundStyle(.white).padding(6).background(.black.opacity(0.5), in: Circle()) }
                        .buttonStyle(.plain).padding(6).help("Groß ansehen").accessibilityLabel(u.deletingPathExtension().lastPathComponent + " groß ansehen")
                }
            HStack(spacing: 4) {
                Text(u.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if let note { Text(note).foregroundStyle(note == "Vorschlag" ? Color.accentColor : .orange).fixedSize() }
            }.font(.caption)
        }.contentShape(Rectangle()).onTapGesture { act(u) }
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isButton).accessibilityLabel(u.deletingPathExtension().lastPathComponent + (note.map { ", " + $0 } ?? "")).accessibilityValue(on ? "Bleibt" : "Bleibt nicht").accessibilityAction { act(u) }
    }
    private func enlarged(_ u: URL) -> some View {
        Photograph(url: u, pixels: 1600, guide: .off, turns: 0).background(.black.opacity(0.9)).contentShape(Rectangle()).onTapGesture { large = nil }
            .overlay(alignment: .topTrailing) { Button { large = nil } label: { Image(systemName: "xmark.circle.fill").font(.title) }.buttonStyle(.plain).foregroundStyle(.white).padding(14).keyboardShortcut(.cancelAction).accessibilityLabel("Großes Foto schließen") }
    }
    @ViewBuilder private var foot: some View {
        let others = series.flatMap(\.photos).filter { !keep.contains($0) }, fresh = series.flatMap(\.photos).filter { keep.contains($0) && !picked($0) }
        HStack(spacing: 10) {
            Text(sense.remote > 0 ? "\(sense.remote == 1 ? "1 Foto liegt" : "\(sense.remote) Fotos liegen") nur in der Cloud und \(sense.remote == 1 ? "fehlt" : "fehlen") hier." : "Aussortierte Fotos bleiben im Ordner und lassen sich zurückholen.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            // Ist nichts mehr zu tun, bleibt nur „Fertig“ als vorgeschlagener Knopf.
            let over = acted && !sense.running && (part == .series ? others.isEmpty && fresh.isEmpty : away.isEmpty)
            if over { Button("Fertig", action: close).buttonStyle(.borderedProminent).keyboardShortcut(large == nil ? .defaultAction : nil) }
            else if large == nil { Button(acted ? "Fertig" : "Schließen", action: close).keyboardShortcut(.cancelAction) } else { Button(acted ? "Fertig" : "Schließen", action: close) }
            if over { EmptyView() } else if part == .series {
                Button("Zur Auswahl hinzufügen (\(fresh.count))") { add(fresh) }.disabled(sense.running || fresh.isEmpty).help("Alle Fotos mit Haken auswählen")
                Button("Übrige aussortieren (\(others.count))") { acted = true; drop(others) }.buttonStyle(.borderedProminent).disabled(sense.running || others.isEmpty).help("Alle Fotos dieser Serien ohne Haken aussortieren")
            } else {
                Button("Übrige aussortieren (\(away.count))") { acted = true; drop(soft.filter(away.contains)) }.buttonStyle(.borderedProminent).disabled(sense.running || away.isEmpty).help("Alle Fotos ohne Haken aussortieren")
            }
        }
    }
}
