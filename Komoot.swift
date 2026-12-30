import SwiftUI
import WebKit

// Etappen aus komoot laden: eine ganze Collection oder einzelne geplante und gefahrene Touren. Die Anmeldung geschieht auf der komoot-Seite selbst, die App sieht das Passwort nicht.
// Strecken kommen ausschließlich über komoots eigenen Knopf „GPX-Datei herunterladen“, nacheinander und mit Pausen.

/// Was auf den komoot-Seiten steht, und wie die App es deutet.
enum Komoot {
    struct Collection: Identifiable, Equatable, Sendable { let id, name: String; var image: URL? }
    /// Was die Auswahl zeigt. Die Listen stehen im eigenen Profil bei komoot.
    enum Source: CaseIterable, Sendable {
        case collections, planned, recorded
        var title: String { self == .collections ? "Collections" : self == .planned ? "Geplant" : "Gefahren" }
        var path: String { self == .collections ? "collections" : self == .planned ? "routes" : "activities" }
    }
    /// Eine einzelne Tour aus der Liste der geplanten oder gefahrenen Touren, neueste zuerst.
    struct Trip: Identifiable, Equatable, Sendable { let id, name, date: String; var image: URL?; let facts: StageFacts }
    /// Eine Etappe, wie sie auf der Collection-Seite steht.
    struct Card: Equatable, Sendable { let id: String; let position: Int, name: String, facts: StageFacts }

    // MARK: Seiten lesen
    /// Die Angaben auf der Seite, noch als Text. Fehlt etwas, liefert das Skript eine leere Liste oder null.
    struct Page: Decodable {
        struct Link: Decodable { let id, name: String; let image: String? }
        struct Row: Decodable { let id: String; let position, name, distance, duration, up, down: String }
        let path: String, ready: Bool, user: String?, title: String?, total: Int?, cards: Int
        struct Item: Decodable { let id, name, date, distance, duration, up, down: String; let image: String? }
        let collections: [Link], tours: [Row], items: [Item], download: Bool
    }
    /// Sucht komoots Knopf zum Herunterladen. Ein kurzer Text mit „GPX“ muss direkt um ihn herum stehen, und es zählt der Knopf, der ihm am nächsten ist. So ist nie ein anderer gemeint.
    private static let button = """
    const gpx = () => {
      const same = [...document.querySelectorAll('button, a[role=button]')].filter(b => /^(herunterladen|download)$/i.test((b.textContent || '').trim()));
      let best = null, near = 5;
      for (const b of same) for (let p = b.parentElement, i = 0; p && i < near; p = p.parentElement, i++) {
        if (p.textContent.length > 400 || same.some(o => o !== b && p.contains(o))) break;
        if (/gpx/i.test(p.textContent)) { best = b; near = i; break; }
      }
      return best;
    };
    """
    static let read = button + """
    const text = (e) => ((e && (e.innerText || e.textContent)) || '').replace(/\\s+/g, ' ').trim();
    const number = (s, r) => { const m = (s || '').match(r); return m ? m[1] : null; };
    const inside = document.querySelector('[data-test-id="account-dropdown"]');
    const me = document.querySelector('[data-test-id="global-header"] [href*="/saved-routes/"], [data-test-id="global-header"] [href*="/user/"]');
    // Titelbild in der kleinsten angebotenen Größe
    const photo = (a) => [...a.querySelectorAll('img')].flatMap(i => [(i.getAttribute('srcset') || '').trim().split(/\\s+/)[0], i.currentSrc, i.src]).find(u => /^https:/.test(u || '')) || null;
    const seen = new Set(), collections = [], tours = [];
    for (const a of document.querySelectorAll('a[data-test-id="c_card"][href*="/collection/"]')) {
      const id = number(a.getAttribute('href'), /\\/collection\\/(\\d+)/), img = a.querySelector('img[alt]');
      const name = ((a.innerText || '').split('\\n').map(s => s.trim()).filter(Boolean)[0] || (img && img.alt) || '').trim();
      if (id && name && !seen.has(id)) { seen.add(id); collections.push({ id, name, image: photo(a) }); }
    }
    for (const c of document.querySelectorAll('[data-test-id="tour-card"]')) {
      const a = c.querySelector('a[href*="/tour/"]'), id = a && number(a.getAttribute('href'), /\\/tour\\/(\\d+)/);
      if (!id || tours.some(t => t.id === id)) continue;
      const heads = [...c.querySelectorAll('h2, h3, h4')].filter(h => h.closest('a') === a).map(text);
      const value = (k) => text(c.querySelector('[data-test-id="' + k + '_value"]') || c.querySelector('[data-test-id="' + k + '"]'));
      tours.push({ id, position: number(heads[0], /^#(\\d+)\\.?$/) || '', name: heads.find(h => !/^#\\d+\\.?$/.test(h)) || '',
        distance: value('t_distance'), duration: value('t_duration'), up: value('t_elevation_up'), down: value('t_elevation_down') });
    }
    const items = new Map();
    for (const c of document.querySelectorAll('[data-test-id="tours_list_item"]')) {
      const a = c.querySelector('a[data-test-id="tours_list_item_title"]'), id = a && number(a.getAttribute('href'), /\\/tour\\/(\\d+)/);
      if (!id || items.has(id)) continue;
      const value = (k) => text(c.querySelector('[data-test-id="' + k + '_value"]') || c.querySelector('[data-test-id="' + k + '"]'));
      items.set(id, { id, name: text(a), date: text(c.querySelector('[data-test-id="tours_list_item_date"]')).split('•')[0].trim(), image: photo(c),
        distance: value('t_distance'), duration: value('t_duration'), up: value('t_elevation_up'), down: value('t_elevation_down') });
    }
    // Im Profil steht neben jeder Liste, wie viele Einträge sie hat. Tausender können mit Punkt geschrieben sein.
    const here = location.pathname.split('/').pop();
    const count = [...document.querySelectorAll('a[href$="/' + here + '"]')].map(a => number(text(a), /(\\d[\\d.]*)\\s*$/)).find(Boolean);
    return JSON.stringify({ path: location.pathname, ready: document.readyState === 'complete', user: inside && me ? number(me.getAttribute('href'), /\\/(?:saved-routes|user)\\/(\\d+)/) : null,
      title: text(document.querySelector('h1')) || null, total: count ? parseInt(count.replace(/\\./g, ''), 10) : null, cards: document.querySelectorAll('a[data-test-id="c_card"]').length, collections, tours, items: [...items.values()], download: !!gpx() });
    """
    /// Erst ein Stück hoch, dann ganz nach unten, damit die Seite das Ende auch beim zweiten Mal bemerkt.
    static let scroll = "window.scrollBy(0, -600); await new Promise(r => setTimeout(r, 80)); window.scrollTo(0, document.documentElement.scrollHeight); return null;"
    static let press = button + "const b = gpx(); if (b) b.click(); return !!b;"

