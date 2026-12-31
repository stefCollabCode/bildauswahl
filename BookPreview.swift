import SwiftUI

// Vorschau: das fertige Buch zum Durchblättern, ohne alles, was nur beim Gestalten hilft.

private struct BookPlainKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Seiten nur so zeigen, wie sie gedruckt werden: ohne Warnungen, Platzhalter und Hilfslinien.
    var bookPlain: Bool { get { self[BookPlainKey.self] } set { self[BookPlainKey.self] = newValue } }
    /// Seiten, die gerade nicht aufgeschlagen sind, laden Fotos nur so genau wie ohne Vergrößerung. Das spart Speicher.
    var bookCoarse: Double { get { self[BookCoarseKey.self] } set { self[BookCoarseKey.self] = newValue } }
}
private struct BookSmallKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Kleine Seitenbilder in der Leiste und bei den Layouts: leere Felder grau, ohne Bildunterschriften, Fotos nur so genau wie nötig.
    var bookSmall: Bool { get { self[BookSmallKey.self] } set { self[BookSmallKey.self] = newValue } }
}
private struct BookCoarseKey: EnvironmentKey { static let defaultValue = 1.0 }

/// Vergrößerter Ausschnitt der Vorschau. `x` und `y` verschieben ihn, gemessen in Breiten und Höhen der Ansicht. So passt er auch nach einer Größenänderung des Fensters.
struct BookLens: Equatable {
    static let most = 4.0
    private(set) var zoom = 1.0, x = 0.0, y = 0.0
    var active: Bool { zoom > 1 }
    /// `at` ist die Stelle, die beim Vergrößern stehen bleibt: (0, 0) ist die Mitte, (0,5, 0,5) die Ecke unten rechts.
    mutating func set(_ wish: Double, at p: CGPoint = .zero) {
        // Knapp über 100 % rastet die Ansicht ein, damit das Buch wieder sauber in der Mitte liegt.
        let new = wish < 1.02 ? 1 : min(Self.most, wish), k = new/zoom
        x = p.x - (p.x - x)*k; y = p.y - (p.y - y)*k; zoom = new; keep()
    }
    mutating func step(_ n: Double) { set(((zoom*2).rounded() + n)/2) }
    mutating func move(_ dx: Double, _ dy: Double) { x += dx; y += dy; keep() }
    private mutating func keep() { let room = (zoom - 1)/2; x = min(room, max(-room, x)); y = min(room, max(-room, y)) }
}

/// Nimmt Klicks, Ziehen, Scrollen und das Spreizen zweier Finger auf dem Trackpad entgegen.
struct BookTouch: NSViewRepresentable {
    @ObservedObject var design: BookDesign
    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context: Context) {
        pad.design = design
        if pad.hand != design.lens.active { pad.hand = design.lens.active; pad.window?.invalidateCursorRects(for: pad) }
    }
    final class Pad: NSView {
        weak var design: BookDesign?
        var hand = false
        private var last: CGPoint?, dragged = false
        override var isFlipped: Bool { true }
        override func resetCursorRects() { if hand { addCursorRect(bounds, cursor: .openHand) } }
        private func spot(_ e: NSEvent) -> CGPoint {
            let p = convert(e.locationInWindow, from: nil)
            return CGPoint(x: p.x/max(1, bounds.width) - 0.5, y: p.y/max(1, bounds.height) - 0.5)
        }
        private func move(_ dx: Double, _ dy: Double) { design?.lens.move(dx/max(1, bounds.width), dy/max(1, bounds.height)) }
        override func magnify(with e: NSEvent) { guard let design else { return }; design.lens.set(design.lens.zoom*(1 + e.magnification), at: spot(e)) }
        override func scrollWheel(with e: NSEvent) {
            guard let design else { return }
            switch PhotoGestures.Move(e) {
            case .zoom(let factor): design.lens.set(design.lens.zoom*factor, at: spot(e))
            case .shift(let way): if design.lens.active { move(way.width, way.height) }
            }
        }
        override func mouseDown(with e: NSEvent) { last = convert(e.locationInWindow, from: nil); dragged = false }
        override func mouseDragged(with e: NSEvent) {
            guard let from = last, design?.lens.active == true else { return }
            let to = convert(e.locationInWindow, from: nil)
            if !dragged { dragged = true; NSCursor.closedHand.push() }
            move(to.x - from.x, to.y - from.y); last = to
        }
        override func mouseUp(with e: NSEvent) {
            if dragged { NSCursor.pop() }
            defer { last = nil; dragged = false }
            // Vergrößert dient die Maus nur zum Verschieben, sonst blättert man aus Versehen.
            guard last != nil, !dragged, let design, !design.lens.active, bounds.contains(convert(e.locationInWindow, from: nil)) else { return }
            design.turn(spot(e).x < 0 ? -1 : 1)
        }
    }
}

