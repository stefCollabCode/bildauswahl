import AppKit
import CoreText
import SwiftUI

// Freie Texte auf den Buchseiten. Maße in Millimetern, Ursprung oben links, die Schrift in Punkt.

struct BookText: Codable, Equatable, Identifiable, Sendable {
    enum Align: String, Codable, CaseIterable, Sendable {
        case left, center, right
        var title: String { self == .left ? "Links" : self == .center ? "Zentriert" : "Rechts" }
        var icon: String { self == .left ? "text.alignleft" : self == .center ? "text.aligncenter" : "text.alignright" }
    }
    /// Was hinter der Schrift liegt, damit sie auf Fotos und Karten lesbar bleibt.
    enum Back: String, Codable, CaseIterable, Sendable {
        case none, shadow, field
        var title: String { self == .none ? "Ohne" : self == .shadow ? "Schatten" : "Feld" }
    }
    static let sizes: [Double] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 40, 48, 60, 72, 96]
    static let inks = Palette.colors
    /// So weit bleiben Texte vom geschnittenen Rand weg.
    static let margin = 4.0, narrow = 15.0

    var id = UUID()
    var text = ""
    var x = 0.0, y = 0.0, width = 110.0
    var points = 14.0
    var face = BookCover.Face.modern
    /// Eine Schriftfamilie dieses Macs. Fehlt sie, gilt `face`.
    var family: String?
    var bold = false, italic = false
    var align = Align.left
    var ink = 0x262626
    var back = Back.none
    /// Der zugewiesene Textstil, `TextStyle.none` für „Ohne Stil“. nil bei Texten aus der Zeit davor.
    var style: UUID?

    var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    var pad: Double { back == .field ? 3 : 0 }
    var light: Bool { Double(ink >> 16 & 255)*0.299 + Double(ink >> 8 & 255)*0.587 + Double(ink & 255)*0.114 > 160 }
    static func color(_ value: Int) -> CGColor { CGColor(srgbRed: Double(value >> 16 & 255)/255, green: Double(value >> 8 & 255)/255, blue: Double(value & 255)/255, alpha: 1) }
    static func safe(_ format: BookFormat) -> CGRect { format.trim.insetBy(dx: margin, dy: margin) }

    var font: NSFont {
        let base = BookCover.font(family, face, points, bold ? .bold : .regular)
        return italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }
    /// Aussehen beim Schreiben auf der Seite, in Punkt.
    var look: [NSAttributedString.Key: Any] {
        var look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: Self.color(ink)) ?? .black, .paragraphStyle: paragraph]
        if back == .shadow { let s = NSShadow(); s.shadowOffset = .zero; s.shadowBlurRadius = points*0.35; s.shadowColor = NSColor(white: light ? 0 : 1, alpha: light ? 0.75 : 0.95); look[.shadow] = s }
        return look
    }
    private var paragraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byWordWrapping; style.lineHeightMultiple = 1.1
        style.alignment = align == .left ? .left : align == .center ? .center : .right
        return style
    }
    private func words(_ hint: String?) -> NSAttributedString {
        let color = NSColor(cgColor: Self.color(ink)) ?? .black
        return NSAttributedString(string: isEmpty ? hint ?? "" : text, attributes: [.font: font, .foregroundColor: isEmpty ? color.withAlphaComponent(0.45) : color, .paragraphStyle: paragraph])
    }
    /// Lage des ganzen Kastens auf der Seite. Er wächst mit dem Text nach unten und bleibt immer innerhalb der Seite.
    func frame(_ format: BookFormat) -> CGRect {
        let safe = Self.safe(format), wide = min(safe.width, max(Self.narrow, width))
        // Ein leerer Text ist eine Zeile hoch, damit er sich anfassen lässt.
        let tall = max(4, Self.height(words("Text"), wide - 2*pad)) + 2*pad
        return CGRect(x: min(safe.maxX - wide, max(safe.minX, x)), y: max(safe.minY, min(safe.maxY - tall, y)), width: wide, height: tall)
    }
    /// Ob der ganze Text auf die Seite passt.
    func fits(_ format: BookFormat) -> Bool { frame(format).height <= Self.safe(format).height + 0.01 }
    private static func height(_ text: NSAttributedString, _ width: Double) -> Double {
        let mm = BookCover.mm
        // Eine Leerzeile am Ende zählt mit, sonst springt der Kasten beim Tippen.
        let text = text.string.hasSuffix("\n") ? { let t = NSMutableAttributedString(attributedString: text); t.append(NSAttributedString(string: " ", attributes: text.attributes(at: text.length - 1, effectiveRange: nil))); return t }() : text
        return (CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(text), CFRange(), nil, CGSize(width: width/mm, height: 100_000), nil).height + 1)*mm
    }
    /// Zeichnet den Text. Bearbeiten, Vorschau und Druck benutzen dieselbe Funktion.
    /// `c` rechnet in Millimetern mit Ursprung unten links, so hoch wie die Seite samt Beschnitt. `hint` steht nur auf dem Bildschirm in leeren Texten.
    /// Mit `hollow` fehlen die Wörter, weil gerade auf der Seite geschrieben wird.
    func draw(_ c: CGContext, _ format: BookFormat, hint: String? = nil, hollow: Bool = false) {
        guard !isEmpty || hint != nil else { return }
        let mm = BookCover.mm, box = frame(format), low = CGRect(x: box.minX, y: format.height - box.maxY, width: box.width, height: box.height)
        c.saveGState(); defer { c.restoreGState() }
        if back == .field {
            c.setFillColor(CGColor(gray: light ? 0.13 : 1, alpha: 0.86))
            c.addPath(CGPath(roundedRect: low, cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)); c.fillPath()
        } else if back == .shadow {
            // Schatten rechnet in Bildpunkten, deshalb mit dem Maßstab der Zeichenfläche.
            let k = abs(c.ctm.a) + abs(c.ctm.b)
            c.setShadow(offset: .zero, blur: max(1, points*mm*0.35)*k, color: CGColor(gray: light ? 0 : 1, alpha: light ? 0.75 : 0.95))
        }
        if hollow, !text.isEmpty { return }
        let inner = low.insetBy(dx: pad, dy: pad)
        c.scaleBy(x: mm, y: mm); c.textMatrix = .identity
        // Etwas Luft nach unten, damit durch Runden keine Zeile wegfällt.
        let area = CGRect(x: inner.minX/mm, y: inner.minY/mm - 2, width: inner.width/mm, height: inner.height/mm + 2)
        CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words(hint)), CFRange(), CGPath(rect: area, transform: nil), nil), c)
    }
    /// Lage nach dem Ziehen. Nahe der Seitenmitte rastet der Kasten ein.
    func moved(_ dx: Double, _ dy: Double, _ format: BookFormat) -> (text: BookText, middle: (x: Bool, y: Bool)) {
        var next = self; let box = frame(format), page = format.trim
        var x = box.minX + dx, y = box.minY + dy, middle = (x: false, y: false)
        if abs(x + box.width/2 - page.midX) < 1.5 { x = page.midX - box.width/2; middle.x = true }
        if abs(y + box.height/2 - page.midY) < 1.5 { y = page.midY - box.height/2; middle.y = true }
        next.x = x; next.y = y
        let fixed = next.frame(format); next.x = fixed.minX; next.y = fixed.minY
        return (next, middle)
    }
    /// Breite nach dem Ziehen am linken oder rechten Rand. Die andere Seite bleibt stehen.
    func widened(_ dx: Double, left: Bool, _ format: BookFormat) -> BookText {
        var next = self; let box = frame(format), safe = Self.safe(format)
        if left {
            let edge = min(box.maxX - Self.narrow, max(safe.minX, box.minX + dx)); next.x = edge; next.width = box.maxX - edge
        } else { next.x = box.minX; next.width = min(safe.maxX, max(box.minX + Self.narrow, box.maxX + dx)) - box.minX }
        next.y = box.minY
        return next
    }
}

