import AppKit
import CoreText
import SwiftUI

// Cover des Fotobuchs: Rückseite, Buchrücken und Vorderseite als eine Fläche.
// Alle Maße in Millimetern, Ursprung oben links.

/// Maße des Covers bei einem Buchformat.
struct CoverSize: Equatable, Sendable {
    /// Eine Seite des Covers einschließlich Umschlag, aber ohne Buchrücken.
    let width: Double, height: Double
    /// Wird rundherum nach innen umgeschlagen und ist am fertigen Buch nicht zu sehen.
    let bleed: Double
    /// Breite des Buchrückens, beginnend bei der kleinsten Seitenzahl, dann in Schritten des Formats.
    let spines: [Double]
    /// Biegsamer Einband mit schmaler Rille statt Falz, der nicht über die Seiten hinaussteht.
    var soft = false

    /// Aus den Produktionsdaten von myposter: Digitaldruck, Hardcover, A4 quer, Papier „Standard“.
    static let myposterA4 = CoverSize(width: 281, height: 224, bleed: 7, spines: [(7.0, 7), (8, 6), (9, 12), (10, 6), (11, 6), (12, 6), (13, 6)].flatMap { Array(repeating: $0.0, count: $0.1) }
                                      + [15, 14, 15, 14, 15, 14, 16, 15, 16, 15, 16, 15, 16, 16, 18, 16, 18, 17])
    /// Aus den Produktionsdaten von myposter: Digitaldruck, Softcover, 20 × 20 cm, Papier „Standard“.
    static let myposterSquareSoft = CoverSize(width: 208, height: 211, bleed: 3, spines: [2.5, 1.9, 2.5, 2.3, 2.8, 2.6, 2.8, 2.8, 3.3, 3.2, 3.3, 3.5, 3.8, 3.8, 3.8, 4.1, 4.4, 4.4, 4.4, 4.7, 4.9, 5, 4.9, 5.3, 5.4, 5.6, 5.4, 5.9, 6, 6.3, 6, 6.5, 6.5, 6.8, 6.5, 7.2, 7, 7.4, 7, 7.8, 7.6, 8.1, 7.6, 8.3, 8.1, 8.7, 8.1, 9, 8.6, 9.3, 8.6, 9.6, 9.2, 9.9, 9.2, 10.2, 9.7, 10.5, 9.7, 10.8, 10.2, 11.1, 10.2, 11.5, 10.8, 11.7, 10.8], soft: true)
}

/// Lage der Teile für eine bestimmte Seitenzahl.
struct CoverShape: Equatable {
    let size: CoverSize, spine: Double
    init?(_ format: BookFormat, pages: Int) {
        guard let size = format.cover, !size.spines.isEmpty else { return nil }
        self.size = size
        // Eine unpassende Seitenzahl zählt wie die nächste erlaubte.
        let n = Int((Double(pages - format.pages.lowerBound)/Double(format.step)).rounded(.up))
        spine = size.spines[min(size.spines.count - 1, max(0, n))]
    }
    var whole: CGRect { CGRect(x: 0, y: 0, width: 2*size.width + spine, height: size.height) }
    /// Was am fertigen Buch zu sehen ist.
    var trim: CGRect { whole.insetBy(dx: size.bleed, dy: size.bleed) }
    var back: CGRect { CGRect(x: 0, y: 0, width: size.width, height: size.height) }
    var back0: CGRect { back.intersection(trim) }
    var middle: CGRect { CGRect(x: size.width, y: 0, width: spine, height: size.height) }
    var front: CGRect { CGRect(x: size.width + spine, y: 0, width: size.width, height: size.height) }
    var front0: CGRect { front.intersection(trim) }
    /// Neben dem Buchrücken liegt der Falz, eine Rille zum Aufklappen. So weit vom Rücken endet sie, geschätzt nach Fotos fertiger Bücher.
    static let hardHinge = 11.0
    /// Beim Softcover liegt dort nur eine schmale Rille, gemessen an einem fertigen Buch.
    static let softHinge = 7.0
    var hinge: Double { size.soft ? Self.softHinge : Self.hardHinge }
    /// Auf einem schmaleren Rücken wäre der Titel kaum zu lesen und könnte beim Binden auf die Vorderseite rutschen.
    var roomForTitle: Bool { spine >= 5 }
    /// Ebene Fläche neben dem Falz. Fotos und Titel sitzen in ihrer Mitte, sonst wirken sie zum Rücken hin verschoben.
    var frontFlat: CGRect { CGRect(x: front0.minX + hinge, y: front0.minY, width: front0.width - hinge, height: front0.height) }
    var backFlat: CGRect { CGRect(x: back0.minX, y: back0.minY, width: back0.width - hinge, height: back0.height) }
    /// Platz für Foto mit Rand und Titel.
    var panel: CGRect { frontFlat.insetBy(dx: 22 - hinge/2, dy: 20) }
}