/// Was beim Blättern gleichzeitig zu sehen ist, links und rechts. nil heißt: Dort liegt nichts, das Buch ist zu.
struct BookLeaf {
    enum Side { case front, back, paper, page(BookSheet) }
    let left: Side?, right: Side?, title: String
    /// Seite, zu der man beim Bearbeiten zurückkehrt.
    let home: UUID?

    @MainActor static func all(_ design: BookDesign) -> [BookLeaf] {
        let total = design.book.pages.count
        let inside = design.spreads.enumerated().map { n, pair in
            // Seite 1 liegt rechts, links daneben ist die Innenseite des Einbands.
            let numbers = [n*2, n*2 + 1].filter { $0 > 0 && $0 <= total }.map(String.init)
            return BookLeaf(left: pair[0].map { .page($0) } ?? .paper, right: pair[1].map { .page($0) } ?? .paper,
                            title: (numbers.count == 1 ? "Seite " : "Seiten ") + numbers.joined(separator: "–") + " von \(total)", home: (pair[0] ?? pair[1])?.id)
        }
        guard design.book.cover != nil, design.shape != nil, !inside.isEmpty else { return inside }
        return [BookLeaf(left: nil, right: .front, title: "Cover", home: BookCover.id)] + inside + [BookLeaf(left: .back, right: nil, title: "Rückseite", home: BookCover.id)]
    }
}

extension BookDesign {
    func startPreview() {
        guard active, !loading, leaf == nil else { return }
        let leaves = BookLeaf.all(self)
        guard !leaves.isEmpty else { return }
        let at = leaves.firstIndex { l in [l.left, l.right].contains { if case .page(let s) = $0 { return s.id == page }; return false } }
        // Ohne Markierung zeigen die Seiten keine farbigen Rahmen.
        page = nil; slot = nil; swapping = nil; lens = BookLens(); leaf = at ?? 0
    }
    /// Zurück zum Bearbeiten, und zwar auf der Seite, die gerade zu sehen war.
    func endPreview() {
        guard let leaf else { return }
        let leaves = BookLeaf.all(self)
        self.leaf = nil; lens = BookLens(); page = leaves.isEmpty ? nil : leaves[min(leaf, leaves.count - 1)].home
    }
    func turn(_ n: Int) { if let leaf { turn(to: leaf + n) } }
    func turn(to n: Int) { if leaf != nil { leaf = min(max(0, BookLeaf.all(self).count - 1), max(0, n)) } }
}

/// Umriss einer Seite im gebundenen Buch: Zur Bindung hin senkt sich das Papier etwas ab.
struct BoundPage: Shape {
    let right: Bool
    func path(in r: CGRect) -> Path {
        let dip = r.height*0.006, reach = r.width*0.12
        var p = Path()
        p.move(to: CGPoint(x: 0, y: dip))
        p.addCurve(to: CGPoint(x: reach, y: 0), control1: CGPoint(x: reach*0.2, y: dip*0.25), control2: CGPoint(x: reach*0.5, y: 0))
        p.addLine(to: CGPoint(x: r.width, y: 0)); p.addLine(to: CGPoint(x: r.width, y: r.height)); p.addLine(to: CGPoint(x: reach, y: r.height))
        p.addCurve(to: CGPoint(x: 0, y: r.height - dip), control1: CGPoint(x: reach*0.5, y: r.height), control2: CGPoint(x: reach*0.2, y: r.height - dip*0.25))
        p.closeSubpath()
        return (right ? p : p.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: r.width, ty: 0))).offsetBy(dx: r.minX, dy: r.minY)
    }
}

/// Das aufgeschlagene Buch. `position` läuft beim Umblättern von einer Doppelseite zur nächsten, 3,5 ist mitten im Umblättern.
struct OpenBook: View, Animatable {
    @ObservedObject var design: BookDesign
    let leaves: [BookLeaf], width: Double
    var position: Double
    /// Um wie viel `width` schon vergrößert ist.
    var zoom = 1.0
    var animatableData: Double { get { position } set { position = newValue } }