/// Eigene Bildunterschrift eines Fotos. Ausgeschaltet bleibt ihr Text erhalten.
struct BookNote: Codable, Equatable, Sendable { var text = "", on = false }

/// Schrift der Ortsnamen und Bildunterschriften, für das ganze Buch gleich.
struct BookLettering: Codable, Equatable, Sendable {
    /// Bis zu dieser Größe passt der Name in den Abstand zwischen zwei Fotos.
    static let sizes: [Double] = [7, 8, 9, 10, 11, 12, 13, 14]
    var face = BookCover.Face.modern
    /// Eine Schriftfamilie dieses Macs. Fehlt sie, gilt `face`.
    var family: String?
    var points = 10.0
    /// Farbe unter den Fotos, nil ist Anthrazit. Im Foto bleibt die Schrift weiß mit Schatten, sonst wäre sie oft nicht zu lesen.
    var ink: Int?
    static let plain = 0x404040
    /// Dieselben Farben wie überall. Ohne Wahl ist die Schrift Anthrazit, auf dunklen Seiten fast weiß.
    static let inks = Palette.colors
    /// Wie weit hohe und tiefe Buchstaben dieser Schrift über und unter die Zeile reichen, in Punkt.
    private static func reach(_ font: NSFont) -> (up: Double, down: Double) {
        let box = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(NSAttributedString(string: "ÅÄgjy", attributes: [.font: font])), .useGlyphPathBounds)
        return (box.maxY, -box.minY)
    }
    /// Platz zwischen Bildunterschrift und Ortsname in Millimetern.
    private static let between = 4.0
    /// Linkes und rechtes Ende der Zeile. Reicht das Foto über die Schnittkante, bleibt die Schrift davor.
    private static func edges(_ slot: CGRect, inside: Bool, _ format: BookFormat) -> (left: Double, right: Double) {
        let trim = format.trim
        if inside { let seen = slot.intersection(trim); return (seen.minX + 5, seen.maxX - 5) }
        return (slot.minX < trim.minX ? trim.minX + 5 : slot.minX, slot.maxX > trim.maxX ? trim.maxX - 5 : slot.maxX)
    }
    private func line(_ text: String, inside: Bool, _ color: NSColor = .black) -> (line: CTLine, style: [NSAttributedString.Key: Any]) {
        let style: [NSAttributedString.Key: Any] = [.font: BookCover.font(family, face, points, inside ? .medium : .regular), .foregroundColor: color]
        return (CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style)), style)
    }
    /// Wie breit beide werden dürfen. Der Ortsname behält seinen Platz, solange er höchstens die halbe Zeile braucht.
    private static func share(_ note: Double, _ place: Double, _ room: Double) -> (note: Double, place: Double) {
        guard note > 0, place > 0 else { return (room, room) }
        let gap = between/BookCover.mm
        if note + gap + place <= room { return (note + 1, place + 1) }
        let right = min(place, max(room/2, room - gap - note)); return (room - gap - right, right + 1)
    }
    /// Ob eine Bildunterschrift ganz in die Zeile passt.
    func fits(_ note: String, beside place: String?, _ slot: CGRect, inside: Bool, _ format: BookFormat) -> Bool {
        func wide(_ t: String) -> Double { t.isEmpty ? 0 : CTLineGetTypographicBounds(line(t, inside: inside).line, nil, nil, nil) }
        let (l, r) = Self.edges(slot, inside: inside, format), n = wide(note); return n <= Self.share(n, wide(place ?? ""), (r - l)/BookCover.mm).note
    }
    /// Das Zeichen einer Bildunterschrift, das `x` Millimeter hinter ihrem Anfang steht.
    func index(_ note: String, at x: Double, inside: Bool) -> Int {
        let line = line(note.trimmingCharacters(in: .whitespacesAndNewlines), inside: inside).line
        return max(0, CTLineGetStringIndexForPosition(line, CGPoint(x: x/BookCover.mm, y: 0))) + BookText.lead(note)
    }
    /// Wo Bildunterschrift und Ortsname auf der Seite stehen, zum Anklicken.
    func areas(_ text: String?, _ slot: CGRect, inside: Bool, _ format: BookFormat, note: String?) -> (note: CGRect?, place: CGRect?) {
        func wide(_ t: String?) -> Double { t.flatMap { $0.isEmpty ? nil : CTLineGetTypographicBounds(line($0, inside: inside).line, nil, nil, nil) } ?? 0 }
        let (left, right) = Self.edges(slot, inside: inside, format), n = wide(note), p = wide(text), parts = Self.share(n, p, (right - left)/BookCover.mm), tall = points*BookCover.mm*1.3
        let top = inside ? BookPrint.corner(slot, format).y - tall*0.8 : slot.maxY
        func box(_ width: Double, atLeft: Bool) -> CGRect { let w = width*BookCover.mm; return CGRect(x: atLeft ? left : right - w, y: top, width: w, height: inside ? tall : max(tall, BookTemplate.gap)) }
        return (n > 0 ? box(min(n, parts.note), atLeft: p > 0) : nil, p > 0 ? box(min(p, parts.place), atLeft: false) : nil)
    }
    /// Zeichnet einen Ortsnamen rechts unter sein Foto und die Bildunterschrift links, bei `inside` unten hinein. Ohne Ortsnamen steht die Bildunterschrift rechts. Bearbeiten, Vorschau und Druck benutzen dieselbe Funktion.
    /// `c` rechnet in Millimetern mit Ursprung unten links, `height` ist die Höhe der Seite.
    func draw(_ c: CGContext, _ text: String?, _ slot: CGRect, inside: Bool, _ format: BookFormat, height: Double, dark: Bool = false, note: String? = nil) {
        // Gerechnet wird in Punkt wie bei den freien Texten. Apples Grundschrift hat je nach Größe andere Buchstabenformen und Abstände.
        let k = 1/BookCover.mm, size = points
        let color = inside ? NSColor.white : ink.flatMap { NSColor(cgColor: BookText.color($0)) } ?? NSColor(white: dark ? 0.95 : 0.25, alpha: 1)
        func wide(_ l: CTLine) -> Double { CTLineGetTypographicBounds(l, nil, nil, nil) }
        let (left, right) = Self.edges(slot, inside: inside, format)
        let raw = [note, text].map { $0.flatMap { $0.isEmpty ? nil : line($0, inside: inside, color) } }, parts = Self.share(raw[0].map { wide($0.line) } ?? 0, raw[1].map { wide($0.line) } ?? 0, (right - left)*k)
        // Die Schrift bleibt immer gleich groß, ein zu langer Text wird gekürzt.
        let lines = zip(raw, [parts.note, parts.place]).map { entry, room -> CTLine? in
            guard let (l, style) = entry else { return nil }
            return wide(l) <= room ? l : CTLineCreateTruncatedLine(l, room, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: style))) ?? l
        }
        let y: Double
        c.saveGState(); c.scaleBy(x: 1/k, y: 1/k); c.textMatrix = .identity
        if inside {
            let p = BookPrint.corner(slot, format); y = p.y
            // Schatten rechnet in Bildpunkten, deshalb mit dem Maßstab der Zeichenfläche.
            let zoom = abs(c.ctm.a) + abs(c.ctm.b)
            c.setShadow(offset: CGSize(width: 0, height: -size*0.05*zoom), blur: size*0.35*zoom, color: CGColor(gray: 0, alpha: 0.85))
        } else {
            // Der Name steht mittig im Abstand zum nächsten Foto, der mit und ohne Namen gleich groß ist. Unterlängen zählen mit.
            // Bei großer Schrift rückt er tiefer, damit auch „Å“ das Foto darüber nicht berührt.
            let tall = size/k, gap = BookTemplate.gap, reach = Self.reach(BookCover.font(family, face, size, .regular))
            let base = max(min(1.5, (gap - tall*0.95)/2) + tall*0.75, reach.up/k + min(0.4, (gap - (reach.up + reach.down)/k)/2))
            y = slot.maxY + base
        }
        for (i, l) in lines.enumerated() { if let l { c.textPosition = CGPoint(x: i == 0 && lines[1] != nil ? left*k : right*k - wide(l), y: (height - y)*k); CTLineDraw(l, c) } }
        c.restoreGState()
    }
}

