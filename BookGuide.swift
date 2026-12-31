import SwiftUI

// Begleitung für alle, die ihr erstes Buch machen: Schritte, kurze Anleitung und der Abschluss nach dem Export.

/// Symbol, Titel und ein Satz dazu. Auf der Startseite, in der Anleitung und nach dem Export gleich.
struct GuideStep: View {
    let icon: String, title: String, text: String
    var stacked = false
    var body: some View {
        let sign = Image(systemName: icon).font(.title2).foregroundStyle(Color.accentColor).frame(width: 34, height: 28).accessibilityHidden(true)
        let words = VStack(alignment: stacked ? .center : .leading, spacing: 3) {
            Text(title).font(.headline)
            Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(stacked ? .center : .leading).fixedSize(horizontal: false, vertical: true)
        }
        Group { if stacked { VStack(spacing: 8) { sign; words } } else { HStack(alignment: .top, spacing: 12) { sign; words; Spacer(minLength: 0) } } }.accessibilityElement(children: .combine)
    }
}

/// Die wichtigsten Handgriffe. Erscheint einmal beim ersten Fotobuch, später über das Menü „Hilfe“.
struct BookTips: View {
    static let seenKey = "bookTipsSeen"
    static let tips = [("arrow.left.arrow.right", "Fotos tauschen", "Zieh ein Foto auf ein anderes."),
                       ("crop", "Ausschnitt wählen", "Klicke doppelt auf ein Foto. Dann zoomst und verschiebst du es in seinem Feld."),
                       ("rectangle.split.2x1", "Seite anders aufteilen", "Klicke auf den Rand einer Seite. Rechts siehst du deine Fotos in jedem Layout."),
                       ("textformat", "Texte schreiben", "Auf dem Cover klickst du den Titel an. Weitere Texte fügst du rechts unter „Text“ hinzu."),
                       ("book", "Durchblättern", "Das Buch-Symbol oben oder die Leertaste zeigt dein Buch, wie es gedruckt aussieht.")]
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("So gestaltest du dein Fotobuch").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ForEach(Self.tips, id: \.1) { GuideStep(icon: $0.0, title: $0.1, text: $0.2) }
            Divider()
            Text("Probier ruhig alles aus: Mit ⌘Z nimmst du Änderungen zurück, und gespeichert wird von selbst. Diese Übersicht findest du im Menü „Hilfe“ wieder.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Los geht’s", action: close).keyboardShortcut(.defaultAction).controlSize(.large) }
        }.padding(24).frame(width: 440)
    }
}

/// Ein ganzes Buch ist exportiert.
struct FinishedBook: Identifiable {
    let id = UUID()
    let name: String, folder: URL, pages: Int, format: BookFormat, cover: Bool
    init(_ book: BookLayout, _ format: BookFormat, folder: URL) { name = book.name; self.folder = folder; pages = book.pages.count; self.format = format; cover = book.cover != nil }
    var picture: URL { folder.appendingPathComponent(cover ? "Cover.jpg" : "Seite 001.jpg") }
    /// Ob sich die Seitenzahl so bestellen lässt.
    var printable: Bool { format.allowed(pages) == pages }
    var steps: [(icon: String, title: String, text: String)] {
        let kind = format.name.replacingOccurrences(of: " · myposter", with: "")
        var all = [(icon: "book.closed", title: "Buch bei myposter anlegen", text: printable ? "Wähle „\(kind)“ mit \(pages) Seiten." : "Wähle „\(kind)“. Dein Buch hat \(pages) Seiten, das Format gibt es mit \(format.pages.lowerBound) bis \(format.pages.upperBound)\(format.step == 2 ? " in Zweierschritten" : ""). Passe die Anzahl vorher unter dem Buch an."),
                   (icon: "photo.on.rectangle", title: "Seiten einsetzen", text: "Lade die JPG-Dateien hoch und lege jede über die ganze Seite. Die Nummer im Dateinamen ist die Seitenzahl.")]
        if cover { all.append((icon: "book", title: "Cover einsetzen", text: "Lege „Cover.jpg“ über das ganze Cover, von der Rückseite bis zur Vorderseite.")) }
        return all
    }
}

struct FinishedPanel: View {
    let book: FinishedBook
    let show: () -> Void, close: () -> Void
    @State private var image: CGImage?
    var body: some View {
        VStack(spacing: 16) {
            Group { if let image { Image(decorative: image, scale: 1).resizable().scaledToFit().shadow(color: .black.opacity(0.3), radius: 6, y: 3) } else { Color.clear } }.frame(width: 340, height: 150)
            VStack(spacing: 4) {
                Text(book.printable ? "Dein Fotobuch ist fertig!" : "Dein Fotobuch ist exportiert").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("„\(book.name)“, \(book.pages == 1 ? "1 Seite" : "\(book.pages) Seiten")\(book.cover ? " und Cover" : "")").foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 14) { ForEach(book.steps, id: \.title) { GuideStep(icon: $0.icon, title: $0.title, text: $0.text) } }
            HStack { Spacer(); Button("Schließen", action: close).keyboardShortcut(.cancelAction); Button("Ordner öffnen", action: show).keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 440)
        .overlay { if book.printable { Confetti().allowsHitTesting(false).accessibilityHidden(true) } }
        .task { let url = book.picture; image = await Task.detached { preview(url, pixels: 800) }.value }
    }
}

/// Ein kurzer Konfettiregen. Wer Bewegung reduziert hat, sieht ihn nicht.
struct Confetti: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var start = Date()
    @State private var over = false
    static let time = 3.2
    private static let colors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .pink]
    var body: some View {
        if !reducedMotion, !over {
            TimelineView(.animation) { line in
                Canvas { c, size in
                    let t = line.date.timeIntervalSince(start)
                    for i in 0..<70 {
                        // Feste, aber ungleichmäßige Werte je Schnipsel.
                        func pick(_ k: Double) -> Double { let v = sin(Double(i + 1)*k)*43758.5453; return v - v.rounded(.down) }
                        let age = t - pick(12.9898)*0.7
                        guard age > 0 else { continue }
                        let x = pick(78.233)*size.width + sin(age*3 + Double(i))*12, y = -12 + age*(110 + pick(39.425)*130) + age*age*25
                        var piece = c; piece.opacity = max(0, min(1, (Self.time - t)/0.8))
                        piece.translateBy(x: x, y: y); piece.rotate(by: .radians(age*(2 + pick(4.1414)*5)))
                        piece.fill(Path(CGRect(x: -4, y: -2.5, width: 8, height: 5)), with: .color(Self.colors[i % Self.colors.count]))
                    }
                }
            }.task { start = Date(); try? await Task.sleep(for: .seconds(Self.time)); if !Task.isCancelled { over = true } }
        }
    }
}