    // MARK: Deuten
    /// Die Datei aus einer Adresse wie „data:attachment/file;base64,…“.
    static func file(_ url: URL) -> Data? {
        let text = url.absoluteString; guard text.hasPrefix("data:attachment/file;"), let comma = text.firstIndex(of: ",") else { return nil }
        let body = String(text[text.index(after: comma)...])
        return Data(base64Encoded: body.removingPercentEncoding ?? body)
    }
    static func meters(_ s: String) -> Double? {
        let parts = s.split(separator: " "); guard let first = parts.first, let n = FactText.number(String(first)) else { return nil }
        switch parts.count > 1 ? parts[1].lowercased() : "" { case "km": return n*1000; case "m": return n; case "mi": return n*1609.344; case "ft": return n*0.3048; default: return nil }
    }
    static func seconds(_ s: String) -> Double? { s.split(separator: " ").first.flatMap { FactText.time(String($0)) } }
    static func cards(_ rows: [Page.Row]) -> [Card] {
        rows.enumerated().map { i, r in
            Card(id: r.id, position: Int(r.position) ?? i + 1, name: r.name, facts: StageFacts(meters: meters(r.distance) ?? 0, up: meters(r.up), down: meters(r.down), seconds: seconds(r.duration)))
        }
    }
    /// Ob jeder Name eine eigene Nummer trägt. Sonst entscheidet das Datum, denn komoot ordnet Collections nicht nach Datum.
    static func numbered(_ cards: [Card]) -> Bool { Set(cards.compactMap { GPX.number($0.name) }).count == cards.count }
    /// Nummern aus den Namen („3 Voss-Flåm“), wenn sie überall stehen und eindeutig sind, sonst die Reihenfolge der Collection.
    static func numbers(_ cards: [Card]) -> [String: Int] {
        let named = cards.compactMap { GPX.number($0.name) }, good = numbered(cards)
        return Dictionary(cards.enumerated().map { ($1.id, good ? named[$0] : $1.position) }, uniquingKeysWith: { a, _ in a })
    }
    /// Start und Ziel aus Namen wie „1 Bergen-Voss“. Bei mehreren Strichen ist unklar, was zusammengehört, dann hilft die Ortssuche.
    static func ends(_ name: String) -> (String, String) {
        let known = GPX.ends(name); if !known.0.isEmpty { return known }
        let plain = name.replacingOccurrences(of: #"(?i)^\s*(?:(?:tag|etappe|day|stage)\s*)?\d{0,3}[\s.:_-]*"#, with: "", options: .regularExpression)
        for pattern in [#"\s+[-–—]+\s+"#, #"\s*[-–—]\s*"#] {
            let parts = plain.replacingOccurrences(of: pattern, with: "\u{1}", options: .regularExpression).split(separator: "\u{1}", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts.allSatisfy({ !$0.isEmpty }), parts[1].range(of: #"(?i)^(rund|tour|etappe|schleife)"#, options: .regularExpression) == nil { return (parts[0], parts[1]) }
            if parts.count > 1 { break }
        }
        return ("", "")
    }
    static func collections(_ links: [Page.Link]) -> [Collection] { links.map { Collection(id: $0.id, name: $0.name, image: $0.image.flatMap(URL.init(string:))) } }
    static func trips(_ items: [Page.Item]) -> [Trip] {
        items.map { Trip(id: $0.id, name: $0.name.isEmpty ? "Tour ohne Namen" : $0.name, date: $0.date, image: $0.image.flatMap(URL.init(string:)), facts: StageFacts(meters: meters($0.distance) ?? 0, up: meters($0.up), down: meters($0.down), seconds: seconds($0.duration))) }
    }
    /// Die älteste Tour kommt zuerst, komoot zeigt die neueste oben.
    static func cards(_ trips: [Trip]) -> [Card] { trips.reversed().enumerated().map { Card(id: $1.id, position: $0 + 1, name: $1.name, facts: $1.facts) } }
    /// Name für eine neue Tour: die Wörter, mit denen alle beginnen, ohne „Tag 1“ und Ähnliches am Ende.
    static func common(_ names: [String]) -> String {
        guard let first = names.first, names.count > 1 else { return names.first ?? "Touren aus komoot" }
        var words = first.split(separator: " ")
        for name in names.dropFirst() { let next = name.split(separator: " "); words = Array(zip(words, next).prefix { $0 == $1 }.map(\.0)) }
        while let last = words.last, !last.contains(where: \.isLetter) || ["tag", "etappe", "day", "stage", "von"].contains(last.lowercased()) { words.removeLast() }
        return words.isEmpty ? "Touren aus komoot" : words.joined(separator: " ")
    }
    /// Auch Datum und Jahr zählen beim Filtern.
    static func matches(_ all: [Trip], _ text: String) -> [Trip] { let p = plain(text); return p.isEmpty ? all : all.filter { plain($0.name + " " + $0.date).contains(p) } }
    /// Groß- und Kleinschreibung, Akzente, Striche und Leerzeichen spielen beim Filtern keine Rolle.
    static func plain(_ s: String) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "de_DE")).replacingOccurrences(of: "ß", with: "ss").unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }
    static func matches(_ all: [Collection], _ text: String) -> [Collection] { let p = plain(text); return p.isEmpty ? all : all.filter { plain($0.name).contains(p) } }
    /// Strecke aus der Datei, Zahlen von komoot. Was dort fehlt, ergänzt die Berechnung.
    static func stage(_ data: Data, _ card: Card, number: Int) throws -> Stage {
        var stage = try GPX.read(data, file: card.name.isEmpty ? "Tour \(card.id)" : card.name), facts = card.facts
        if facts.meters <= 0 { facts.meters = stage.measured.meters }
        facts.up = facts.up ?? stage.measured.up; facts.down = facts.down ?? stage.measured.down; facts.seconds = facts.seconds ?? stage.measured.seconds
        stage.facts = facts; stage.measured = facts; stage.number = number; stage.komoot = card.id
        (stage.start, stage.goal) = ends(card.name)
        return stage
    }
}