extension BookSheet {
    var words: [BookText] { texts ?? [] }
    var hasText: Bool { words.contains { !$0.isEmpty } }
    /// Eine Seite nur mit Text, zum Beispiel ein Kapitelanfang, oder eine mit Absicht leere.
    var solo: Bool { map == nil && (hasText || open) && photos.allSatisfy { $0 == nil } }
    /// Seiten, die beim neuen Verteilen der Fotos bleiben, wie sie sind.
    var fixed: Bool { map != nil || solo }
    /// Zeichnet alle Texte der Seite. `c` rechnet in Bildpunkten mit Ursprung unten links.
    func drawTexts(_ c: CGContext, _ format: BookFormat) {
        c.saveGState(); c.scaleBy(x: Double(c.width)/format.width, y: Double(c.height)/format.height)
        for t in words { t.draw(c, format) }
        c.restoreGState()
    }
}

extension BookLayout {
    /// Nimmt die Texte beim neuen Verteilen mit: Jeder bleibt bei dem Foto, mit dem er auf einer Seite stand.
    static func keepTexts(_ old: [BookSheet], in fresh: [BookSheet]) -> [BookSheet] {
        var result = fresh, home = [String: Int]()
        for (i, page) in fresh.enumerated() { for photo in page.photos { if let photo, home[photo.file] == nil { home[photo.file] = i } } }
        let known = Set(fresh.flatMap(\.words).map(\.id))
        for (i, page) in old.enumerated() {
            let open = page.words.filter { !known.contains($0.id) }
            guard !open.isEmpty, page.map == nil else { continue }
            // Ist keines der Fotos mehr da, kommt der Text auf die Fotoseite, die der alten Stelle am nächsten ist.
            let near = result.indices.filter { result[$0].map == nil }.min { abs($0 - i) < abs($1 - i) }
            if let at = page.photos.lazy.compactMap({ $0.flatMap { home[$0.file] } }).first ?? near { result[at].texts = result[at].words + open }
            else if page.hasText { var extra = BookSheet.blank(); extra.texts = open; result.append(extra) }
        }
        return result
    }
}

