import SwiftUI

// Aufnahmedatum unter den Fotos im Buch. Neben dem Ort steht immer nur eins: das Datum oder ein eigener Text.

extension BookLayout {
    /// Ob dieses Foto sein Aufnahmedatum zeigen soll. Ein eigener Text geht vor.
    func dates(_ file: String) -> Bool { notes?[file]?.on != true && (days?[file] ?? dated ?? false) }
    var datesAny: Bool { dated == true || days?.values.contains(true) == true }
    /// Ob gleiche Orte und Tage auf dieser Seite bei jedem Foto stehen.
    func repeats(_ sheet: BookSheet) -> Bool { sheet.repeats ?? repeats ?? false }
    /// „12. Juli“, geschrieben wie auf den Karten.
    static func day(_ date: Date?) -> String? { StageMap.span(date, nil) }
    /// Ob alle Fotos der Seite vom selben Tag sind.
    static func oneDay(_ sheet: BookSheet, _ date: (String) -> Date?) -> Bool {
        let days = sheet.photos.compactMap { $0 }.map { day(date($0.file)) }
        return days.count > 1 && days[0] != nil && Set(days).count == 1
    }
    /// Was neben dem Ort steht, für jedes Feld: ein eigener Text oder das Datum.
    /// Sind alle Fotos vom selben Tag, steht er nur einmal da, beim untersten rechten der Fotos mit Datum.
    func lefts(_ sheet: BookSheet, _ frames: [CGRect], date: (String) -> Date?) -> [Int: String] {
        if sheet.span?.right == false { return [:] }
        var result = [Int: String](), days = [Int: String]()
        for (i, photo) in sheet.photos.enumerated() {
            guard let file = photo?.file, i < frames.count else { continue }
            if let text = note(file) { result[i] = text } else if dates(file), let day = Self.day(date(file)) { days[i] = day }
        }
        if days.count > 1, !repeats(sheet), Self.oneDay(sheet, date), let last = BookSheet.last(Array(days.keys), frames) { days = days.filter { $0.key == last } }
        return result.merging(days) { text, _ in text }
    }
}

extension BookDesign {
    /// Was neben dem Ort eines Fotos steht.
    enum Side: Hashable { case none, date, text }

    /// Die Seite eines Fotos. Steht es auf mehreren, zählt die gewählte.
    func home(_ file: String) -> BookSheet? {
        func holds(_ sheet: BookSheet) -> Bool { sheet.photos.contains { $0?.file == file } }
        let found = current.flatMap { holds($0) ? $0 : nil } ?? book.pages.first(where: holds)
        // Die Beschriftung eines Fotos über zwei Seiten steht auf der rechten.
        guard let span = found?.span, !span.right else { return found }
        return book.pages.first { $0.id == span.other } ?? found
    }
    private func files(_ sheet: BookSheet) -> [String] { sheet.photos.compactMap { $0?.file } }
    /// Liest die Aufnahmedaten einer Seite, sobald dort ein Datum stehen soll.
    func wantDates(_ sheet: BookSheet) async { if files(sheet).contains(where: book.dates) { await learnDates(files(sheet)) } }
    /// Ändert sich, wenn die Daten einer Seite neu gelesen werden müssen.
    func datesKey(_ sheet: BookSheet) -> String { "\(files(sheet).contains(where: book.dates))|\(renewed)|" + files(sheet).joined(separator: "|") }
    func date(_ file: String) -> Date? { taken[file] }
    func knowsDate(_ file: String) -> Bool { asked.contains(file) }
    /// Fehlt noch ein Datum der Seite, wartet sie, damit nichts mehrmals springt.
    func lefts(_ sheet: BookSheet, _ frames: [CGRect]) -> [Int: String] {
        let ready = files(sheet).allSatisfy(knowsDate)
        return book.lefts(sheet, frames) { ready ? taken[$0] : nil }
    }
    /// Fotos mit Datum, die sich eines teilen. Leer, wenn jedes für sich steht.
    private func sharingDay(_ file: String) -> [String] {
        guard let sheet = home(file), !book.repeats(sheet), BookLayout.oneDay(sheet, date) else { return [] }
        return files(sheet)
    }
    func showsDate(_ file: String) -> Bool {
        guard book.dates(file) else { return false }
        guard let sheet = home(file), !sharingDay(file).isEmpty else { return true }
        let shown = lefts(sheet, frames(sheet)); return shown.keys.contains { sheet.photos[$0]?.file == file }
    }
    /// Das Datum steht auf dieser Seite nur einmal.
    func oneDate(_ file: String) -> Bool { sharingDay(file).contains(where: book.dates) }
    func side(_ file: String) -> Side { book.notes?[file]?.on == true ? .text : showsDate(file) ? .date : .none }
    func setSide(_ file: String, _ side: Side) {
        let old = self.side(file), all = sharingDay(file)
        guard side != old else { return }
        change { b in
            var note = b.notes?[file] ?? BookNote(); note.on = side == .text
            var notes = b.notes ?? [:]; notes[file] = note == BookNote() ? nil : note; b.notes = notes.isEmpty ? nil : notes
            guard side != .text else { return }
            var days = b.days ?? [:]
            func set(_ f: String, _ on: Bool) { days[f] = on == (b.dated ?? false) ? nil : on }
            // Ein gemeinsames Datum wandert zu dem Foto, bei dem du es wählst. Ausgeschaltet verschwindet es von der Seite, sonst rückte es nur weiter.
            if side == .date || old == .date { for f in all { set(f, false) } }
            set(file, side == .date)
            b.days = days.isEmpty ? nil : days
        }
    }
    /// Alle Daten ein oder aus. Einzelne Einstellungen gelten danach nicht mehr, eigene Texte bleiben stehen.
    func setDates(_ on: Bool) {
        change { b in
            b.dated = on ? true : nil; b.days = nil
            // Wo noch nichts geschrieben ist, soll das Datum stehen.
            if on { for (file, note) in b.notes ?? [:] where note.on && b.note(file) == nil { b.notes?[file] = nil } }
            if b.notes?.isEmpty == true { b.notes = nil }
        }
    }