struct BookCover: Codable, Equatable, Sendable {
    /// Unter dieser Kennung ist das Cover auswählbar wie eine Seite. Feld 0 liegt vorne, Feld 1 hinten.
    static let id = UUID(uuidString: "C0FE0000-0000-4000-8000-000000000001")!
    enum Style: String, Codable, CaseIterable, Sendable {
        case front, wrap, margin, text
        var title: String {
            switch self {
            case .front: return "Foto vorne, randlos"
            case .wrap: return "Ein Foto über das ganze Cover"
            case .margin: return "Foto mit Rand, Titel darunter"
            case .text: return "Nur Titel"
            }
        }
        /// Der Titel steht im Foto.
        var over: Bool { self == .front || self == .wrap }
    }
    enum Face: String, Codable, CaseIterable, Sendable {
        case modern, classic
        var title: String { self == .modern ? "Modern" : "Klassisch" }
    }
    enum Place: String, Codable, CaseIterable, Sendable {
        case top, middle, bottom
        var title: String { self == .top ? "Oben" : self == .middle ? "Mitte" : "Unten" }
    }

    var style = Style.front
    var photos: [BookPhoto?] = [nil, nil]
    var title = "", subtitle = ""
    /// Titel auch auf den Buchrücken schreiben.
    var spine = true
    var face = Face.modern
    /// Eine Schriftfamilie dieses Macs. Fehlt sie, gilt `face`, so bleiben ältere Bücher unverändert.
    var family: String?
    /// Schriftgröße des Titels in Punkt.
    var points = 44.0
    var place = Place.bottom
    var color = 0xFFFFFF
    // Ohne eigene Angabe sieht die Schrift aus wie in älteren Büchern, in denen diese Werte fehlen.
    /// Schriftfarbe; nil heißt weiß auf Fotos, sonst passend zum Hintergrund.
    var ink: Int?
    var align: BookText.Align?
    var bold: Bool?, italic: Bool?
    /// Größe des Untertitels in Punkt; nil heißt passend zum Titel.
    var subPoints: Double?
    var subBold: Bool?, subItalic: Bool?
    /// Ein selbst angelegtes Layout. Solange es gilt, zählen seine Felder statt `style`, und jedes Foto gehört zum Feld mit seiner Nummer.
    var own: PageLayout?

    var hasBack: Bool { own == nil && style != .wrap }
    var hasFront: Bool { own == nil && style != .text }
    var files: [String] { photos.compactMap { $0?.file } }
    /// Fotos, die beim gewählten Aufbau wirklich gedruckt werden.
    func shown(_ slot: Int) -> BookPhoto? { (own.map { slot < $0.cells.count } ?? (slot == 0 ? hasFront : slot == 1 && hasBack)) && photos.indices.contains(slot) ? photos[slot] : nil }
    var cgColor: CGColor { CGColor(srgbRed: Double(color >> 16 & 255)/255, green: Double(color >> 8 & 255)/255, blue: Double(color & 255)/255, alpha: 1) }
    private static func luma(_ value: Int) -> Double { Double(value >> 16 & 255)*0.299 + Double(value >> 8 & 255)*0.587 + Double(value & 255)*0.114 }
    private var plain: NSColor { Self.luma(color) < 140 ? .white : NSColor(white: 0.15, alpha: 1) }
    private var chosen: NSColor? { ink.flatMap { NSColor(cgColor: BookText.color($0)) } }
    /// Die gewählte Schriftfarbe ist auf der Hintergrundfarbe kaum zu sehen.
    private var faint: Bool { ink.map { abs(Self.luma($0) - Self.luma(color)) < 60 } ?? false }
    /// Der Titel steht im Foto.
    private var onPhoto: Bool { titleOnPhoto }
    /// Welche Schriftfarbe ohne eigene Wahl gilt.
    var plainInk: Int { (own == nil ? style.over : onPhoto) || BookPaper.dark(color) ? 0xFFFFFF : 0x262626 }
    /// Der Titel selbst ist kaum zu lesen. Im Foto hilft der Schatten.
    var pale: Bool { faint && !onPhoto }
    var autoSubPoints: Double { max(14, points*0.42) }