// MARK: Ansicht

/// Ein Text auf der Seite, zum Anklicken, Verschieben und Verbreitern.
struct BookTextView: View {
    @ObservedObject var design: BookDesign
    let page: UUID, text: BookText, scale: Double
    var frames: SlotFrames?
    @State private var draft: BookText?
    @State private var middle = (x: false, y: false)
    /// Wo im Feld geklickt wurde, in Punkt. Dort beginnt das Schreiben.
    @State private var start: CGPoint?
    @Environment(\.bookPlain) private var plain
    var body: some View {
        let format = design.format, now = draft ?? text, box = now.frame(format), chosen = !plain && design.page == page && design.text == text.id, writing = chosen && design.typing
        let size = CGSize(width: box.width*scale, height: box.height*scale), trim = format.trim
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                context.withCGContext { c in
                    c.translateBy(x: 0, y: size.height); c.scaleBy(x: scale, y: -scale)
                    now.draw(c, format, hint: plain ? nil : "Text", hollow: writing)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
            if chosen, middle.x { Rectangle().fill(Color.accentColor).frame(width: 1, height: trim.height*scale).offset(x: trim.midX*scale, y: trim.minY*scale).allowsHitTesting(false) }
            if chosen, middle.y { Rectangle().fill(Color.accentColor).frame(width: trim.width*scale, height: 1).offset(x: trim.minX*scale, y: trim.midY*scale).allowsHitTesting(false) }
            if !plain {
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .overlay {
                        if chosen { Rectangle().strokeBorder(Color.accentColor, lineWidth: 1.5) }
                        else if text.isEmpty { Rectangle().strokeBorder(.gray.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4])) }
                    }
                    .onHover { ($0 ? NSCursor.openHand : NSCursor.arrow).set() }
                    .onTapGesture { p in start = CGPoint(x: (p.x/scale - now.pad)/BookCover.mm, y: (p.y/scale - now.pad)/BookCover.mm); design.pickText(page, text.id, typing: true); design.asks += 1 }
                    .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("book")).onChanged { v in
                        design.pickText(page, text.id)
                        let next = text.moved(v.translation.width/scale, v.translation.height/scale, format); draft = next.text; middle = next.middle
                    }.onEnded { _ in finish() })
                    .contextMenu {
                        Button("Bearbeiten") { start = nil; design.pickText(page, text.id, typing: true); design.asks += 1 }
                        Button("Kopieren") { design.takeText(page, text.id) }
                        Button("Duplizieren") { design.copyText(page, text.id) }
                        Button("Text löschen") { design.deleteText(page, text.id) }
                    }
                    .help("Klicken zum Schreiben, Ziehen zum Verschieben")
                    .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel(text.isEmpty ? "Leerer Text" : "Text: " + text.text)
                    .background { if let frames { GeometryReader { geo in
                        let area = geo.frame(in: .named("book"))
                        Color.clear.onAppear { frames.texts[text.id] = area }.onDisappear { frames.texts[text.id] = nil }.onChange(of: area) { _, now in frames.texts[text.id] = now }
                    } } }
                    .frame(width: size.width, height: size.height).offset(x: box.minX*scale, y: box.minY*scale)
                if writing {
                    let mm = BookCover.mm, inner = box.insetBy(dx: now.pad, dy: now.pad)
                    PageWriting(text: now, size: CGSize(width: inner.width/mm, height: inner.height/mm), start: start, change: { words in design.setText(page, text.id, "words") { $0.text = words } },
                                done: { if design.text == text.id, design.typing { design.typing = false; design.leaveField() } },
                                // Wurde gleich der nächste Text angeklickt, gehören ihm die Tasten.
                                gone: { if !design.typing, design.field == nil, !(NSApp.keyWindow?.firstResponder is NSText) { design.leaveField() } })
                        .frame(width: inner.width*scale, height: inner.height*scale).offset(x: inner.minX*scale, y: inner.minY*scale)
                }
                if chosen { grip(true, box, format); grip(false, box, format) }
            }
        }.frame(width: format.width*scale, height: format.height*scale, alignment: .topLeading)
    }
    private func finish() {
        if let draft { design.setText(page, text.id) { $0 = draft } }
        draft = nil; middle = (false, false)
    }
    private func grip(_ left: Bool, _ box: CGRect, _ format: BookFormat) -> some View {
        Circle().fill(.white).overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 1.5) }.frame(width: 9, height: 9)
            .frame(width: 18, height: 18).contentShape(Rectangle()).onHover { ($0 ? NSCursor.resizeLeftRight : NSCursor.arrow).set() }
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("book")).onChanged { draft = text.widened($0.translation.width/scale, left: left, format) }.onEnded { _ in finish() })
            .offset(x: (left ? box.minX : box.maxX)*scale - 9, y: box.midY*scale - 9)
            .help("Breite ändern").accessibilityHidden(true)
    }
}

