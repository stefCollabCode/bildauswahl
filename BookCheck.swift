import AppKit
import SwiftUI

// Prüfung vor dem Druck: sucht im ganzen Buch, was auf Papier stören würde, und führt mit einem Klick an die Stelle.

/// Etwas, das vor dem Druck auffällt.
struct BookFinding: Identifiable, Equatable {
    /// In dieser Reihenfolge stehen sie im Fenster. Die ersten verhindern den Export, die letzten sind nur Tipps.
    enum Kind: Int, CaseIterable {
        case missing, tour, count, blank, empty, coarse, long, spelling, twice, cover
        var title: String {
            switch self {
            case .missing: "Fotodateien fehlen"
            case .tour: "Karten und Listen ohne Tour"
            case .count: "Seitenzahl passt nicht"
            case .blank: "Leere Seiten"
            case .empty: "Leere Felder"
            case .coarse: "Zu wenig Bildpunkte"
            case .long: "Texte sind zu lang"
            case .spelling: "Vielleicht Tippfehler"
            case .twice: "Mehrmals im Buch"
            case .cover: "Kein Cover"
            }
        }
        var help: String {
            switch self {
            case .missing: "Lege die Dateien wieder an ihren alten Platz oder tausche die Fotos aus. Vorher lässt sich das Buch nicht exportieren."
            case .tour: "Die Tour dazu gibt es nicht mehr. Wähle eine andere oder lösche die Seite."
            case .count: "Die Anzahl der Seiten änderst du unter dem Buch in der Mitte."
            case .blank: "Diese Seiten werden weiß gedruckt."
            case .empty: "Diese Felder bleiben im Druck weiß."
            case .coarse: "Diese Fotos können im Druck unscharf wirken. Nimm ein kleineres Feld oder verkleinere den Zoom."
            case .long: "Das Ende fehlt im Druck."
            case .spelling: "Diese Wörter kennt die Rechtschreibprüfung nicht. Namen gehören oft dazu."
            case .twice: "Das kann gewollt sein."
            case .cover: "Du gestaltest es ganz am Anfang des Buchs."
            }
        }
        /// 0 verhindert den Export, 1 stört im Druck, 2 ist nur ein Tipp.
        var level: Int { self == .missing || self == .tour ? 0 : self == .twice || self == .cover ? 2 : 1 }
    }
    enum Goal: Equatable { case page(UUID), spot(BookDesign.Spot), text(UUID, UUID), note(BookDesign.Spot), title, subtitle, none }
    let kind: Kind, title: String, goal: Goal
    /// Nur bei Tippfehlern: das unbekannte Wort.
    var word: String?
    var id: String { "\(kind)|\(title)|\(goal)" }
}

/// Rechtschreibung für alle Texte im Buch.
@MainActor enum BookSpelling {
    static let key = "bookKnownWords"
    /// Wörter, bei denen jemand „Stimmt so“ gewählt hat.
    static var known: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    static func learn(_ word: String) { UserDefaults.standard.set(known.union([word]).sorted(), forKey: key) }
    /// Unbekannte Wörter, jedes einmal. In einem Reisebuch stehen oft englische Wörter, deshalb genügt es, wenn eine der Sprachen ein Wort kennt.
    static func unknown(_ text: String, except names: Set<String> = []) -> [String] {
        let checker = NSSpellChecker.shared, all = checker.availableLanguages
        let tongues = ["de", "en"].compactMap { l in all.first { $0 == l } ?? all.first { $0.hasPrefix(l) } }
        guard let first = tongues.first else { return [] }
        let known = known, whole = text as NSString
        var found = [String](), at = 0
        while at < whole.length {
            let r = checker.checkSpelling(of: text, startingAt: at, language: first, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            guard r.location != NSNotFound, r.length > 0 else { break }
            at = r.location + r.length
            let word = whole.substring(with: r)
            guard word.count > 2, !word.contains(where: \.isNumber), word != word.uppercased(), !known.contains(word), !names.contains(word.lowercased()), !found.contains(word) else { continue }
            if tongues.dropFirst().contains(where: { checker.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound }) { continue }
            found.append(word)
        }
        return found
    }
    static func words(_ text: String) -> [String] { text.split { !$0.isLetter && $0 != "-" }.map { $0.lowercased() } }
}

extension BookDesign {
    /// Alle Dateien, die das Buch braucht und die nicht da sind.
    nonisolated static func absent(_ files: Set<String>) -> Set<String> { files.filter { !FileManager.default.fileExists(atPath: $0) } }