    /// Fotofelder in der Reihenfolge 0 = vorne, 1 = hinten, beim eigenen Layout in dessen Reihenfolge.
    func frames(_ shape: CoverShape) -> [Int: CGRect] {
        if let own { return Dictionary(uniqueKeysWithValues: shape.opened(own).frames(shape.canvas, aspects: []).enumerated().map { ($0.offset, $0.element) }) }
        var result = [Int: CGRect]()
        switch style {
        case .front: result[0] = shape.front
        case .wrap: result[0] = shape.whole
        case .margin:
            let area = shape.panel, foot = textHeight(area.width)
            result[0] = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - (foot > 0 ? foot + 9 : 0))
        case .text: break
        }
        if hasBack { result[1] = CGRect(x: shape.backFlat.midX - 60, y: shape.backFlat.midY - 40, width: 120, height: 80) }
        return result
    }

    // MARK: Schrift
    static let subSizes: [Double] = [10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 40, 44, 48, 54, 60, 72]
    static let sizes: [Double] = [18, 20, 24, 28, 32, 36, 40, 44, 48, 54, 60, 66, 72, 80, 88, 96]
    /// Schriften, die jeder Mac mitbringt und die auf einem Cover gut aussehen.
    static let families = ["Avenir Next", "Helvetica Neue", "Futura", "Gill Sans", "Optima", "Georgia", "Baskerville", "Didot", "Palatino", "Times New Roman", "American Typewriter", "Rockwell", "Copperplate", "Noteworthy", "Bradley Hand", "Snell Roundhand", "Marker Felt"].filter { font($0, 12, .regular) != nil }
    /// Alle übrigen Schriften dieses Macs, die deutsche Buchstaben enthalten.
    static let others = NSFontManager.shared.availableFontFamilies.filter { name in
        !name.hasPrefix(".") && !families.contains(name) && (font(name, 12, .regular)?.coveredCharacterSet.isSuperset(of: CharacterSet(charactersIn: "AaZzÄäÖöÜüß019")) ?? false)
    }
    /// nil, wenn es die Schrift auf diesem Mac nicht gibt.
    static func font(_ family: String, _ size: Double, _ weight: NSFont.Weight) -> NSFont? {
        let wish = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue]])
        return NSFont(descriptor: wish, size: size).flatMap { $0.familyName == family ? $0 : nil }
    }
    static let mm = 25.4/72
    private func font(_ size: Double, _ weight: NSFont.Weight, _ italic: Bool) -> NSFont {
        let base = Self.font(family, face, size, weight)
        return italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }
    /// Die gewünschte Schriftfamilie oder, wenn sie fehlt, die Grundschrift.
    static func font(_ family: String?, _ face: Face, _ size: Double, _ weight: NSFont.Weight) -> NSFont {
        if let family, let font = font(family, size, weight) { return font }
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return face == .classic ? base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base : base
    }
    /// Titel und Untertitel. Die Schrift rechnet in Punkt, weil Buchstabenabstände von der wirklichen Größe abhängen.
    /// `width` in Millimetern begrenzt die Größe, damit kein Wort zerteilt wird.
    private func text(_ width: Double, _ color: NSColor) -> NSAttributedString {
        let room = width/Self.mm - 2, result = NSMutableAttributedString()
        for (words, wish, weight, slant, gap) in [(title, points, bold == false ? NSFont.Weight.regular : .semibold, italic == true, 0.0), (subtitle, subPoints ?? autoSubPoints, subBold == true ? .semibold : .regular, subItalic == true, 7)] {
            let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { continue }
            var size = wish
            for _ in 0..<6 {
                let used = font(size, weight, slant)
                let widest = words.split(whereSeparator: \.isWhitespace).map { NSAttributedString(string: String($0), attributes: [.font: used]).size().width }.max() ?? 0
                if widest <= room { break }
                size *= room/widest*0.995
            }
            let style = NSMutableParagraphStyle(); style.alignment = align == .left ? .left : align == .right ? .right : .center; style.lineBreakMode = .byWordWrapping
            style.paragraphSpacingBefore = result.length > 0 ? gap : 0
            result.append(NSAttributedString(string: (result.length > 0 ? "\n" : "") + words, attributes: [.font: font(size, weight, slant), .foregroundColor: color, .paragraphStyle: style]))
        }
        return result
    }
    /// Höhe in Millimetern.
    private func height(_ text: NSAttributedString, _ width: Double) -> Double {
        guard text.length > 0 else { return 0 }
        return (CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(text), CFRange(), nil, CGSize(width: width/Self.mm, height: 10000), nil).height + 1)*Self.mm
    }
    private func textHeight(_ width: Double) -> Double { min(height(text(width, .black), width), 90) }
    /// Oberkante und Höhe von Titel und Untertitel in der Fläche.
    private func lie(_ words: NSAttributedString, _ area: CGRect) -> (top: Double, height: Double) {
        let h = min(height(words, area.width), area.height)
        switch own == nil ? style : .front {
        case .margin: return (area.maxY - min(h, 90), h)
        case .text: return (area.midY - h/2, h)
        default: return (place == .top ? area.minY : place == .middle ? area.midY - h/2 : area.maxY - h, h)
        }
    }
    /// Fläche für Titel und Untertitel.
    private func area(_ shape: CoverShape) -> CGRect {
        guard let own else { return shape.panel }
        guard let w = shape.opened(own).words else { return shape.panel }
        let t = shape.trim
        return CGRect(x: t.minX + w.minX*t.width, y: t.minY + w.minY*t.height, width: w.width*t.width, height: w.height*t.height)
    }
    /// Im eigenen Layout wird die Schrift kleiner, bis alles in das Feld passt. So fehlt nie ein Teil des Titels.
    private func fitted(_ area: CGRect) -> BookCover {
        var next = self
        guard own != nil else { return next }
        for step in 1...60 where height(next.text(area.width, .black), area.width) > area.height {
            let k = pow(0.94, Double(step)); next.points = points*k; next.subPoints = (subPoints ?? autoSubPoints)*k
        }
        return next
    }
    /// Der Titel passt in seiner Größe nicht in das Feld und wird kleiner.
    func tight(_ shape: CoverShape) -> Bool { fitted(area(shape)).points < points }
    /// Die Stelle von Titel und Untertitel als Feld für ein eigenes Layout, mit etwas Luft.
    func titleBox(_ shape: CoverShape) -> CGRect {
        let area = area(shape), words = text(area.width, .black), (top, h) = lie(words, area)
        guard own == nil else { return area }
        let tall = min(area.height, max(40, h + 4)), y = place == .top ? top : place == .middle ? top + h/2 - tall/2 : top + h - tall
        return CGRect(x: area.minX, y: min(shape.trim.maxY - tall, max(shape.trim.minY, y)), width: area.width, height: tall)
    }
    /// Wo Titel und Untertitel stehen, zum Anklicken. So breit wie die Schrift, damit das Foto daneben erreichbar bleibt.
    func areas(_ shape: CoverShape) -> (title: CGRect?, subtitle: CGRect?) {
        let area = area(shape), fitted = fitted(area), all = fitted.text(area.width, .black)
        guard all.length > 0 else { return (nil, nil) }
        var one = fitted, two = fitted; one.subtitle = ""; two.title = ""
        let (top, h) = lie(all, area), a = one.text(area.width, .black), b = two.text(area.width, .black), split = b.length == 0 ? h : a.length == 0 ? 0 : min(h, height(a, area.width))
        func box(_ words: NSAttributedString, _ from: Double, _ to: Double) -> CGRect? {
            guard words.length > 0, to > from else { return nil }
            let w = min(area.width, CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(words), CFRange(), nil, CGSize(width: area.width/Self.mm, height: 10000), nil).width*Self.mm)
            return CGRect(x: align == .left ? area.minX : align == .right ? area.maxX - w : area.midX - w/2, y: top + from, width: w, height: to - from)
        }
        return (box(a, 0, split), box(b, split, h))
    }
    /// Das Zeichen im Titel oder Untertitel an einer angeklickten Stelle. `p` zählt in Millimetern ab der Ecke seiner Fläche aus `areas`.
    func index(_ title: Bool, at p: CGPoint, _ shape: CoverShape) -> Int? {
        let area = area(shape), at = areas(shape), raw = title ? self.title : subtitle
        guard let box = title ? at.title : at.subtitle else { return nil }
        var one = fitted(area); if title { one.subtitle = "" } else { one.title = "" }
        return BookText.index(one.text(area.width, .black), width: area.width/Self.mm, at: CGPoint(x: (p.x + box.minX - area.minX)/Self.mm, y: p.y/Self.mm)) + BookText.lead(raw)
    }
    /// Zeichnet Titel und Buchrücken. Vorschau und Druck benutzen dieselbe Funktion.
    /// `c` rechnet in Millimetern mit Ursprung unten links, so hoch wie das Cover.
    func drawText(_ c: CGContext, _ shape: CoverShape) {
        let area = area(shape), fitted = fitted(area)
        let onPhoto = onPhoto, color = chosen ?? (onPhoto ? .white : plain)
        // Helle Schrift bekommt einen dunklen Schatten, dunkle einen hellen.
        let glow = ink.map { Self.luma($0) <= 160 } ?? false
        func shadow(_ size: Double, _ always: Bool = false) {
            guard onPhoto || always else { return }
            // Schatten rechnet in Bildpunkten, deshalb mit dem Maßstab der Zeichenfläche.
            let k = abs(c.ctm.a) + abs(c.ctm.b)
            c.setShadow(offset: .zero, blur: size*0.3*k, color: CGColor(gray: glow ? 1 : 0, alpha: glow ? 0.95 : 0.7))
        }
        let words = fitted.text(area.width, color)
        if words.length > 0 {
            let (top, h) = lie(words, area)
            c.saveGState(); shadow(fitted.points*Self.mm); c.scaleBy(x: Self.mm, y: Self.mm); c.textMatrix = .identity
            let box = CGRect(x: area.minX/Self.mm, y: (shape.size.height - top - h)/Self.mm, width: area.width/Self.mm, height: h/Self.mm)
            CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words), CFRange(), CGPath(rect: box, transform: nil), nil), c)
            c.restoreGState()
        }
        // Auf dem Rücken steht alles in einer Zeile.
        let name = title.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        guard spine, shape.roomForTitle, !name.isEmpty else { return }
        // Schmaler als der Rücken, weil sich das Cover beim Binden etwas verschieben kann.
        let size = min(shape.spine*0.5/Self.mm, 16), room = (shape.trim.height - 24)/Self.mm
        // Auf dem Rücken liegt nur beim durchgehenden Foto ein Bild.
        // Steht er auf der Hintergrundfarbe und wäre dort kaum zu sehen, gilt die passende Farbe.
        let wrapped = photoOnSpine, tint = wrapped ? (own == nil ? color : chosen ?? .white) : faint ? plain : chosen ?? plain
        let style: [NSAttributedString.Key: Any] = [.font: font(size, .medium, italic == true), .foregroundColor: tint]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: style))
        if CTLineGetTypographicBounds(line, nil, nil, nil) > room {
            line = CTLineCreateTruncatedLine(line, room, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: style))) ?? line
        }
        c.saveGState()
        if wrapped { shadow(size*Self.mm, true) }
        // Von unten nach oben zu lesen, wie bei deutschen Büchern üblich.
        c.scaleBy(x: Self.mm, y: Self.mm)
        c.translateBy(x: shape.middle.midX/Self.mm + size*0.35, y: shape.size.height/2/Self.mm - CTLineGetTypographicBounds(line, nil, nil, nil)/2)
        c.rotate(by: .pi/2); c.textMatrix = .identity; c.textPosition = .zero
        CTLineDraw(line, c); c.restoreGState()
    }
}