extension BookText {
    /// Leerzeichen am Anfang, die im Buch nicht mitgedruckt werden.
    static func lead(_ text: String) -> Int { (text as NSString).length - (String(text.drop { $0.isWhitespace }) as NSString).length }
    /// Das Zeichen an einer Stelle in einem umbrochenen Text. Alles in Punkt, gezählt ab der linken oberen Ecke.
    static func index(_ text: NSAttributedString, width: Double, at p: CGPoint) -> Int {
        let tall = 100000.0, frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: width, height: tall), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]; guard !lines.isEmpty else { return 0 }
        var starts = [CGPoint](repeating: .zero, count: lines.count); CTFrameGetLineOrigins(frame, CFRange(), &starts)
        // Die erste Zeile, deren Unterlängen unter der Stelle liegen, sonst die letzte.
        let n = lines.indices.first { i in var down: CGFloat = 0; CTLineGetTypographicBounds(lines[i], nil, &down, nil); return p.y <= tall - starts[i].y + down } ?? lines.count - 1
        let range = CTLineGetStringRange(lines[n]), at = max(range.location, CTLineGetStringIndexForPosition(lines[n], CGPoint(x: p.x - starts[n].x, y: 0)))
        // Hinter dem Umbruch begänne schon die nächste Zeile.
        return n < lines.count - 1 ? min(at, range.location + range.length - 1) : at
    }
}