    private var height: Double { width*design.format.trim.height/design.format.trim.width }
    private var last: Double { Double(leaves.count - 1) }
    private var opens: Bool { leaves.first.map { $0.left == nil } ?? false }
    private var closes: Bool { leaves.last.map { $0.right == nil } ?? false }
    /// So weit steht der feste Einband über die Seiten hinaus.
    private var rim: Double { soft ? 0 : width*0.014 }
    /// Ein Softcover ist so groß wie die Seiten, hat nur eine schmale Rille und ist innen weiß.
    private var soft: Bool { design.shape?.size.soft ?? false }
    /// So weit fächern alle Seiten zusammen am Rand auf. Immer schmaler als der Überstand des Einbands.
    private var block: Double { soft ? 0 : width*min(0.0085, 0.004 + Double(design.book.pages.count)*0.00005) }
    /// Dicke des Seitenstapels auf einer Seite. Beim Blättern wandert er von rechts nach links.
    private func stack(right: Bool) -> Double {
        let first = opens ? 1.0 : 0, end = closes ? last - 1 : last
        let read = end > first ? min(1, max(0, (position - first)/(end - first))) : 0.5
        return block*(right ? 1 - read : read)
    }
    /// Ein zugeklapptes Buch liegt in der Mitte und rückt beim Aufschlagen zur Seite.
    private var shift: Double {
        guard leaves.count > 1 else { return 0 }
        if opens, position < 1 { return -width/2*(1 - position) }
        if closes, position > last - 1 { return width/2*(position - last + 1) }
        return 0
    }
    /// Breite einer Seite beim Umblättern als Anteil, 0 heißt unsichtbar.
    static func share(_ position: Double, _ n: Int, right: Bool) -> Double {
        let base = Int(position.rounded(.down)), f = position - Double(base)
        if f == 0 { return n == base ? 1 : 0 }
        if n == base { return right ? max(0, cos(f * .pi)) : 1 }
        if n == base + 1 { return right ? 1 : max(0, -cos(f * .pi)) }
        return 0
    }
    var body: some View {
        // Die Nachbarn sind unsichtbar schon da, damit ihre Fotos beim Blättern geladen sind.
        let base = Int(position.rounded(.down)), near = leaves.indices.filter { $0 >= base - 1 && $0 <= base + 2 }
        ZStack(alignment: .topLeading) {
            // Solange der Deckel selbst umklappt, liegt auf seiner Seite noch nichts.
            if !opens || position >= 1 { under(right: false).zIndex(-1) }
            if !closes || position <= last - 1 { under(right: true).zIndex(-1) }
            ForEach(near, id: \.self) { n in
                Group {
                    side(leaves[n].left, n, right: false)
                    side(leaves[n].right, n, right: true)
                }.environment(\.bookCoarse, n == Int(position.rounded()) ? 1 : zoom)
            }
        }
        .frame(width: width*2, height: height, alignment: .topLeading)
        .offset(x: shift).environment(\.bookPlain, true).environment(\.colorScheme, .light)
    }

