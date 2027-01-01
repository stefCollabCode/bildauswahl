import SwiftUI

// Leiste mit kleinen Seitenbildern unter dem Buch: das ganze Buch auf einen Blick, ein Klick springt hin, Ziehen verschiebt eine Doppelseite.

/// Eine Seite klein, als Vorschlag oder in der Leiste. Zeigt, was gedruckt wird, und nimmt keine Klicks an.
struct SmallPage: View {
    @ObservedObject var design: BookDesign
    let sheet: BookSheet, width: Double
    var body: some View {
        BookPageView(design: design, sheet: sheet, width: width).environment(\.bookPlain, true).environment(\.bookSmall, true).allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct SmallCover: View {
    @ObservedObject var design: BookDesign
    let cover: BookCover, shape: CoverShape, width: Double
    /// Ohne eigenen Titel steht ein Beispiel da, damit seine Stelle zu sehen ist.
    var sample = false
    var body: some View {
        var shown = cover
        if sample, cover.title.isEmpty, cover.subtitle.isEmpty { shown.title = "Titel" }
        return CoverView(design: design, cover: shown, shape: shape, width: width).environment(\.bookPlain, true).environment(\.bookSmall, true).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Wo die Doppelseiten in der Leiste liegen. Gezählt wird ab 0: Seite 1 liegt allein, danach immer zwei.
struct StripGrid: Equatable {
    /// Breite einer Seite und des ganzen Covers, ohne Cover 0.
    var page = 56.0, cover = 0.0
    var pages = 0
    static let high = 44.0, gap = 14.0, edge = 14.0
    /// Anzahl der Doppelseiten samt der ersten Seite, die allein liegt.
    var spreads: Int { pages == 0 ? 0 : pages/2 + 1 }
    func wide(_ n: Int) -> Double { n == 0 || 2*n >= pages ? page : page*2 + 1 }
    func left(_ n: Int) -> Double { Self.edge + (cover > 0 ? cover + Self.gap : 0) + (n == 0 ? 0 : page + Self.gap + Double(n - 1)*(page*2 + 1 + Self.gap)) }
    /// Nur ganze Doppelseiten lassen sich hier greifen. So bleibt jede Seite links oder rechts, wo sie war.
    func spread(at x: Double) -> Int? { (1..<max(1, spreads)).first { 2*$0 < pages && x >= left($0) && x <= left($0) + wide($0) } }
    /// Die Lücke, die dem Zeiger am nächsten liegt: vor der Doppelseite `n`. nil, wenn sich nichts ändern würde.
    func goal(_ x: Double, from: Int) -> Int? {
        let last = (pages - 1)/2 + 1
        guard last > 1, let n = (1...last).min(by: { abs(left($0) - Self.gap/2 - x) < abs(left($1) - Self.gap/2 - x) }) else { return nil }
        return n == from || n == from + 1 ? nil : n
    }
}

struct BookStrip: View {
    @ObservedObject var design: BookDesign
    @ObservedObject var place: BookPlace
    /// Rollt das Buch zu dieser Seite.
    let show: (UUID) -> Void
    static let height = 82.0
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var held: Int?
    /// Zeiger beim Ziehen und Anfang der Seiten, beides im Fenster der Leiste.
    @State private var point = CGPoint.zero
    @State private var start = 0.0
    @State private var room = 0.0
    @GestureState private var dragging = false
    private var grid: StripGrid {
        let trim = design.format.trim, shape = design.book.cover == nil ? nil : design.shape
        return StripGrid(page: (StripGrid.high*trim.width/trim.height).rounded(), cover: shape.map { (StripGrid.high*$0.trim.width/$0.trim.height).rounded() } ?? 0, pages: design.book.pages.count)
    }
    private var goal: Int? { held.flatMap { abs(point.y - Self.height/2) < Self.height ? grid.goal(point.x - start, from: $0) : nil } }
    var body: some View {
        let grid = grid, spreads = design.spreads, now = place.page(design)
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: StripGrid.gap) {
                    if let cover = design.book.cover, let shape = design.shape {
                        cell(BookCover.id, now, "Cover", "Cover") { SmallCover(design: design, cover: cover, shape: shape, width: grid.cover) }.id(-1)
                    }
                    ForEach(spreads.indices, id: \.self) { n in
                        HStack(alignment: .top, spacing: 1) {
                            ForEach(spreads[n].compactMap { $0 }) { sheet in
                                let i = design.book.pages.firstIndex { $0.id == sheet.id } ?? 0
                                cell(sheet.id, now, "\(i + 1)", "Seite \(i + 1)") { SmallPage(design: design, sheet: sheet, width: grid.page) }
                            }
                        }.opacity(held == n ? 0.35 : 1).id(n)
                    }
                }
                .padding(.horizontal, StripGrid.edge).padding(.top, 9).frame(height: Self.height, alignment: .top)
                .overlay(alignment: .topLeading) {
                    if let goal { Capsule().fill(Color.accentColor).frame(width: 4, height: StripGrid.high + 8).offset(x: grid.left(goal) - StripGrid.gap/2 - 2, y: 5).allowsHitTesting(false) }
                }
                .contentShape(Rectangle())
                .onGeometryChange(for: Double.self) { $0.frame(in: .named("strip")).minX } action: { start = $0 }
                // An der ganzen Leiste, nicht an der Seite: Beim Rollen verschwindet die gezogene Seite, das Ziehen geht weiter.
                .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("strip")).updating($dragging) { _, on, _ in on = true }
                    .onChanged { value in
                        if held == nil { held = grid.spread(at: value.startLocation.x - start) }
                        point = value.location
                    }
                    .onEnded { value in
                        point = value.location
                        if let held, let goal, let ids = pair(held) { design.move(ids, before: goal*2 - 1) }
                        held = nil
                    })
            }
            .coordinateSpace(name: "strip").onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
            .overlay(alignment: .topLeading) { if let held, let ids = pair(held) {
                HStack(spacing: 1) { ForEach(design.book.pages.filter { ids.contains($0.id) }) { SmallPage(design: design, sheet: $0, width: grid.page) } }
                    .fixedSize().shadow(radius: 5).position(point).allowsHitTesting(false)
            } }
            .onAppear { if let n = number(now) { DispatchQueue.main.async { reader.scrollTo(n, anchor: .center) } } }
            // Erst wenn das Buch kurz ruht. Rollte die Leiste bei jeder Seite mit, würde das Scrollen ruckeln.
            .task(id: now) {
                try? await Task.sleep(for: .seconds(0.15))
                guard !Task.isCancelled, held == nil, let n = number(now) else { return }
                withAnimation(reducedMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo(n) }
            }
            // Nah am Rand rollt die Leiste weiter, solange gezogen wird.
            .task(id: held) {
                guard held != nil else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(0.22))
                    guard !Task.isCancelled, held != nil, goal != nil || held != nil, abs(point.y - Self.height/2) < Self.height else { continue }
                    let step = point.x < 44 ? -1 : point.x > room - 44 ? 1 : 0
                    guard step != 0 else { continue }
                    let edge = (step < 0 ? 0 : room) - start
                    guard let n = (0..<grid.spreads).min(by: { abs(grid.left($0) + grid.wide($0)/2 - edge) < abs(grid.left($1) + grid.wide($1)/2 - edge) }) else { continue }
                    withAnimation(.linear(duration: 0.2)) { reader.scrollTo(min(grid.spreads - 1, max(0, n + step)), anchor: step < 0 ? .leading : .trailing) }
                }
            }
        }
        .frame(height: Self.height).onChange(of: dragging) { _, on in if !on { held = nil } }
        .accessibilityElement(children: .contain).accessibilityLabel("Alle Seiten")
    }
    private func pair(_ n: Int) -> [UUID]? {
        let ids = design.spreads.indices.contains(n) ? design.spreads[n].compactMap { $0?.id } : []
        return ids.count == 2 ? ids : nil
    }
    private func number(_ page: UUID?) -> Int? {
        page == BookCover.id ? design.book.cover == nil ? nil : -1 : design.book.pages.firstIndex { $0.id == page }.map { ($0 + 1)/2 }
    }
    private func cell(_ id: UUID, _ now: UUID?, _ title: String, _ name: String, @ViewBuilder _ picture: () -> some View) -> some View {
        let on = id == now
        return VStack(spacing: 3) {
            picture().overlay { Rectangle().strokeBorder(on ? Color.accentColor : .gray.opacity(0.45), lineWidth: on ? 2.5 : 0.5) }
            Text(title).font(.caption.weight(on ? .semibold : .regular)).monospacedDigit().foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)).lineLimit(1).fixedSize()
        }
        .contentShape(Rectangle())
        .onTapGesture { go(id) }.help(id == BookCover.id ? "Zum Cover" : "Zu \(name). Ziehen verschiebt die ganze Doppelseite.")
        .accessibilityElement(children: .ignore).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityLabel(name).accessibilityAction { go(id) }
    }
    private func go(_ id: UUID) {
        design.slot = nil; design.text = nil; design.swapping = nil; design.page = id; show(id)
    }
}