/// Bedient die komoot-Seite in einem eigenen Browserfenster.
@MainActor final class KomootLoader: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    enum Phase: Equatable {
        case opening, signIn, choosing
        case loading(done: Int, count: Int, name: String)
        case finished(String)
        case failed(String)
    }
    @Published private(set) var phase = Phase.opening
    @Published private(set) var collections = [Komoot.Collection]()
    @Published private(set) var source = Komoot.Source.collections
    /// Einzelne Touren je Liste. Einmal ganz gelesene Listen bleiben, solange das Fenster offen ist.
    @Published private(set) var trips = [Komoot.Source: [Komoot.Trip]]()
    private var whole = Set<Komoot.Source>()
    var signedIn: Bool { user != nil }
    /// Name der Tour, in die einzelne Touren kommen; nil heißt, es wird eine neue angelegt.
    var place: String? { target.flatMap { shelf[$0]?.name } }
    /// Wie viele Einträge die Liste laut komoot hat.
    @Published private(set) var total: Int?
    /// Karten, die komoot in derselben Liste zeigt und mitzählt, die aber keine eigenen Collections sind, zum Beispiel Guides von komoot.
    @Published private(set) var others = 0
    /// Ob die Liste der Collections noch wächst.
    @Published private(set) var listing = false
    /// Zusätzliches Fenster, das eine Anmeldung über Apple oder Google öffnet.
    @Published private(set) var popup: WKWebView?
    /// Die Tour, in der die Etappen gelandet sind.
    @Published private(set) var tour: UUID?
    let web: WKWebView
    private let shelf: TourShelf, target: UUID?, base: URL, pause: Double, patience: Double, store: WKWebsiteDataStore
    private var job: Task<Void, Never>?, user: String?
    private var broken: String?
    /// Nur solange die App auf eine Strecke wartet, darf die Seite etwas herunterladen.
    private var expecting = false, arrived: Result<Data, Error>?, files = [ObjectIdentifier: URL](), current: WKDownload?

    /// Eigener, dauerhafter Speicher, damit die Anmeldung bis zum Abmelden erhalten bleibt.
    static var account: WKWebsiteDataStore { WKWebsiteDataStore(forIdentifier: UUID(uuidString: "5B0B7C2E-6C0D-4E0B-9C53-1B7D0C7A4A11")!) }

    init(shelf: TourShelf, into target: UUID? = nil, base: URL = URL(string: "https://www.komoot.com")!, store: WKWebsiteDataStore? = nil, pause: Double = 2.5, patience: Double = 20) {
        self.shelf = shelf; self.target = target; self.base = base; self.pause = pause; self.patience = patience; self.store = store ?? Self.account
        let setup = WKWebViewConfiguration(); setup.websiteDataStore = self.store
        // Sonst hält macOS die Seite an, sobald ein anderes Fenster davor liegt.
        setup.preferences.inactiveSchedulingPolicy = .none
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: setup)
        super.init(); web.navigationDelegate = self; web.uiDelegate = self
    }

    // MARK: Ablauf
    private func run(_ work: @escaping () async throws -> Void) {
        job?.cancel()
        job = Task {
            do { try await work() } catch {
                guard !Task.isCancelled else { return }
                listing = false; phase = .failed(error.localizedDescription)
            }
        }
    }
    func start() {
        phase = .opening; collections = []; broken = nil
        run { [self] in
            load("/de-de/")
            let first = try await page("Die komoot-Seite antwortet nicht. Prüfe die Internetverbindung.") { $0.ready }
            if first.user == nil {
                phase = .signIn; load("/de-de/signin")
                // Die Person meldet sich auf der Seite an. Bemerkt wird nur, dass danach das eigene Konto oben auf der Seite steht.
                while user == nil { try await Task.sleep(for: .seconds(1)); user = (try? await look())?.user }
                popup = nil
            } else { user = first.user }
            try await list()
        }
    }
    private func list() async throws {
        guard let user else { return }
        guard source == .collections else { try await listTrips(user); return }
        phase = .choosing; listing = true; collections = []; total = nil; others = 0; load("/de-de/user/\(user)/collections")
        var now = try await page("Unter deinem Profil wurden keine Collections gefunden.") { $0.path.hasSuffix("/collections") && !$0.collections.isEmpty }
        func show(_ p: Komoot.Page) { collections = Komoot.collections(p.collections); total = p.total ?? total; others = p.cards - p.collections.count }
        show(now); try await grow(&now, count: { $0.cards }, goal: { $0.total }, show: show)
        listing = false
    }
    private func listTrips(_ user: String) async throws {
        let source = source
        phase = .choosing; others = 0; listing = !whole.contains(source)
        guard listing else { total = trips[source]?.count; return }
        total = nil; load("/de-de/user/\(user)/\(source.path)")
        var now = try await page("Unter deinem Profil wurden keine \(source == .planned ? "geplanten" : "gefahrenen") Touren gefunden.") { $0.path.hasSuffix("/" + source.path) && $0.ready && (!$0.items.isEmpty || $0.total == 0) }
        // Was beim letzten Mal schon weiter gelesen war, verschwindet nicht wieder.
        func show(_ p: Komoot.Page) { if p.items.count >= trips[source]?.count ?? 0 { trips[source] = Komoot.trips(p.items) }; total = p.total ?? total }
        show(now); try await grow(&now, count: { $0.items.count }, goal: { $0.total }, show: show)
        if let total, trips[source]?.count ?? 0 >= total { whole.insert(source) }
        listing = false
    }
    /// Wechselt zwischen Collections, geplanten und gefahrenen Touren.
    func show(_ new: Komoot.Source) {
        guard new != source || phase != .choosing else { return }
        source = new; broken = nil; run { [self] in try await list() }
    }
    /// komoot lädt lange Listen beim Rollen nach. Rollt weiter, bis nichts mehr dazukommt.
    private func grow(_ page: inout Komoot.Page, count: (Komoot.Page) -> Int, goal: (Komoot.Page) -> Int?, show: (Komoot.Page) -> Void = { _ in }) async throws {
        var still = 0
        while still < (goal(page) == nil ? 5 : 12), count(page) < goal(page) ?? .max, count(page) < 2000 {
            _ = try? await web.callAsyncJavaScript(Komoot.scroll, contentWorld: .defaultClient)
            try await Task.sleep(for: .seconds(min(0.8, pause)))
            let next = try await look()
            if count(next) > count(page) { page = next; still = 0; show(next) } else { still += 1 }
        }
    }
    func choose(_ collection: Komoot.Collection) {
        listing = false; phase = .loading(done: 0, count: 0, name: collection.name)
        run { [self] in try await fetch(collection) }
    }
    /// Lädt einzelne Touren, in der Reihenfolge, in der sie entstanden sind.
    func choose(_ chosen: [Komoot.Trip]) {
        guard !chosen.isEmpty else { return }
        let planned = source == .planned
        listing = false; phase = .loading(done: 0, count: 0, name: "")
        run { [self] in
            let cards = Komoot.cards(chosen), old = target.flatMap { shelf[$0] }, taken = Set(old?.stages.map(\.number) ?? []), last = taken.max() ?? 0
            tour = old?.id
            var numbers = Komoot.numbers(cards)
            let named = Komoot.numbered(cards) && taken.isDisjoint(with: numbers.values)
            if !named { numbers = Dictionary(cards.map { ($0.id, last + $0.position) }, uniquingKeysWith: { a, _ in a }) }
            // Bei geplanten Touren steht in der Datei nur, wann sie gespeichert wurden, nicht der Tag der Fahrt.
            try await bring(cards, numbers, dates: !named && !planned && old?.followsDates ?? true, dateless: planned, name: Komoot.common(cards.map(\.name)), collection: nil)
        }
    }
    private func fetch(_ collection: Komoot.Collection) async throws {
        load("/de-de/collection/\(collection.id)")
        var now = try await page("In „\(collection.name)“ hat die App keine Etappen gefunden. Vielleicht ist die Collection leer, oder komoot hat die Seite geändert.") { $0.path.contains("/collection/\(collection.id)") && $0.ready && !$0.tours.isEmpty }
        try await grow(&now, count: { $0.tours.count }, goal: { _ in nil })
        let cards = Komoot.cards(now.tours), numbers = Komoot.numbers(cards)
        // Wurde die Collection schon einmal geladen, kommen nur fehlende Etappen dazu. Eigene Korrekturen bleiben.
        tour = shelf.tours.first { $0.komoot == collection.id }?.id
        try await bring(cards, numbers, dates: !Komoot.numbered(cards) && (tour.flatMap { shelf[$0] }?.followsDates ?? true), dateless: false, name: collection.name, collection: collection.id)
    }
    /// Holt die Strecken und legt sie in die Tour. `dates` ordnet nach Datum, `dateless` lässt das Datum weg.
    private func bring(_ cards: [Komoot.Card], _ numbers: [String: Int], dates: Bool, dateless: Bool, name: String, collection: String?) async throws {
        let known = Set(tour.flatMap { shelf[$0] }?.stages.compactMap(\.komoot) ?? []), open = cards.filter { !known.contains($0.id) }
        // Auch wenn das Laden abbricht, stehen die schon geladenen Etappen richtig.
        func arrange() { if dates, let tour { shelf.change(tour) { $0.orderByDate() } } }
        defer { arrange() }
        var missing = [String](), row = 0, fresh = 0
        for (i, card) in open.enumerated() {
            phase = .loading(done: i, count: open.count, name: card.name)
            if i > 0 { try await Task.sleep(for: .seconds(pause)) }
            do {
                var stage = try await track(card, number: numbers[card.id] ?? card.position)
                if dateless { stage.date = nil }
                try keep(stage, name, collection); fresh += 1; row = 0
            } catch let e as Missing {
                missing.append(card.name.isEmpty ? "Etappe \(card.position)" : card.name); row += 1
                // Klappt es mehrmals hintereinander nicht, liegt es nicht an der einzelnen Etappe.
                if row == 3 || missing.count == open.count { throw ReviewError(e.reason + (fresh > 0 ? "\n\n\(fresh == 1 ? "Eine Etappe ist" : "\(fresh) Etappen sind") schon in der Tour." : "")) }
            }
        }
        arrange()
        if let tour { await shelf.findNames(tour) }
        try Task.checkCancellation()
        let old = cards.count - open.count
        var text = fresh == 0 && missing.isEmpty ? "Alle \(cards.count) Etappen waren schon da." : fresh == 1 ? "1 Etappe ist jetzt in der Tour." : "\(fresh) Etappen sind jetzt in der Tour."
        if old > 0, fresh > 0 { text += old == 1 ? " 1 war schon da." : " \(old) waren schon da." }
        if !missing.isEmpty { text += "\n\nOhne Strecke geblieben: " + missing.joined(separator: ", ") + ". " + (collection == nil ? "Wähle sie später noch einmal aus." : "Lade die Collection später noch einmal, dann versucht die App nur diese.") }
        phase = .finished(text)
    }
    private func keep(_ stage: Stage, _ name: String, _ collection: String?) throws {
        if tour == nil {
            if let target, let empty = shelf[target], empty.stages.isEmpty { tour = target } else { tour = shelf.create(name) }
            if let tour, let collection { shelf.change(tour) { $0.komoot = collection } }
        }
        if let tour { shelf.change(tour) { $0.stages.append(stage); $0.sort() } }
        guard shelf.stage(stage.id) != nil else { throw ReviewError(shelf.error ?? "Die Etappe konnte nicht gespeichert werden.") }
    }
    /// Eine Etappe, deren Strecke komoot nicht geliefert hat.
    private struct Missing: Error { let reason: String }
    private func track(_ card: Komoot.Card, number: Int) async throws -> Stage {
        load("/de-de/tour/\(card.id)")
        let reason = "komoot hat keine Strecke geliefert. Mögliche Gründe: Die Region ist bei komoot nicht freigeschaltet, die Anmeldung ist abgelaufen, oder komoot hat die Seite geändert. Rechts siehst du, was komoot gerade zeigt."
        do { _ = try await page(reason) { $0.path.hasSuffix("/tour/\(card.id)") && $0.ready && $0.download } } catch let e as ReviewError { if broken != nil { throw e }; throw Missing(reason: reason) }
        arrived = nil; expecting = true
        defer { expecting = false; current?.cancel { _ in }; current = nil }
        // Direkt nach dem Laden reagiert der Knopf manchmal noch nicht, deshalb ein zweiter Versuch.
        for _ in 0..<2 {
            try await Task.sleep(for: .seconds(min(1.5, pause)))
            _ = try? await web.callAsyncJavaScript(Komoot.press, contentWorld: .defaultClient)
            let end = Date().addingTimeInterval(patience)
            // Läuft der Download schon, wird nicht noch einmal gedrückt.
            while arrived == nil, Date() < end || (current != nil && Date() < end.addingTimeInterval(60)) { try await Task.sleep(for: .seconds(0.2)) }
            if arrived != nil { break }
        }
        guard case .success(let data)? = arrived else { throw Missing(reason: reason) }
        do { return try await Task.detached(priority: .userInitiated) { try Komoot.stage(data, card, number: number) }.value } catch { throw Missing(reason: error.localizedDescription) }
    }
    /// Bricht ab. Fertige Etappen bleiben erhalten.
    func stop() { job?.cancel(); job = nil; web.stopLoading(); expecting = false; popup = nil }
    /// Zurück zur Auswahl, ohne neue Anmeldung.
    func again() { if user == nil { start() } else { broken = nil; run { [self] in try await list() } } }
    func signOut() {
        stop(); user = nil; collections = []; trips = [:]; whole = []; source = .collections; phase = .opening
        Task { await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast); start() }
    }

    // MARK: Seite
    private func load(_ path: String) { broken = nil; web.load(URLRequest(url: URL(string: path, relativeTo: base)!.absoluteURL)) }
    private func look() async throws -> Komoot.Page {
        // Seiten von Apple oder Google beim Anmelden gehen die App nichts an.
        guard web.url?.host == base.host else { throw ReviewError("Gerade ist keine komoot-Seite geöffnet.") }
        guard let text = try await web.callAsyncJavaScript(Komoot.read, contentWorld: .defaultClient) as? String else { throw ReviewError("Die komoot-Seite ist nicht lesbar.") }
        return try JSONDecoder().decode(Komoot.Page.self, from: Data(text.utf8))
    }
    /// Wartet, bis die Seite zeigt, was gebraucht wird.
    private func page(_ problem: String, _ good: (Komoot.Page) -> Bool) async throws -> Komoot.Page {
        let end = Date().addingTimeInterval(patience)
        while Date() < end {
            try await Task.sleep(for: .seconds(0.3))
            if let broken { throw ReviewError(broken) }
            // Eine vorherige Seite zählt nicht, solange die neue noch lädt.
            if let now = try? await look(), good(now) { return now }
        }
        try Task.checkCancellation(); throw ReviewError(problem)
    }
    private func failed(_ error: Error) {
        let e = error as NSError
        // Abgebrochen, weil schon die nächste Seite lädt oder ein Download daraus wurde.
        guard !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled), !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }
        broken = "Die komoot-Seite konnte nicht geladen werden. Prüfe die Internetverbindung.\n\n" + e.localizedDescription
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if webView === web { failed(error) } }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if webView === web { failed(error) } }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { if webView === web { broken = "Die komoot-Seite wurde unerwartet beendet. Versuche es noch einmal." } }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload { return expecting ? .download : .cancel }
        guard let scheme = action.request.url?.scheme?.lowercased(), ["https", "http", "about", "blob", "data"].contains(scheme) else { return .cancel }
        // In Fenstern innerhalb einer App übergibt komoots Knopf die Datei nicht als Download, sondern als Adresse, in der sie schon steckt.
        if scheme == "data", action.targetFrame?.isMainFrame != false, let url = action.request.url {
            if expecting, arrived == nil, let data = Komoot.file(url) { arrived = .success(data) }
            return .cancel
        }
        // Beim Anmelden führt komoot auch zu Apple oder Google. Danach bleibt die App auf komoot.
        if phase != .signIn, action.targetFrame?.isMainFrame == true, let host = action.request.url?.host, host != base.host { return .cancel }
        return .allow
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let attached = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        if attached || !response.canShowMIMEType { return expecting ? .download : .cancel }
        return .allow
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { take(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { take(download) }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if phase == .signIn {
            let extra = WKWebView(frame: web.frame, configuration: configuration)
            extra.navigationDelegate = self; extra.uiDelegate = self; popup = extra; return extra
        }
        // Manche Downloads öffnen erst ein neues Fenster.
        if expecting, action.request.url?.host == base.host { web.startDownload(using: action.request) { [weak self] in self?.take($0) } }
        return nil
    }
    func webViewDidClose(_ webView: WKWebView) { if webView === popup { popup = nil } }

    // MARK: Download
    private func take(_ download: WKDownload) {
        guard expecting, current == nil else { download.cancel { _ in }; return }
        current = download; download.delegate = self
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard download === current else { return nil }
        // Die Datei liegt nur kurz im Zwischenspeicher, unter eigenem Namen.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("komoot-\(UUID().uuidString).gpx")
        files[ObjectIdentifier(download)] = url; return url
    }
    private func close(_ download: WKDownload) -> URL? { if download === current { current = nil }; return files.removeValue(forKey: ObjectIdentifier(download)) }
    func downloadDidFinish(_ download: WKDownload) {
        let mine = download === current
        guard let url = close(download) else { return }
        if mine, expecting { arrived = Result { try Data(contentsOf: url) } }
        try? FileManager.default.removeItem(at: url)
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let mine = download === current
        if let url = close(download) { try? FileManager.default.removeItem(at: url) }
        if mine, expecting { arrived = .failure(error) }
    }
}