    // MARK: Bei jedem Foto wiederholen
    private func onePlace(_ sheet: BookSheet) -> Bool {
        let all = files(sheet).map { PlaceNames.shared.places[url($0)] }
        return all.count > 1 && all[0] != nil && Set(all).count == 1
    }
    /// Ob es auf der Seite dieses Fotos etwas zu wiederholen gibt.
    func canRepeat(_ file: String) -> Bool {
        guard let sheet = home(file) else { return false }
        return onePlace(sheet) && files(sheet).contains(where: book.labels) || BookLayout.oneDay(sheet, date) && files(sheet).contains(where: book.dates)
    }
    func repeats(_ file: String) -> Bool { home(file).map(book.repeats) ?? false }
    /// Nur für die Seite dieses Fotos.
    func setRepeats(_ file: String, _ on: Bool) {
        guard let sheet = home(file) else { return }
        change { b in
            if let i = b.pages.firstIndex(where: { $0.id == sheet.id }) { b.pages[i].repeats = on == (b.repeats ?? false) ? nil : on }
            if on { spread(&b, sheet) }
        }
    }
    /// Für alle Seiten. Einzelne Einstellungen der Seiten gelten danach nicht mehr.
    func setRepeats(_ on: Bool) {
        change { b in
            b.repeats = on ? true : nil
            for i in b.pages.indices { b.pages[i].repeats = nil }
            if on { for sheet in b.pages { spread(&b, sheet, places: b.captions, days: b.dated == true) } }
        }
    }
    /// Hast du einen gemeinsamen Ort oder Tag vorher zu einem bestimmten Foto geholt, ist er bei den anderen aus. Zum Wiederholen kommt er dort zurück.
    private func spread(_ b: inout BookLayout, _ sheet: BookSheet, places: Bool = true, days: Bool = true) {
        let all = files(sheet)
        if places, onePlace(sheet), all.filter(b.labels).count == 1 {
            var own = b.own ?? [:]; for f in all { own[f] = b.captions ? nil : true }; b.own = own.isEmpty ? nil : own
        }
        if days, BookLayout.oneDay(sheet, date), all.filter(b.dates).count == 1 {
            var own = b.days ?? [:]; for f in all where b.notes?[f]?.on != true { own[f] = b.dated == true ? nil : true }; b.days = own.isEmpty ? nil : own
        }
    }
}

/// Neben dem Ort steht nur eins davon: nichts, das Datum oder ein eigener Text.
struct SideField: View {
    @ObservedObject var design: BookDesign
    let file: String
    @State private var focused = false
    var body: some View {
        let note = design.book.notes?[file] ?? BookNote(), side = design.side(file), blank = note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 6) {
            Text("Datum oder eigener Text")
            Picker("Datum oder eigener Text", selection: Binding(get: { side }, set: { choose($0) })) {
                Text("Nichts").tag(BookDesign.Side.none); Text("Datum").tag(BookDesign.Side.date); Text("Text").tag(BookDesign.Side.text)
            }.pickerStyle(.segmented).labelsHidden().help("Steht bei dem Foto auch der Ort, kommt es nach links, sonst nach rechts.")
            if side == .text {
                WritingField(text: Binding(get: { note.text }, set: { write($0) }), focused: { focused = $0; if !$0 { design.left(.note) } }, escape: design.leaveField, name: "Bildunterschrift", tabs: true, eager: design.field == .note, caret: design.caret).frame(height: 44).padding(2)
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? Color.accentColor : .gray.opacity(0.4), lineWidth: focused ? 2 : 1).allowsHitTesting(false) }
                    .overlay(alignment: .topLeading) { if note.text.isEmpty { Text("Eigener Text").foregroundStyle(.secondary).padding(.leading, 11).padding(.top, 6).allowsHitTesting(false) } }
                if design.cutsNote(file) { PanelNote("Der Text ist zu lang für eine Zeile unter dem Foto und wird am Ende gekürzt.", warn: true) }
                CaptionIdeasView(file: design.url(file), text: note.text) { idea in design.leaveField(); design.setNote(file) { $0.text = idea } }.id(file)
            } else {
                if design.book.dates(file), design.knowsDate(file), design.date(file) == nil { PanelNote("Zu diesem Foto ist kein Aufnahmedatum bekannt. Mit „Ort und Datum festlegen …“ trägst du es ein.") }
                else if design.oneDate(file) { PanelNote("Alle Fotos dieser Seite sind vom selben Tag. Das Datum steht deshalb nur einmal da, " + (side == .date ? "bei diesem Foto." : "bei einem anderen Foto. Wählst du es hier, wandert es zu diesem.")) }
                if !blank { PanelNote("Dein eigener Text bleibt gespeichert.") }
            }
        }
    }
    private func choose(_ side: BookDesign.Side) {
        if side != .text { design.left(.note) }
        design.setSide(file, side)
        // Gleich losschreiben können.
        if side == .text, let page = design.page { design.open(.note, page: page, slot: design.slot) }
    }
    /// Der Text hat nur eine Zeile. Die Eingabetaste beendet deshalb das Schreiben.
    private func write(_ new: String) {
        let done = new.hasSuffix("\n"), text = (done ? String(new.dropLast()) : new).replacingOccurrences(of: "\n", with: " ")
        design.setNote(file, "words") { $0.text = text }
        if done { design.leaveField() }
    }
}