// MARK: Ansicht

/// Das aufgeklappte Cover, so wie es am fertigen Buch aussieht.
struct CoverView: View {
    @ObservedObject var design: BookDesign
    let cover: BookCover, shape: CoverShape, width: Double
    var frames: SlotFrames?
    @Environment(\.bookPlain) private var plain
    var body: some View {
        let scale = width/shape.trim.width, slots = cover.frames(shape), bleed = shape.size.bleed
        ZStack(alignment: .topLeading) {
            Color(cgColor: cover.cgColor).contentShape(Rectangle()).onTapGesture { design.page = BookCover.id; design.slot = nil; design.text = nil; design.swapping = nil }
            ForEach(slots.keys.sorted(), id: \.self) { i in
                let slot = slots[i]!, spot = BookDesign.Spot(page: BookCover.id, slot: i)
                field(spot, slot, scale).frame(width: slot.width*scale, height: slot.height*scale)
                    .background { if let frames { GeometryReader { geo in
                        let frame = geo.frame(in: .named("book"))
                        Color.clear.onAppear { frames.rects[spot] = frame }.onDisappear { frames.rects[spot] = nil }.onChange(of: frame) { _, now in frames.rects[spot] = now }
                    } } }
                    .offset(x: slot.minX*scale, y: slot.minY*scale)
            }
            Canvas { context, size in
                context.withCGContext { c in
                    c.translateBy(x: 0, y: size.height); c.scaleBy(x: scale, y: -scale)
                    cover.drawText(c, shape)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
            if !plain, design.swapping == nil {
                let at = cover.areas(shape)
                if let box = at.title { TextSpot(box: box, scale: scale, name: "Titel ändern") { p in design.open(.title, page: BookCover.id, caret: cover.index(true, at: p, shape)) } }
                if let box = at.subtitle { TextSpot(box: box, scale: scale, name: "Untertitel ändern") { p in design.open(.subtitle, page: BookCover.id, caret: cover.index(false, at: p, shape)) } }
            }
            // Kanten des Buchrückens, nur als Hilfe auf dem Bildschirm.
            if !plain { Path { p in for x in [shape.middle.minX, shape.middle.maxX] { p.move(to: CGPoint(x: x*scale, y: 0)); p.addLine(to: CGPoint(x: x*scale, y: shape.whole.height*scale)) } }
                .stroke(.gray.opacity(0.7), style: StrokeStyle(lineWidth: 0.8, dash: [3])).allowsHitTesting(false) }
        }
        .frame(width: shape.whole.width*scale, height: shape.whole.height*scale, alignment: .topLeading)
        .offset(x: -bleed*scale, y: -bleed*scale)
        .frame(width: width, height: shape.trim.height*scale, alignment: .topLeading).clipped()
        .environment(\.colorScheme, .light)
    }
    @ViewBuilder private func field(_ spot: BookDesign.Spot, _ slot: CGRect, _ scale: Double) -> some View {
        let photo = cover.shown(spot.slot), size = CGSize(width: slot.width*scale, height: slot.height*scale)
        ZStack {
            if let photo {
                CroppedPhoto(url: design.url(photo.file), crop: photo.crop(image: design.aspect(photo.file) ?? slot.width/slot.height, slot: slot.width/slot.height), size: size).id(photo.file)
                if !plain, design.coarse(photo, slot) {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout).padding(5 + shape.size.bleed*scale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).help("Zu wenig Bildpunkte für diese Größe. Das Foto kann im Druck unscharf wirken.")
                }
            } else if !plain {
                Rectangle().fill(Color.gray.opacity(0.12)).overlay { Rectangle().strokeBorder(.gray.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5])) }
                Image(systemName: "plus").foregroundStyle(.gray)
            }
            if design.swapping == spot || (design.page == spot.page && design.slot == spot.slot && !design.framing) {
                Rectangle().inset(by: shape.size.bleed*scale*(cover.own != nil ? (shape.trim.contains(slot) ? 0 : 1) : cover.style.over && spot.slot == 0 ? 1 : 0)).strokeBorder(design.swapping == spot ? .orange : Color.accentColor, lineWidth: 3)
            }
        }.contentShape(Rectangle()).onTapGesture { design.select(spot) }.simultaneousGesture(TapGesture(count: 2).onEnded { if !plain { design.frame(spot) } })
            .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel((cover.own != nil ? "Cover, Feld \(spot.slot + 1), " : spot.slot == 0 ? "Cover vorne, " : "Cover hinten, ") + (photo.map { "Foto " + design.url($0.file).lastPathComponent } ?? "leeres Feld"))
            .contextMenu { if let photo { Button("Ausschnitt ändern") { design.inspect(spot); design.framing = true }; Button("Eigenschaften zeigen") { design.inspect(spot) }; Button("Vom Cover nehmen") { design.clear(spot) }; Divider(); Button("Ort und Datum festlegen …") { design.note(photo.file) }; PhotoMapMenu(url: design.url(photo.file)) } }
    }
}