    private var lid: CGSize { CGSize(width: width + rim, height: height + 2*rim) }
    /// Einbanddeckel von innen und darauf der Stapel der übrigen Seiten. Beide Deckel sind gleich groß, zugeklappt liegen sie genau übereinander.
    private func under(right: Bool) -> some View {
        let thick = stack(right: right), size = lid
        return ZStack(alignment: right ? .topLeading : .topTrailing) {
            board(right: right).shadow(color: .black.opacity(0.28), radius: width*0.004, y: width*0.002).shadow(color: .black.opacity(0.2), radius: width*0.03, y: width*0.016)
            Canvas { g, area in
                let step = 0.75, count = Int(thick/step)
                guard count > 0 else { return }
                for i in stride(from: count, through: 1, by: -1) {
                    let out = Double(i)*step, page = CGRect(x: right ? 0 : area.width - width - out, y: 0, width: width + out, height: height)
                    g.fill(BoundPage(right: right).path(in: page), with: .color(Color(white: i % 2 == 0 ? 0.98 : 0.84)))
                }
            }.frame(width: size.width, height: height).offset(y: rim).shadow(color: .black.opacity(0.3), radius: width*0.0025, y: width*0.001)
        }
        .frame(width: size.width, height: size.height)
        .offset(x: right ? width : -rim, y: -rim).accessibilityHidden(true)
    }
    /// Innen ist der Bezug des Covers um die Kante geschlagen, deshalb zeigt der Rand das gespiegelte Cover.
    private func board(right: Bool) -> some View {
        ZStack {
            Color(white: 0.8)
            if soft { Color(white: 0.97) } else { cover(front: !right, lid).scaleEffect(x: -1) }
            LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .black.opacity(0.09), location: 0.012)], startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
        }.frame(width: lid.width, height: lid.height).clipped()
    }

    @ViewBuilder private func side(_ face: BookLeaf.Side?, _ n: Int, right: Bool) -> some View {
        if let face {
            let share = Self.share(position, n, right: right), turning = share > 0 && share < 1
            // Beim Auf- und Zuklappen dreht sich der ganze Deckel mit der Innenseite.
            let whole = turning && (right ? closes && n == leaves.count - 2 && position > last - 1 : opens && n == 1 && position < 1)
            leaf(face, right: right, whole: whole, dim: turning ? 0.22*(1 - share) : 0)
                .background(alignment: right ? .leading : .trailing) {
                    // Der Schatten liegt nur unter dem ganzen Blatt, nicht zwischen Seite und Deckel.
                    if turning {
                        let size = isCover(face) || whole ? lid : CGSize(width: width, height: height)
                        BoundPage(right: right).fill(Color(white: 0.8)).frame(width: size.width, height: size.height).shadow(color: .black.opacity(0.3), radius: width*0.018)
                    }
                }
                .rotation3DEffect(.radians((right ? -1 : 1)*acos(min(1, max(0, share)))), axis: (x: 0, y: 1, z: 0), anchor: right ? .leading : .trailing, perspective: 0.15)
                .offset(x: right ? width : 0).opacity(share > 0 ? 1 : 0).zIndex(turning || isCover(face) ? 1 : 0)
                .accessibilityHidden(share < 1)
        }
    }
    private func isCover(_ face: BookLeaf.Side) -> Bool {
        switch face { case .front, .back: return true; default: return false }
    }
    /// `dim` dunkelt ein Blatt ab, das sich beim Umblättern vom Licht wegdreht.
    @ViewBuilder private func leaf(_ face: BookLeaf.Side, right: Bool, whole: Bool, dim: Double) -> some View {
        let shade = Color.black.opacity(dim)
        if isCover(face) {
            cover(front: right, lid).overlay { joint(right: right) }.overlay { shade }
                .frame(width: width, height: height, alignment: right ? .leading : .trailing)
        } else {
            page(face).frame(width: width, height: height).overlay { curve(right: right) }.overlay { shade }.clipShape(BoundPage(right: right))
                .background(alignment: right ? .leading : .trailing) { if whole { board(right: right).overlay { shade } } }
        }
    }
    @ViewBuilder private func page(_ face: BookLeaf.Side) -> some View {
        if case .page(let sheet) = face { BookPageView(design: design, sheet: sheet, width: width) } else { Color(white: 0.95) }
    }
    /// Licht und Schatten der gewölbten Seite: dunkel in der Bindung, dann weich auslaufend.
    private func curve(right: Bool) -> some View {
        let k = right ? 0.85 : 1.0, stops = [(0.32, 0.0), (0.2, 0.008), (0.12, 0.025), (0.065, 0.055), (0.03, 0.1), (0.01, 0.15), (0, 0.2)]
        return LinearGradient(stops: stops.map { .init(color: .black.opacity($0.0*k), location: $0.1) }, startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
    }
    /// Falz des Einbands: eine schmale, flache Rille neben dem geraden Buchrücken. Sonst ist der Deckel eben.
    private func joint(right: Bool) -> some View {
        // Beim Softcover ist es nur eine feine Linie.
        let line = CoverShape.softHinge/(design.shape?.front0.width ?? 205)
        let stops: [(Color, Double)] = soft ? [(.clear, 0), (.clear, line - 0.003), (.black.opacity(0.16), line), (.white.opacity(0.2), line + 0.002), (.clear, line + 0.004), (.clear, 1)]
            : [(.clear, 0), (.clear, 0.026), (.black.opacity(0.13), 0.0285), (.black.opacity(0.07), 0.032), (.black.opacity(0.02), 0.036), (.white.opacity(0.22), 0.038), (.clear, 0.041), (.clear, 1)]
        return LinearGradient(stops: stops.map { .init(color: $0.0, location: $0.1) }, startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
            .overlay(alignment: right ? .leading : .trailing) { Color.black.opacity(0.14).frame(width: 0.75) }
    }
    @ViewBuilder private func cover(front: Bool, _ size: CGSize) -> some View {
        if let cover = design.book.cover, let shape = design.shape {
            let part = front ? shape.front0 : shape.back0, scale = max(size.width/part.width, size.height/part.height)
            CoverView(design: design, cover: cover, shape: shape, width: shape.trim.width*scale)
                .offset(x: -(part.minX - shape.trim.minX)*scale - (part.width*scale - size.width)/2, y: -(part.height*scale - size.height)/2)
                .frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
        }
    }
}

struct BookPreview: View {
    @ObservedObject var design: BookDesign
    @State private var position: Double
    @Environment(\.accessibilityReduceMotion) private var still
    init(design: BookDesign) { self.design = design; _position = State(initialValue: Double(design.leaf ?? 0)) }

    var body: some View {
        let leaves = BookLeaf.all(design), last = max(0, leaves.count - 1), at = min(design.leaf ?? 0, last)
        VStack(spacing: 0) {
            GeometryReader { geo in
                let trim = design.format.trim, width = max(60, min((geo.size.width - 72)/2.03, (geo.size.height - 64)/1.03*trim.width/trim.height))
                let lens = design.lens
                ZStack {
                    OpenBook(design: design, leaves: leaves, width: width*lens.zoom, position: min(position, Double(last)), zoom: lens.zoom)
                        .offset(x: lens.x*geo.size.width, y: lens.y*geo.size.height).allowsHitTesting(false)
                    BookTouch(design: design).accessibilityHidden(true)
                }.frame(width: geo.size.width, height: geo.size.height)
            }
            HStack(spacing: 12) {
                Button { design.turn(-1) } label: { Image(systemName: "chevron.left") }.disabled(at == 0).help("Zurückblättern (Pfeil links)").accessibilityLabel("Zurückblättern")
                Slider(value: Binding(get: { Double(at) }, set: { let n = Int($0.rounded()); if n != at { design.turn(to: n) } }), in: 0...Double(max(1, last)))
                    .disabled(last == 0).frame(maxWidth: 420).accessibilityLabel("Stelle im Buch").accessibilityValue(leaves.isEmpty ? "" : leaves[at].title)
                Button { design.turn(1) } label: { Image(systemName: "chevron.right") }.disabled(at == last).help("Weiterblättern (Pfeil rechts)").accessibilityLabel("Weiterblättern")
                Text(leaves.isEmpty ? "" : leaves[at].title).font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).frame(width: 150, alignment: .leading)
                Divider().frame(height: 18)
                Button { design.lens.step(-1) } label: { Image(systemName: "minus.magnifyingglass") }.disabled(!design.lens.active).keyboardShortcut("-").help("Verkleinern (−)").accessibilityLabel("Verkleinern")
                Button { design.lens = BookLens() } label: { Text("\(Int((design.lens.zoom*100).rounded())) %").monospacedDigit().frame(width: 46) }.disabled(!design.lens.active).help("Ganzes Buch zeigen (0)").accessibilityLabel("Ganzes Buch zeigen")
                Button { design.lens.step(1) } label: { Image(systemName: "plus.magnifyingglass") }.disabled(design.lens.zoom >= BookLens.most).keyboardShortcut("+").help("Vergrößern (+)").accessibilityLabel("Vergrößern")
            }.padding(.horizontal, 18).frame(height: 44).onGlass(Capsule()).padding(.horizontal, 12).padding(.bottom, 12).frame(maxWidth: .infinity)
        }
        // Das vergrößerte Buch reicht bis unter die Leiste.
        .background(Color(nsColor: .underPageBackgroundColor)).clipped()
        .onChange(of: design.leaf) { old, new in
            guard let new else { return }
            // Nur beim Blättern Seite für Seite bewegt sich etwas, der Schieber springt.
            if !still, let old, abs(new - old) == 1 { withAnimation(.easeInOut(duration: 0.55)) { position = Double(new) } } else { position = Double(new) }
        }
    }
}