/// Der Reiter „Text“: Einstellungen des markierten Textes oder ein Weg zum ersten.
struct BookTexts: View {
    @ObservedObject var design: BookDesign
    @State private var task: TextStyleTask?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if design.placing != nil { placing }
                else if let page = design.page, let text = design.words { TextPanel(design: design, page: page, text: text, ask: { task = $0 }).id(text.id) }
                else {
                    AllTextsPanel(design: design)
                    Divider()
                    captions
                    Divider()
                    PanelHead("Freie Texte")
                    HStack {
                        NewTextButton(styles: design.styles, add: { design.startText($0) }, ask: { task = $0 }).disabled(!design.canStartText)
                        if design.copied { Button("Einfügen") { design.pasteText() }.disabled(!design.canAddText || design.page == nil).help("Kopierten Text auf der gewählten Seite einfügen (⌘V)") }
                    }
                    Text(design.page == BookCover.id ? "Titel und Untertitel des Covers schreibst du unter „Layout“. Freie Texte gibt es nur auf den Seiten." : "Klicke auf „Neuer Text“ und dann auf die Stelle im Buch, an der er stehen soll. Vorhandene Texte änderst du direkt auf der Seite: einfach darauf klicken. Fotos bleiben hier fest an ihrem Platz.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }.sheet(item: $task, onDismiss: { design.leaveField() }) { t in
            // Aus einem Text gesichert, gehört der neue Stil gleich zu diesem Text.
            TextStylePanel(styles: design.styles, task: t, saved: { style in if let page = design.page, let text = design.text { design.setText(page, text) { $0.style = style.id } } }) { task = nil }
        }
        .onDisappear { design.placing = nil }
    }
    @ViewBuilder private var placing: some View {
        PanelHead("Neuer Text")
        Label("Klicke jetzt im Buch auf die Stelle, an der der Text stehen soll.", systemImage: "hand.tap").fixedSize(horizontal: false, vertical: true)
        Button("Abbrechen") { design.placing = nil }
    }
    @ViewBuilder private var captions: some View {
        let now = design.book.lettering ?? BookLettering(), own = design.book.own?.count ?? 0, days = design.book.days?.count ?? 0
        PanelHead("Unter den Fotos")
        PanelPart("Ort")
        HStack {
            Button("Alle ein") { design.setCaptions(true) }.disabled(design.book.captions && own == 0).help("Bei allen Fotos den Ortsnamen zeigen. Dafür gehen die Koordinaten der Fotos an Apple.")
            Button("Alle aus") { design.setCaptions(false) }.disabled(!design.book.labelled).help("Bei keinem Foto den Ortsnamen zeigen")
        }
        if own > 0 { Text((own == 1 ? "Bei 1 Foto hast du es" : "Bei \(own) Fotos hast du es") + " einzeln anders eingestellt. „Alle ein“ und „Alle aus“ heben das auf.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        PanelPart("Datum")
        HStack {
            Button("Alle ein") { design.setDates(true) }.disabled(design.book.dated == true && days == 0).help("Bei allen Fotos das Aufnahmedatum zeigen. Deine eigenen Bildunterschriften bleiben stehen.")
            Button("Alle aus") { design.setDates(false) }.disabled(!design.book.datesAny).help("Bei keinem Foto das Datum zeigen")
        }
        if days > 0 { PanelNote((days == 1 ? "Bei 1 Foto hast du es" : "Bei \(days) Fotos hast du es") + " einzeln anders eingestellt. „Alle ein“ und „Alle aus“ heben das auf.") }
        Toggle("Bei jedem Foto wiederholen", isOn: Binding(get: { design.book.repeats == true }, set: { design.setRepeats($0) })).disabled(!design.book.labelled && !design.book.datesAny)
        PanelNote("Sind alle Fotos einer Seite am selben Ort oder vom selben Tag, steht das sonst nur einmal da, unten rechts. Für eine einzelne Seite stellst du es nach einem Doppelklick auf ein Foto ein.")
        if design.book.labelled || design.book.noted || design.book.datesAny {
            PanelPart("Schrift unter den Fotos")
            FontChooser(family: now.family, face: now.face) { family, face in design.setLettering { $0.family = family; if let face { $0.face = face } } }
            SizeRow(sizes: BookLettering.sizes, points: now.points) { v in design.setLettering { $0.points = v } }
            ColorRows(title: "Textfarbe", chosen: now.ink, plain: BookLettering.plain, reset: { design.setLettering { $0.ink = nil } }) { v, live in design.setLettering(live ? "ink" : nil) { $0.ink = v } }
            if design.book.lettering != nil { Button("Zurücksetzen") { design.setLettering { $0 = BookLettering() } }.controlSize(.small).help("Wieder „Modern“ in 10 pt mit automatischer Farbe") }
            Text("Die Schrift gilt für Ort, Datum und eigene Texte unter allen Fotos in diesem Buch. Klicke im Buch darauf, um sie zu ändern. Einzeln schaltest du sie nach einem Doppelklick auf das Foto ein und aus, dort steht auch „Land zum Ort schreiben“. Bei randlosen Fotos stehen sie im Foto und bleiben weiß, damit sie lesbar sind.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Unter den Fotos steht dann, wo oder wann sie aufgenommen wurden. Für ein einzelnes Foto: Doppelklick darauf und rechts wählen.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Einstellungen des markierten Textes rechts neben dem Buch.
struct TextPanel: View {
    @ObservedObject var design: BookDesign
    let page: UUID, text: BookText
    var ask: (TextStyleTask) -> Void = { _ in }
    @State private var focused = false
    private func set(_ name: String? = nil, _ body: @escaping (inout BookText) -> Void) { design.setText(page, text.id, name, body) }
    private func bind<T>(_ key: WritableKeyPath<BookText, T>, _ name: String? = nil) -> Binding<T> {
        Binding(get: { text[keyPath: key] }, set: { value in set(name) { $0[keyPath: key] = value } })
    }
    var body: some View {
        HStack {
            PanelHead("Text"); Spacer()
            Button { design.startText(nil) } label: { Image(systemName: "plus") }.help("Neuer Text. Klicke danach auf die Stelle im Buch.").accessibilityLabel("Neuer Text")
            Button { design.copyText(page, text.id) } label: { Image(systemName: "plus.square.on.square") }.help("Text duplizieren").accessibilityLabel("Text duplizieren")
            Button { design.deleteText(page, text.id) } label: { Image(systemName: "trash") }.help("Text löschen").accessibilityLabel("Text löschen")
        }
        WritingField(text: bind(\.text, "words"), focused: { focused = $0 }, escape: { design.text = nil; design.leaveField() }).frame(height: 96).padding(2)
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? Color.accentColor : .gray.opacity(0.4), lineWidth: focused ? 2 : 1).allowsHitTesting(false) }
            .overlay(alignment: .topLeading) { if text.text.isEmpty { Text("Hier oder auf der Seite schreiben").foregroundStyle(.secondary).padding(.leading, 6).padding(.top, 6).allowsHitTesting(false) } }
        if !text.fits(design.format) { Label("Der Text ist zu lang für die Seite, das Ende fehlt. Kürze ihn, nimm eine kleinere Schrift oder mach das Feld breiter.", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        PanelPart("Schrift")
        TextStyleRow(styles: design.styles, text: text, choose: { style in let style = style.id == TextStyle.none.id ? design.bareStyle : style; set { style.assign(to: &$0) } }, ask: ask)
        TextLook(style: Binding(get: { TextStyle(name: "", from: text) }, set: { style in set(style.ink == text.ink ? nil : "ink") { style.apply(to: &$0) } }))
        Button("Alle Texte im Buch ändern …") { design.text = nil; design.leaveField() }.controlSize(.small).help("Schriftart und Farbe für alle Texte auf einmal wählen")
        PanelPart("Mittig auf die Seite setzen")
        HStack { Button("Waagerecht") { center(true) }; Button("Senkrecht") { center(false) } }.controlSize(.small)
        Text("Klicke auf der Seite auf den Text, um dort zu schreiben. Rot unterstrichene Wörter kennt die Rechtschreibprüfung nicht, ein Rechtsklick zeigt Vorschläge. Mit Escape bist du fertig und kannst den Text an seinen Platz ziehen. Mit den Punkten links und rechts änderst du die Breite. ⌘C kopiert ihn. Klicke danach auf eine andere Seite und füge ihn mit ⌘V ein.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func center(_ across: Bool) {
        let box = text.frame(design.format), trim = design.format.trim
        set { if across { $0.x = trim.midX - box.width/2 } else { $0.y = trim.midY - box.height/2 } }
    }
}