/// Kleine Zeichnung eines Aufbaus.
struct CoverIcon: View {
    let style: BookCover.Style, shape: CoverShape
    var own: PageLayout?
    /// Ein Cover mit Titel und lauter vollen Feldern.
    private var sample: BookCover {
        var cover = BookCover(style: style, title: "Titel")
        if let own { cover.use(own); cover.photos = Array(repeating: BookPhoto(file: ""), count: max(2, own.cells.count)) }
        return cover
    }
    var body: some View {
        let k = 108/shape.trim.width, b = shape.size.bleed
        let cover = sample
        let frames = cover.frames(shape), title = own == nil ? nil : cover.titleBox(shape), over = own == nil ? style.over : cover.titleOnPhoto
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for (i, f) in frames where own != nil || i == 0 { c.fill(Path(CGRect(x: (f.minX - b)*k, y: (f.minY - b)*k, width: f.width*k, height: f.height*k).insetBy(dx: own == nil ? 0 : 0.5, dy: own == nil ? 0 : 0.5)), with: .color(Color(white: 0.55))) }
            let front = shape.frontFlat
            let y = title?.midY ?? (style == .text ? front.midY : front.maxY - 26), wide = title.map { min(100, $0.width) } ?? 100, x = title?.midX ?? front.midX
            c.fill(Path(CGRect(x: (x - wide/2 - b)*k, y: (y - b)*k, width: wide*k, height: 2.5)), with: .color(over ? .white : Color(white: 0.2)))
            for x in [shape.middle.minX, shape.middle.maxX] { c.stroke(Path { p in p.move(to: CGPoint(x: (x - b)*k, y: 0)); p.addLine(to: CGPoint(x: (x - b)*k, y: size.height)) }, with: .color(Color(white: 0.75)), lineWidth: 0.7) }
        }.frame(width: 108, height: shape.trim.height*k)
    }
}

