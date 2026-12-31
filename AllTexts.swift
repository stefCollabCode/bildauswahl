import SwiftUI

// Eine Schriftart und eine Farbe für alle Texte eines Buchs. Größen, Fett, Kursiv und Ausrichtung bleiben, wie sie sind.

/// Was zuletzt für alle Texte gewählt wurde. Neue Texte beginnen damit, einzelne dürfen danach abweichen.
struct BookBasis: Codable, Equatable, Sendable {
    /// Ist beides nil, wurde noch keine Schriftart gewählt.
    var family: String?, face: BookCover.Face?
    var ink: Int?
    var hasFont: Bool { family != nil || face != nil }
    /// Eine Grundschrift bleibt als Ersatz bestehen, falls es die Familie auf einem Mac nicht gibt.
    func font<T: Lettered>(_ x: inout T) { if hasFont { x.family = family; if let face { x.face = face } } }
}
/// Alles im Buch, was eine Schriftart hat.
protocol Lettered { var face: BookCover.Face { get set }; var family: String? { get set } }
extension BookText: Lettered {}
extension TextStyle: Lettered {}
extension BookLettering: Lettered {}
extension MapLettering: Lettered {}
extension StageList: Lettered {}
extension BookCover: Lettered {}

extension BookLayout {
    /// Gibt allen Texten die gewählte Schriftart und Farbe. Was in `look` fehlt, bleibt überall unverändert.
    mutating func dress(_ look: BookBasis) {
        var small = lettering ?? BookLettering(), info = signs ?? MapLettering()
        look.font(&small); look.font(&info)
        if let ink = look.ink { small.ink = ink; info.ink = ink }
        lettering = small == BookLettering() ? nil : small; signs = info == MapLettering() ? nil : info
        if var c = cover { look.font(&c); if let ink = look.ink { c.ink = ink }; cover = c }
        for i in pages.indices {
            if var list = pages[i].list { look.font(&list); if let ink = look.ink { list.ink = ink }; pages[i].list = list }
            if var texts = pages[i].texts { for t in texts.indices { look.font(&texts[t]); if let ink = look.ink { texts[t].ink = ink } }; pages[i].texts = texts }
        }
    }
}

extension BookDesign {
    /// Schriftart für alle Texte im Buch und für die Textstile.
    func setAllFonts(_ family: String?, _ face: BookCover.Face?) throws {
        let look = BookBasis(family: family, face: face)
        paint(nil) { b in var now = b.basis ?? BookBasis(); now.family = family; now.face = face; b.basis = now; b.dress(look) }
        try dressStyles(look)
    }
    /// Farbe für alle Texte im Buch und für die Textstile. `live` beim Ziehen im Farbwähler: Alles zusammen ist dann ein Schritt.
    func setAllInks(_ ink: Int, live: Bool = false) throws {
        let look = BookBasis(ink: ink)
        paint(live ? "all-ink" : nil) { b in var now = b.basis ?? BookBasis(); now.ink = ink; b.basis = now; b.dress(look) }
        try dressStyles(look)
    }
    private func dressStyles(_ look: BookBasis) throws {
        let next = styles.list.map { s in var s = s; look.font(&s); if let ink = look.ink { s.ink = ink }; return s }
        if next != styles.list { try styles.set(next) }
    }
    /// „Ohne Stil“ in der Schrift, die für alle Texte gilt.
    var bareStyle: TextStyle { var s = TextStyle.none; book.basis?.font(&s); if let ink = book.basis?.ink { s.ink = ink }; return s }
    /// Wo die Farbe für alle Texte auf dem Hintergrund kaum zu sehen ist. Texte auf Fotos zählen nicht, dort entscheidet das Foto.
    var pale: (pages: [Int], maps: Bool, cover: Bool) {
        guard let ink = book.basis?.ink else { return ([], false, false) }
        let pages = book.pages.enumerated().compactMap { i, p -> Int? in
            guard p.map == nil, abs(MapLettering.luma(ink) - MapLettering.luma(book.paper(p))) < 60 else { return nil }
            if p.list?.ink == ink { return i + 1 }
            if book.lettering?.ink == ink, p.layout.style != .bleed, p.photos.contains(where: { $0.map { book.labels($0.file) || book.note($0.file) != nil || book.dates($0.file) } ?? false }) { return i + 1 }
            let open = p.words.filter { !$0.isEmpty && $0.back == .none && $0.ink == ink }
            guard !open.isEmpty else { return nil }
            let photos = zip(p.photos, frames(p)).filter { $0.0 != nil }.map(\.1)
            return open.contains { t in !photos.contains { $0.intersects(t.frame(format)) } } ? i + 1 : nil
        }
        return (pages, book.signs?.ink == ink && MapLettering.faint(ink) && book.pages.contains { $0.map.map { $0.bare != true } ?? false }, book.cover.map { $0.ink == ink && $0.pale } ?? false)
    }
}

/// Ganz oben im Reiter „Text“.
struct AllTextsPanel: View {
    @ObservedObject var design: BookDesign
    @State private var message: String?
    var body: some View {
        let now = design.book.basis ?? BookBasis()
        PanelHead("Alle Texte im Buch")
        FontChooser(family: now.family, face: now.face ?? .modern, empty: now.hasFont ? nil : "Auswählen …") { family, face in attempt { try design.setAllFonts(family, face) } }
        ColorRows(title: "Textfarbe", chosen: now.ink, plain: 0x262626, blank: "Noch nicht gewählt") { v, live in attempt { try design.setAllInks(v, live: live) } }
        if let warning { PanelNote(warning, warn: true) }
        if let message { PanelNote(message, warn: true) }
        PanelNote("Ändert Cover, freie Texte, Texte unter den Fotos, Karten, Etappenlisten und deine Textstile. Alle Schriftgrößen bleiben. Danach kannst du jeden Text einzeln anpassen. Wählst du hier noch einmal, gilt es wieder für alle.")
    }
    private func attempt(_ work: () throws -> Void) {
        do { try work(); message = nil } catch { message = "Das Buch ist geändert, die Textstile nicht.\n" + error.localizedDescription }
    }
    private var warning: String? {
        let pale = design.pale; var places = [String]()
        if pale.cover { places.append("auf dem Cover") }
        if !pale.pages.isEmpty { places.append((pale.pages.count == 1 ? "auf Seite " : "auf den Seiten ") + pale.pages.prefix(6).map(String.init).joined(separator: ", ") + (pale.pages.count > 6 ? " und \(pale.pages.count - 6) weiteren" : "")) }
        if pale.maps { places.append("im Infofeld der Karten") }
        return places.isEmpty ? nil : "Diese Farbe ist \(places.joined(separator: " und ")) kaum zu sehen."
    }
}
