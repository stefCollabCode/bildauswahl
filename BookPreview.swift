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

/// Das aufgeschlagene Buch. `position` läuft beim Umblättern von einer Doppelseite zur nächsten, 3,5 ist mitten im Umblättern.
struct OpenBook: View, Animatable {
    @ObservedObject var design: BookDesign
    let leaves: [BookLeaf], width: Double
    var position: Double
    var animatableData: Double { get { position } set { position = newValue } }

    private var height: Double { width*design.format.trim.height/design.format.trim.width }
    /// Ein zugeklapptes Buch liegt in der Mitte und rückt beim Aufschlagen zur Seite.
    private var shift: Double {
        guard leaves.count > 1 else { return 0 }
        let last = Double(leaves.count - 1)
        if leaves[0].left == nil, position < 1 { return -width/2*(1 - position) }
        if leaves[leaves.count - 1].right == nil, position > last - 1 { return width/2*(position - last + 1) }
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
            ForEach(near, id: \.self) { n in
                side(leaves[n].left, n, right: false)
                side(leaves[n].right, n, right: true)
            }
        }
        .frame(width: width*2, height: height, alignment: .topLeading)
        .offset(x: shift).environment(\.bookPlain, true).environment(\.colorScheme, .light)
    }
    @ViewBuilder private func side(_ face: BookLeaf.Side?, _ n: Int, right: Bool) -> some View {
        if let face {
            let share = Self.share(position, n, right: right), turning = share > 0 && share < 1
            content(face).frame(width: width, height: height).clipped()
                .overlay { fold(face, right: right) }
                .overlay { Color.black.opacity(turning ? 0.28*(1 - share) : 0) }
                .shadow(color: .black.opacity(0.3), radius: turning ? 8 : 4, y: 2)
                .scaleEffect(x: max(share, 0.001), anchor: right ? .leading : .trailing)
                .offset(x: right ? width : 0).opacity(share > 0 ? 1 : 0).zIndex(turning ? 1 : 0)
                .accessibilityHidden(share < 1)
        }
    }
    /// Leichter Schatten am Falz, dort wölben sich die Seiten zur Bindung.
    private func fold(_ face: BookLeaf.Side, right: Bool) -> some View {
        var closed = false
        switch face { case .front, .back: closed = true; default: break }
        return LinearGradient(stops: [.init(color: .black.opacity(closed ? 0.12 : 0.2), location: 0), .init(color: .black.opacity(0.05), location: 0.03), .init(color: .clear, location: 0.08)],
                              startPoint: right ? .leading : .trailing, endPoint: right ? .trailing : .leading)
    }
    @ViewBuilder private func content(_ face: BookLeaf.Side) -> some View {
        switch face {
        case .page(let sheet): BookPageView(design: design, sheet: sheet, width: width)
        case .paper: Color(white: 0.95)
        case .front: cover(front: true)
        case .back: cover(front: false)
        }
    }
    @ViewBuilder private func cover(front: Bool) -> some View {
        if let cover = design.book.cover, let shape = design.shape {
            let part = front ? shape.front0 : shape.back0, scale = max(width/part.width, height/part.height)
            CoverView(design: design, cover: cover, shape: shape, width: shape.trim.width*scale)
                .offset(x: -(part.minX - shape.trim.minX)*scale - (part.width*scale - width)/2, y: -(part.height*scale - height)/2)
                .frame(width: width, height: height, alignment: .topLeading)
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
                let trim = design.format.trim, width = max(60, min((geo.size.width - 72)/2, (geo.size.height - 56)*trim.width/trim.height))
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