/// Liste der Schriften, jede in ihrem eigenen Aussehen.
struct FontChooser: View {
    let family: String?, face: BookCover.Face
    /// Steht statt der Schriftart da, solange noch keine gewählt ist.
    var empty: String?
    /// Familie und Grundschrift; nil bei der Grundschrift lässt sie, wie sie ist.
    let choose: (String?, BookCover.Face?) -> Void
    @State private var open = false
    private var title: String { empty ?? family ?? face.title }
    private var missing: Bool { family.map { BookCover.font($0, 12, .regular) == nil } ?? false }
    var body: some View {
        PanelRow("Schriftart") {
            Button { open = true } label: { PanelMenuLabel(title: title) }
                .accessibilityLabel("Schriftart: " + title)
                .popover(isPresented: $open, arrowEdge: .leading) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(BookCover.Face.allCases, id: \.self) { face in
                                row(face.title, .system(size: 16, design: face == .classic ? .serif : .default), empty == nil && family == nil && self.face == face, nil, face)
                            }
                            ForEach(BookCover.families, id: \.self) { named($0) }
                            Divider().padding(.vertical, 6)
                            Text("Weitere Schriften auf diesem Mac").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.bottom, 4)
                            ForEach(BookCover.others, id: \.self) { named($0) }
                        }.padding(.vertical, 8)
                    }.frame(width: 270, height: 420)
                }
        }
        if missing { Text("Diese Schrift gibt es auf diesem Mac nicht. Gezeigt und gedruckt wird „\(face.title)“.").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }
    private func named(_ name: String) -> some View { row(name, .custom(BookCover.font(name, 16, .regular)?.fontName ?? name, fixedSize: 16), family == name, name, nil) }
    private func row(_ name: String, _ font: Font, _ on: Bool, _ family: String?, _ face: BookCover.Face?) -> some View {
        Button { choose(family, face); open = false } label: {
            HStack { Text(name).font(font).lineLimit(1); Spacer(); if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) } }
                .padding(.horizontal, 12).frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Alle Einstellungen des Covers.