    /// Prüft das ganze Buch. `absent` nennt fehlende Dateien, sie werden vorher im Hintergrund gesucht.
    func findings(absent: Set<String>) -> [BookFinding] {
        var list = [BookFinding]()
        func add(_ kind: BookFinding.Kind, _ title: String, _ goal: BookFinding.Goal, word: String? = nil) { list.append(BookFinding(kind: kind, title: title, goal: goal, word: word)) }
        if let pageHint { add(.count, pageHint, .none) }
        let maps = tours.maps(book), tables = tours.tables(book)
        // Orte der Fotos und Namen der Touren sind keine Tippfehler.
        let places = book.printed.compactMap { PlaceNames.shared.places[url($0)] }.flatMap { [$0.name, $0.country] }
        let names = Set((places + tours.tours.flatMap { [$0.name] + $0.stages.flatMap { [$0.start, $0.goal] } }).flatMap(BookSpelling.words))
        func spell(_ text: String, _ where: String, _ goal: BookFinding.Goal) { for word in BookSpelling.unknown(text, except: names) { add(.spelling, "„\(word)“ · \(`where`)", goal, word: word) } }
        func photo(_ p: BookPhoto, _ frame: CGRect?, _ place: String, _ spot: Spot) {
            let name = url(p.file).lastPathComponent
            if absent.contains(p.file) { add(.missing, "\(place) · \(name)", .spot(spot)) } else if let frame, coarse(p, frame) { add(.coarse, "\(place) · \(name)", .spot(spot)) }
        }
        if let cover = book.cover, let shape {
            for (i, frame) in cover.frames(shape).sorted(by: { $0.key < $1.key }) { if let p = cover.shown(i) { photo(p, frame, "Cover", Spot(page: BookCover.id, slot: i)) } }
            spell(cover.title, "Cover", .title); spell(cover.subtitle, "Cover", .subtitle)
        } else if shape != nil, !book.pages.isEmpty { add(.cover, "Das Buch hat noch kein Cover.", .none) }
        for (i, page) in book.pages.enumerated() {
            let place = page.span == nil ? "Seite \(i + 1)" : "Seiten \(i + 1)–\(i + 2)"
            if page.map != nil, maps[page.id] == nil { add(.tour, "Seite \(i + 1) · Karte", .page(page.id)) }
            if page.list != nil, tables[page.id] == nil { add(.tour, "Seite \(i + 1) · Etappenliste", .page(page.id)) }
            if page.span?.right != true {
                if page.isBlank, page.list == nil, page.span == nil { add(.blank, place, .page(page.id)) }
                else if !page.solo, page.map == nil {
                    let empty = page.photos.indices.filter { page.photos[$0] == nil }
                    if let first = empty.first { add(.empty, place + (empty.count > 1 ? " · \(empty.count) Felder" : ""), .spot(Spot(page: page.id, slot: first))) }
                }
                let frames = frames(page)
                for (s, p) in page.photos.enumerated() {
                    guard let p else { continue }
                    let spot = Spot(page: page.id, slot: s)
                    photo(p, frames.indices.contains(s) ? frames[s] : nil, place, spot)
                    if let note = book.note(p.file) {
                        if cutsNote(p.file) { add(.long, "\(place) · Bildunterschrift", .note(spot)) }
                        spell(note, place, .note(spot))
                    }
                }
            }
            for text in page.words where !text.isEmpty {
                if !text.fits(format) { add(.long, "Seite \(i + 1) · Text", .text(page.id, text.id)) }
                spell(text.text, "Seite \(i + 1)", .text(page.id, text.id))
            }
        }
        // Dass das Titelfoto innen noch einmal vorkommt, ist üblich.
        for (file, all) in homes.sorted(by: { ($0.value[0].number, $0.key) < ($1.value[0].number, $1.key) }) {
            let inner = all.filter { $0.number > 0 }
            if inner.count > 1 { add(.twice, "\(url(file).lastPathComponent) · \(Self.places(inner))", .spot(inner[1].spot)) }
        }
        return list
    }
    /// Zeigt die Stelle im Buch und rechts, was dort eingestellt ist.
    func go(_ goal: BookFinding.Goal) {
        placing = nil; swapping = nil
        switch goal {
        case .page(let id): slot = nil; text = nil; page = id; zoom?.reveal(id)
        case .spot(let spot): text = nil; if book[spot.page, spot.slot] == nil { show(spot) } else { inspect(spot) }; zoom?.reveal(spot.page)
        case .text(let page, let id): pickText(page, id); zoom?.reveal(page)
        case .note(let spot): open(.note, page: spot.page, slot: spot.slot); zoom?.reveal(spot.page)
        case .title: open(.title, page: BookCover.id); zoom?.reveal(BookCover.id)
        case .subtitle: open(.subtitle, page: BookCover.id); zoom?.reveal(BookCover.id)
        case .none: break
        }
    }
}

/// Ergebnis der Prüfung. Bleibt offen, während man eine Stelle nach der anderen ansieht.
struct BookCheckPanel: View {
    @ObservedObject var design: BookDesign
    let close: () -> Void
    /// nil, solange noch geprüft wird.
    @State private var found: [BookFinding]?
    @State private var last: String?
    /// Zählt hoch, wenn ein Wort als richtig gemerkt wurde.
    @State private var learned = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Buch prüfen").font(.headline); Spacer(); Button("Fertig", action: close).keyboardShortcut(.defaultAction) }.padding(14)
            Divider()
            if let found { result(found) } else { ProgressView("Das Buch wird geprüft …").frame(maxWidth: .infinity).padding(40) }
        }.frame(width: 340)
            .task(id: Look(book: design.book, sizes: design.sizes.count, learned: learned)) {
                // Beim Tippen und Ziehen nicht jeden Zwischenstand prüfen.
                if found != nil { try? await Task.sleep(for: .seconds(0.4)) }
                let files = design.book.printed, absent = await Task.detached { BookDesign.absent(files) }.value
                if !Task.isCancelled { found = design.findings(absent: absent) }
            }
    }
    private struct Look: Equatable { let book: BookLayout, sizes: Int, learned: Int }
    static func summary(_ found: [BookFinding]) -> (text: String, icon: String, level: Int) {
        let stop = found.filter { $0.kind.level == 0 }.count, warn = found.filter { $0.kind.level == 1 }.count
        if stop > 0 { return ("So lässt sich das Buch noch nicht exportieren.", "xmark.octagon.fill", 0) }
        if warn > 0 { return (warn == 1 ? "Eine Stelle solltest du dir ansehen." : "\(warn) Stellen solltest du dir ansehen.", "exclamationmark.triangle.fill", 1) }
        return ("Alles in Ordnung. Das Buch ist bereit für den Druck.", "checkmark.circle.fill", 2)
    }
    @ViewBuilder private func result(_ found: [BookFinding]) -> some View {
        let sum = Self.summary(found)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label { Text(sum.text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: sum.icon).foregroundStyle(sum.level == 0 ? .red : sum.level == 1 ? .orange : .green) }.font(.body.weight(.medium))
                ForEach(BookFinding.Kind.allCases, id: \.self) { kind in
                    let list = found.filter { $0.kind == kind }
                    if !list.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 5) {
                            PanelHead(kind.title + (list.count > 1 ? " (\(list.count))" : ""))
                            PanelNote(kind.help)
                            ForEach(list) { row($0) }
                        }
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: min(480, 90 + Double(found.count)*30 + Double(Set(found.map(\.kind)).count)*70))
    }
    @ViewBuilder private func row(_ f: BookFinding) -> some View {
        if f.goal == .none { Text(f.title).fixedSize(horizontal: false, vertical: true) }
        else {
            HStack(spacing: 6) {
                Button { last = f.id; design.go(f.goal) } label: {
                    HStack(spacing: 6) { Text(f.title).lineLimit(1).truncationMode(.middle); Spacer(minLength: 2); Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                        .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
                        .background(last == f.id ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }.buttonStyle(.plain).help("Diese Stelle zeigen")
                if let word = f.word { Button("Stimmt so") { BookSpelling.learn(word); learned += 1 }.controlSize(.small).help("„\(word)“ nicht mehr melden, auch in anderen Büchern nicht") }
            }
        }
    }
}