// MARK: Fenster

private struct WebBox: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

/// Links, was die App tut, rechts die echte komoot-Seite.
struct KomootPanel: View {
    @StateObject var loader: KomootLoader
    let open: (UUID) -> Void, close: () -> Void
    @State private var search = ""
    @State private var picked: String?
    /// Angekreuzte Touren. Sie bleiben beim Filtern erhalten.
    @State private var marked = Set<String>()
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Label("Aus komoot laden", systemImage: "map").font(.title2.bold())
                VStack(alignment: .leading, spacing: 12) { steps }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                HStack {
                    if signedIn { Button("Abmelden") { loader.signOut() }.help("Meldet dich in diesem Fenster bei komoot ab und löscht die gespeicherte Anmeldung aus der App.") }
                    Spacer()
                    if case .finished = loader.phase {
                        Button("Karten ansehen") { if let id = loader.tour { open(id) } else { close() } }.keyboardShortcut(.defaultAction)
                    } else { Button("Abbrechen") { finish() }.keyboardShortcut(.cancelAction) }
                }
            }.padding(20).frame(width: 350)
            Divider()
            if let popup = loader.popup { WebBox(web: popup).id(ObjectIdentifier(popup)) } else { WebBox(web: loader.web) }
        }
        .frame(minWidth: 900, idealWidth: 1060, minHeight: 560, idealHeight: 700)
        .onAppear { loader.start() }.onDisappear { loader.stop() }
    }
    private var signedIn: Bool { switch loader.phase { case .choosing, .finished: return true; case .failed: return loader.signedIn; default: return false } }
    /// Schon geladene Etappen bleiben, deshalb nach dem Abbrechen gleich zeigen.
    private func finish() { loader.stop(); if let id = loader.tour { open(id) } else { close() } }

    @ViewBuilder private var steps: some View {
        switch loader.phase {
        case .opening: wait("komoot wird geöffnet …")
        case .signIn:
            Text("Melde dich rechts bei komoot an.").font(.headline)
            Text("Danach geht es von selbst weiter. Dein Passwort gibst du nur auf der Seite von komoot ein, die App liest und speichert es nicht.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Du bleibst angemeldet, bis du hier auf „Abmelden“ klickst. Die Anmeldung mit Google kann in diesem Fenster gesperrt sein. Nimm dann deine E-Mail-Adresse.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .choosing:
            Text("Was möchtest du laden?").font(.headline)
            Picker("Liste", selection: Binding(get: { loader.source }, set: { search = ""; marked = []; loader.show($0) })) { ForEach(Komoot.Source.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            if loader.source == .collections { chooser } else { tripChooser }
        case .loading(let done, let count, let name):
            Text(count == 0 ? "Etappen werden gesucht …" : "Etappe \(done + 1) von \(count)").font(.headline)
            if count > 0 { ProgressView(value: Double(done), total: Double(count)) } else { ProgressView().controlSize(.small) }
            Text(name).foregroundStyle(.secondary)
            Text("Die App lädt eine Etappe nach der anderen und macht dazwischen kurze Pausen. Lass das Fenster so lange offen.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .finished(let text):
            Label("Fertig", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
            ScrollView { Text(text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
        case .failed(let text):
            Label("Das hat nicht geklappt", systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.orange)
            ScrollView { Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                Button("Noch einmal versuchen") { loader.again() }
                if loader.signedIn, loader.source != .collections { Button("Zu den Collections") { marked = []; loader.show(.collections) } }
            }
        }
    }
    private func wait(_ text: String) -> some View { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).foregroundStyle(.secondary) } }
    @ViewBuilder private var tripChooser: some View {
        let all = loader.trips[loader.source] ?? [], found = Komoot.matches(all, search), chosen = all.filter { marked.contains($0.id) }
        TextField("Nach Name oder Datum filtern", text: $search).textFieldStyle(.roundedBorder)
        List(found) { t in
            Button { if marked.remove(t.id) == nil { marked.insert(t.id) } } label: {
                HStack(spacing: 10) {
                    Image(systemName: marked.contains(t.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(marked.contains(t.id) ? Color.accentColor : .secondary)
                    thumb(t.image)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.name).lineLimit(2)
                        Text([t.date, t.facts.meters > 0 ? t.facts.km : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, 2).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(marked.contains(t.id) ? .isSelected : [])
        }.listStyle(.bordered)
            .overlay { if found.isEmpty, !loader.listing { Text(all.isEmpty ? "Hier sind noch keine Touren." : "Keine Tour passt dazu.").foregroundStyle(.secondary) } }
        if loader.listing { wait(all.isEmpty ? "Deine Touren werden gelesen …" : "\(all.count)" + (loader.total.map { " von \($0)" } ?? "") + " gelesen. Du kannst schon auswählen.") }
        else if let total = loader.total, all.count < total {
            Label("komoot nennt \(total) Touren, gefunden wurden \(all.count).", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Button("Liste neu lesen") { loader.again() }
        }
        Text(loader.place.map { "Die Touren kommen als Etappen in „\($0)“." } ?? "Die Touren kommen als Etappen in eine neue Tour.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button(chosen.isEmpty ? "Laden" : chosen.count == 1 ? "1 Tour laden" : "\(chosen.count) Touren laden") { loader.choose(chosen) }.keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            if !search.isEmpty, found.count > 1, found.count <= 50, !found.allSatisfy({ marked.contains($0.id) }) { Button("Alle \(found.count) ankreuzen") { marked.formUnion(found.map(\.id)) } }
            else if !chosen.isEmpty { Button("Auswahl aufheben") { marked = [] } }
        }
    }
    private func thumb(_ url: URL?) -> some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Image(systemName: "map").foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary) }
            .frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
    }
    @ViewBuilder private var chooser: some View {
        let all = loader.collections, found = Komoot.matches(all, search)
        // Bleibt nach dem Filtern nur eine übrig, muss man sie nicht extra anklicken.
        let chosen = found.first { $0.id == picked } ?? (!search.isEmpty && found.count == 1 ? found[0] : nil)
        TextField("Liste filtern", text: $search).textFieldStyle(.roundedBorder)
        List(found, selection: Binding(get: { chosen?.id }, set: { picked = $0 })) { c in
            HStack(spacing: 10) {
                thumb(c.image)
                Text(c.name).lineLimit(2)
            }.padding(.vertical, 2)
        }.listStyle(.bordered)
            .contextMenu(forSelectionType: String.self, menu: { _ in }, primaryAction: { ids in if let c = found.first(where: { ids.contains($0.id) }) { loader.choose(c) } })
            .overlay { if found.isEmpty, !all.isEmpty { Text("Keine Collection passt dazu.").foregroundStyle(.secondary) } }
        if loader.listing { wait(all.isEmpty ? "Deine Collections werden gelesen …" : "\(all.count)" + (loader.total.map { " von \($0)" } ?? "") + " gelesen …") }
        else if let total = loader.total, all.count + loader.others < total {
            Label("komoot nennt \(total) Collections, gefunden wurden \(all.count + loader.others).", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Button("Liste neu lesen") { loader.again() }
        } else { Text(all.count == 1 ? "1 Collection" : "\(all.count) Collections" + (loader.others > 0 ? ", dazu \(loader.others) von komoot selbst (Guides), die keine Etappen von dir enthalten" : "")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        Button("Laden") { if let chosen { loader.choose(chosen) } }.keyboardShortcut(.defaultAction).disabled(chosen == nil)
    }
}