/// Titel oder Untertitel, mit Rechtschreibprüfung.
private struct CoverWords: View {
    let title: String
    @Binding var text: String
    var eager = false, caret: Int?
    var left: () -> Void = {}
    let leave: () -> Void
    @State private var focused = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PanelPart(title)
            WritingField(text: $text, focused: { focused = $0; if !$0 { left() } }, escape: leave, name: title, tabs: true, eager: eager, caret: caret).frame(height: 44).padding(2)
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? Color.accentColor : .gray.opacity(0.4), lineWidth: focused ? 2 : 1).allowsHitTesting(false) }
        }
    }
}

struct CoverPanel: View {
    @ObservedObject var design: BookDesign
    let cover: BookCover, shape: CoverShape
    @State private var choosing: Int?
    private func bind<T>(_ key: WritableKeyPath<BookCover, T>, _ name: String) -> Binding<T> {
        Binding(get: { cover[keyPath: key] }, set: { value in design.setCover(name) { $0[keyPath: key] = value } })
    }
    var body: some View {
        HStack {
            PanelHead("Cover"); Spacer()
            Button { design.removeCover() } label: { Image(systemName: "trash") }.help("Cover entfernen. Seine Fotos stehen danach unter „Nicht platziert“.").accessibilityLabel("Cover entfernen")
        }
        if cover.own != nil || cover.style != .wrap {
            ColorRows(title: "Hintergrundfarbe", chosen: cover.color) { v, live in design.setCover(live ? "color" : nil) { $0.color = v } }
        }
        Divider()
        PanelHead("Layout")
        OwnLayouts(design: design, cover: cover, shape: shape)
        PanelPart("Fertige Layouts")
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(114), spacing: 10), count: 2), alignment: .leading, spacing: 10) {
            ForEach(BookCover.Style.allCases, id: \.self) { style in
                let on = cover.own == nil && cover.style == style
                Button { design.setCover { $0.use(style) }; if design.slot != nil { design.slot = nil } } label: {
                    CoverIcon(style: style, shape: shape).overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray.opacity(0.5), lineWidth: on ? 3 : 1) }
                }.buttonStyle(.plain).help(style.title).accessibilityLabel(style.title).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        if cover.hasFront { chooser(0, cover.style == .wrap ? "Foto" : "Foto vorne") }
        if cover.hasBack { chooser(1, "Foto hinten") }
        if let own = cover.own { ForEach(own.cells.indices, id: \.self) { chooser($0, "Foto \($0 + 1)") } }
        Divider()
        PanelHead("Titel und Untertitel")
        CoverWords(title: "Titel", text: bind(\.title, "title"), eager: design.field == .title, caret: design.caret, left: { design.left(.title) }, leave: design.leaveField)
        // Bücher aus älteren Versionen können krumme Größen haben, die bleiben wählbar.
        SizeRow(sizes: BookCover.sizes, points: cover.points) { v in design.setCover { $0.points = v } }
        TraitRow(bold: Binding(get: { cover.bold ?? true }, set: { on in design.setCover { $0.bold = on ? nil : false } }), italic: Binding(get: { cover.italic ?? false }, set: { on in design.setCover { $0.italic = on ? true : nil } }), name: "Titel")
        CoverWords(title: "Untertitel", text: bind(\.subtitle, "subtitle"), eager: design.field == .subtitle, caret: design.caret, left: { design.left(.subtitle) }, leave: design.leaveField)
        PanelRow("Schriftgröße") {
            PanelMenu(options: [(Double?.none, "Automatisch")] + Set(BookCover.subSizes + (cover.subPoints.map { [$0] } ?? [])).sorted().map { (Double?.some($0), "\(Int($0.rounded())) pt") }, chosen: cover.subPoints, name: "Schriftgröße") { v in design.setCover { $0.subPoints = v } }
                .help("Automatisch: passend zur Größe des Titels, jetzt \(Int(cover.autoSubPoints.rounded())) pt")
        }
        TraitRow(bold: Binding(get: { cover.subBold ?? false }, set: { on in design.setCover { $0.subBold = on ? true : nil } }), italic: Binding(get: { cover.subItalic ?? false }, set: { on in design.setCover { $0.subItalic = on ? true : nil } }), name: "Untertitel")
        if cover.tight(shape) { PanelNote("In dieser Größe passt der Titel nicht in sein Feld. Er wird deshalb kleiner. Mach das Feld im Layout größer oder die Schrift kleiner.", warn: true) }
        PanelPart("Für beide")
        FontChooser(family: cover.family, face: cover.face) { family, face in design.setCover { $0.family = family; if let face { $0.face = face } } }
        AlignRow(align: cover.align ?? .center) { v in design.setCover { $0.align = v == .center ? nil : v } }
        if cover.own != nil || cover.style.over { PanelRow("Lage") { Segments(name: "Lage", options: BookCover.Place.allCases.map { ($0, $0.title, nil) }, chosen: cover.place) { v in design.setCover { $0.place = v } } } }
        ColorRows(title: "Textfarbe", chosen: cover.ink, plain: cover.plainInk, reset: { design.setCover { $0.ink = nil } }) { v, live in design.setCover(live ? "ink" : nil) { $0.ink = v } }
        if cover.pale { PanelNote("Diese Textfarbe ist auf dem Hintergrund kaum zu sehen.", warn: true) }
        Divider()
        PanelHead("Buchrücken")
        Toggle("Titel auf den Buchrücken", isOn: bind(\.spine, "spine"))
        PanelNote((shape.roomForTitle ? "Der Titel steht dort in derselben Schriftart. Der" : "Der Titel steht dort erst, wenn der Buchrücken mindestens 5 mm breit ist. Vorher wäre er kaum zu lesen. Der") + " Buchrücken ist bei \(design.book.pages.count) Seiten \(shape.spine.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "de_DE")))) mm breit. Ändert sich die Seitenzahl, passt sich das Cover an.")
    }
    private func chooser(_ slot: Int, _ title: String) -> some View {
        HStack {
            Text(title).controlSize(.regular); Spacer()
            if cover.photos.indices.contains(slot), cover.photos[slot] != nil { Button("Entfernen") { design.clear(.init(page: BookCover.id, slot: slot)) } }
            Button("Wählen …") { choosing = slot }.disabled(design.picks.isEmpty)
                .popover(isPresented: Binding(get: { choosing == slot }, set: { if !$0 { choosing = nil } }), arrowEdge: .leading) {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 8), count: 4), spacing: 8) {
                            ForEach(design.picks, id: \.self) { name in
                                Button { design.bring(name, to: .init(page: BookCover.id, slot: slot)); choosing = nil } label: {
                                    CroppedPhoto(url: design.url(name), crop: BookPhoto(file: name).crop(image: design.aspect(name) ?? 1.4, slot: 1.4), size: CGSize(width: 104, height: 104/1.4))
                                }.buttonStyle(.plain).help(design.url(name).lastPathComponent).accessibilityLabel(design.url(name).lastPathComponent)
                            }
                        }.padding(12)
                    }.frame(width: 466, height: 400)
                }
        }.controlSize(.small)
    }
}
