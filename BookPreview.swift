import SwiftUI

// Vorschau: das fertige Buch zum Durchblättern, ohne alles, was nur beim Gestalten hilft.

private struct BookPlainKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Seiten nur so zeigen, wie sie gedruckt werden: ohne Warnungen, Platzhalter und Hilfslinien.
    var bookPlain: Bool { get { self[BookPlainKey.self] } set { self[BookPlainKey.self] = newValue } }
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
        page = nil; slot = nil; swapping = nil; leaf = at ?? 0
    }
    /// Zurück zum Bearbeiten, und zwar auf der Seite, die gerade zu sehen war.
    func endPreview() {
        guard let leaf else { return }
        let leaves = BookLeaf.all(self)
        self.leaf = nil; page = leaves.isEmpty ? nil : leaves[min(leaf, leaves.count - 1)].home
    }
    func turn(_ n: Int) { if let leaf { turn(to: leaf + n) } }
    func turn(to n: Int) { if leaf != nil { leaf = min(max(0, BookLeaf.all(self).count - 1), max(0, n)) } }
}

/// Umriss einer Seite im gebundenen Buch: Zur Bindung hin senkt sich das Papier etwas ab.
struct BoundPage: Shape {
    let right: Bool
    func path(in r: CGRect) -> Path {
        let dip = r.height*0.009, reach = r.width*0.14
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
    var animatableData: Double { get { position } set { position = newValue } }

    private var height: Double { width*design.format.trim.height/design.format.trim.width }
    private var last: Double { Double(leaves.count - 1) }
    private var opens: Bool { leaves.first.map { $0.left == nil } ?? false }
    private var closes: Bool { leaves.last.map { $0.right == nil } ?? false }
    /// So weit steht der feste Einband über die Seiten hinaus.
    private var rim: Double { width*0.013 }
    /// Dicke aller Seiten zusammen, ein dickes Buch hat einen höheren Stapel.
    private var block: Double { width*min(0.032, 0.014 + Double(design.book.pages.count)*0.00015) }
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
                side(leaves[n].left, n, right: false)
                side(leaves[n].right, n, right: true)
            }
        }
        .frame(width: width*2, height: height, alignment: .topLeading)
        .offset(x: shift).environment(\.bookPlain, true).environment(\.colorScheme, .light)
    }

    /// Einbanddeckel von innen und darauf der Stapel der übrigen Seiten.
    private func under(right: Bool) -> some View {
        let thick = stack(right: right), size = CGSize(width: width + rim + thick, height: height + 2*rim + block*0.5)
        return ZStack(alignment: right ? .topLeading : .topTrailing) {
            board(right: right, size).shadow(color: .black.opacity(0.35), radius: width*0.022, y: width*0.012)
            Canvas { g, area in
                let step = 1.5, count = Int(thick/step)
                guard count > 0 else { return }
                for i in stride(from: count, through: 1, by: -1) {
                    let out = Double(i)*step, page = CGRect(x: right ? 0 : area.width - width - out, y: out*0.4, width: width + out, height: height)
                    let path = BoundPage(right: right).path(in: page)
                    g.fill(path, with: .color(Color(white: i % 2 == 0 ? 0.97 : 0.88)))
                    g.stroke(path, with: .color(.black.opacity(0.13)), lineWidth: 0.4)
                }
            }.frame(width: size.width, height: size.height - rim).offset(y: rim)
        }
        .frame(width: size.width, height: size.height)
        .offset(x: right ? width : width - size.width, y: -rim).accessibilityHidden(true)
    }
    /// Innen ist der Bezug des Covers um die Kante geschlagen, deshalb zeigt der Rand das gespiegelte Cover.
    private func board(right: Bool, _ size: CGSize) -> some View {
        ZStack {
            Color(white: 0.7)
            cover(front: !right, size).scaleEffect(x: -1)
            LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .black.opacity(0.14), location: 0.03)], startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
        }.frame(width: size.width, height: size.height).clipShape(corners(right: right))
    }
    private func corners(right: Bool) -> UnevenRoundedRectangle {
        let r = width*0.006
        return UnevenRoundedRectangle(topLeadingRadius: right ? 0 : r, bottomLeadingRadius: right ? 0 : r, bottomTrailingRadius: right ? r : 0, topTrailingRadius: right ? r : 0)
    }

    @ViewBuilder private func side(_ face: BookLeaf.Side?, _ n: Int, right: Bool) -> some View {
        if let face {
            let share = Self.share(position, n, right: right), turning = share > 0 && share < 1
            // Beim Auf- und Zuklappen dreht sich der ganze Deckel mit der Innenseite.
            let lid = turning && (right ? closes && n == leaves.count - 2 && position > last - 1 : opens && n == 1 && position < 1)
            leaf(face, right: right, lid: lid)
                .overlay { Color.black.opacity(turning ? 0.25*(1 - share) : 0).padding(.vertical, isCover(face) || lid ? -rim : 0).clipShape(BoundPage(right: right)) }
                .shadow(color: .black.opacity(turning ? 0.35 : 0), radius: width*0.02)
                .rotation3DEffect(.radians((right ? -1 : 1)*acos(min(1, max(0, share)))), axis: (x: 0, y: 1, z: 0), anchor: right ? .leading : .trailing, perspective: 0.15)
                .offset(x: right ? width : 0).opacity(share > 0 ? 1 : 0).zIndex(turning || isCover(face) ? 1 : 0)
                .accessibilityHidden(share < 1)
        }
    }
    private func isCover(_ face: BookLeaf.Side) -> Bool {
        switch face { case .front, .back: return true; default: return false }
    }
    @ViewBuilder private func leaf(_ face: BookLeaf.Side, right: Bool, lid: Bool) -> some View {
        let size = CGSize(width: width + rim, height: height + 2*rim)
        if isCover(face) {
            cover(front: right, size).overlay { joint(right: right) }.clipShape(corners(right: right))
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                .frame(width: width, height: height, alignment: right ? .leading : .trailing)
        } else {
            page(face).frame(width: width, height: height).overlay { curve(right: right) }.clipShape(BoundPage(right: right))
                .background(alignment: right ? .leading : .trailing) { if lid { board(right: right, size) } }
        }
    }
    @ViewBuilder private func page(_ face: BookLeaf.Side) -> some View {
        if case .page(let sheet) = face { BookPageView(design: design, sheet: sheet, width: width) } else { Color(white: 0.95) }
    }
    /// Licht und Schatten der gewölbten Seite: dunkel in der Bindung, auf der Wölbung am hellsten.
    private func curve(right: Bool) -> some View {
        LinearGradient(stops: [.init(color: .black.opacity(right ? 0.42 : 0.5), location: 0), .init(color: .black.opacity(right ? 0.2 : 0.27), location: 0.018), .init(color: .black.opacity(right ? 0.09 : 0.14), location: 0.05),
                               .init(color: .black.opacity(right ? 0.03 : 0.06), location: 0.11), .init(color: .clear, location: 0.2), .init(color: .clear, location: 0.8), .init(color: .black.opacity(0.045), location: 1)],
                       startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
    }
    /// Gelenk des Einbands: die Rille neben dem Buchrücken, an der sich der Deckel öffnet.
    private func joint(right: Bool) -> some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.32), location: 0), .init(color: .white.opacity(0.12), location: 0.012), .init(color: .clear, location: 0.026), .init(color: .black.opacity(0.26), location: 0.038),
                               .init(color: .white.opacity(0.2), location: 0.05), .init(color: .clear, location: 0.065), .init(color: .clear, location: 1)],
                       startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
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
                let trim = design.format.trim, width = max(60, min((geo.size.width - 72)/2.09, (geo.size.height - 64)/1.05*trim.width/trim.height))
                ZStack {
                    OpenBook(design: design, leaves: leaves, width: width, position: min(position, Double(last))).allowsHitTesting(false)
                    HStack(spacing: 0) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { design.turn(-1) }
                        Color.clear.contentShape(Rectangle()).onTapGesture { design.turn(1) }
                    }.accessibilityHidden(true)
                }.frame(width: geo.size.width, height: geo.size.height)
            }.background(Color(nsColor: .underPageBackgroundColor)).clipped()
            Divider()
            HStack(spacing: 12) {
                Button { design.turn(-1) } label: { Image(systemName: "chevron.left") }.disabled(at == 0).help("Zurückblättern (Pfeil links)").accessibilityLabel("Zurückblättern")
                Slider(value: Binding(get: { Double(at) }, set: { let n = Int($0.rounded()); if n != at { design.turn(to: n) } }), in: 0...Double(max(1, last)))
                    .disabled(last == 0).frame(maxWidth: 420).accessibilityLabel("Stelle im Buch").accessibilityValue(leaves.isEmpty ? "" : leaves[at].title)
                Button { design.turn(1) } label: { Image(systemName: "chevron.right") }.disabled(at == last).help("Weiterblättern (Pfeil rechts)").accessibilityLabel("Weiterblättern")
                Text(leaves.isEmpty ? "" : leaves[at].title).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 170, alignment: .leading)
            }.padding(.horizontal, 16).frame(height: 44).frame(maxWidth: .infinity)
        }
        .onChange(of: design.leaf) { old, new in
            guard let new else { return }
            // Nur beim Blättern Seite für Seite bewegt sich etwas, der Schieber springt.
            if !still, let old, abs(new - old) == 1 { withAnimation(.easeInOut(duration: 0.55)) { position = Double(new) } } else { position = Double(new) }
        }
    }
}
