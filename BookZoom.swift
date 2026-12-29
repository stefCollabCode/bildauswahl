import AppKit
import SwiftUI

// Zoom beim Bearbeiten des Fotobuchs, bedient wie in der Vorschau.

/// Merkt sich, welche Stelle beim Zoomen unter dem Mauszeiger stehen bleibt. Bewusst nicht beobachtet, damit nichts neu gezeichnet wird.
@MainActor final class BookZoom {
    /// Breite einer Seite in Punkten.
    static let least = 110.0, most = 1600.0
    /// Rand um alle Seiten.
    static let edge = 24.0
    private struct Hold { let page: UUID, u: Double, v: Double, at: CGPoint; var until: Date }
    private var hold: Hold?
    weak var pad: Pad?
    var width = 300.0, resize: (Double) -> Void = { _ in }
    /// Lage der Seiten und des sichtbaren Bereichs, beides im Koordinatensystem „book“.
    private(set) var pages = [UUID: CGRect]()
    var visible = CGRect.zero
    /// Welche Ansicht eine Seite gerade zeigt. Verschwundene Ansichten melden sonst noch ihre alte Lage.
    private var shown = [UUID: UUID]()

    static func keep(_ width: Double) -> Double { min(most, max(least, width)) }
    /// Eine Doppelseite, so groß wie sie ganz ins Fenster passt. `ratio` ist Breite durch Höhe einer Seite.
    static func fit(_ size: CGSize, ratio: Double) -> Double { keep(min((size.width - 2*edge - 2)/2, (size.height - 2*edge - 20)*ratio)) }

    private func distance(_ r: CGRect, _ p: CGPoint) -> Double { hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)) }
    /// `at` liegt im Koordinatensystem „book“.
    func scale(_ factor: Double, at p: CGPoint) {
        let next = Self.keep(width*factor)
        guard abs(next - width) > 0.01 else { return }
        if let h = hold, h.until > Date(), hypot(h.at.x - p.x, h.at.y - p.y) < 2 { hold?.until = Date().addingTimeInterval(0.5) }
        else if let (page, r) = pages.min(by: { distance($0.value, p) < distance($1.value, p) }), r.width > 0, r.height > 0 {
            hold = Hold(page: page, u: (p.x - r.minX)/r.width, v: (p.y - r.minY)/r.height, at: p, until: Date().addingTimeInterval(0.5))
        }
        apply(next)
    }
    /// Zoomt und rückt eine Stelle der Seite in die Mitte.
    func center(_ page: UUID, u: Double, v: Double, width next: Double) {
        hold = Hold(page: page, u: u, v: v, at: CGPoint(x: visible.midX, y: visible.midY), until: Date().addingTimeInterval(0.5))
        apply(next)
    }
    private func apply(_ next: Double) {
        width = next; resize(next)
        // Die neue Größe steht oft erst nach dem nächsten Zeichnen fest, deshalb wird danach noch einmal nachgerückt.
        for wait in [0.0, 0.05, 0.15] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.settle() } }
    }
    func appeared(_ page: UUID, by view: UUID, _ frame: CGRect) { shown[page] = view; moved(page, by: view, frame) }
    func moved(_ page: UUID, by view: UUID, _ frame: CGRect) {
        guard shown[page] == view else { return }
        pages[page] = frame; if hold?.page == page { settle() }
    }
    func gone(_ page: UUID, by view: UUID) { if shown[page] == view { shown[page] = nil; pages[page] = nil } }
    private func settle() {
        guard let h = hold, h.until > Date(), let r = pages[h.page] else { return }
        let dx = r.minX + h.u*r.width - h.at.x, dy = r.minY + h.v*r.height - h.at.y
        if abs(dx) > 0.5 || abs(dy) > 0.5 { pad?.scroll(dx, dy) }
    }
    /// Rückt das Buch waagerecht in die Mitte, falls es breiter ist als das Fenster.
    func middle() {
        for wait in [0.0, 0.05, 0.15] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.hold == nil, let pad = self.pad, let area = pad.enclosingScrollView else { return }
            pad.scroll(pad.convert(CGPoint(x: pad.bounds.midX, y: 0), to: area).x - area.bounds.midX, 0)
        } }
    }
    /// Sobald man selbst scrollt, gilt die gemerkte Stelle nicht mehr.
    func release() { hold = nil }

    /// Liegt unsichtbar hinter den Seiten und fängt Spreizen und Scrollen mit ⌘ ab, bevor die Seiten sie sehen.
    final class Pad: NSView {
        weak var zoom: BookZoom?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            if window != nil { monitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { [weak self] e in self.map { $0.take(e) } ?? e } }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        /// nil heißt: verbraucht.
        func take(_ e: NSEvent) -> NSEvent? {
            guard let zoom, e.window === window, let area = enclosingScrollView else { return e }
            let p = area.convert(e.locationInWindow, from: nil)
            guard area.bounds.contains(p) else { return e }
            let at = CGPoint(x: zoom.visible.minX + p.x, y: zoom.visible.minY + (area.isFlipped ? p.y : area.bounds.height - p.y))
            if e.type == .magnify { zoom.scale(1 + e.magnification, at: at); return nil }
            guard e.modifierFlags.contains(.command) else { zoom.release(); return e }
            zoom.scale(exp(e.scrollingDeltaY*(e.hasPreciseScrollingDeltas ? 1 : 10)*0.005), at: at); return nil
        }
        func scroll(_ dx: Double, _ dy: Double) {
            guard let area = enclosingScrollView else { return }
            let clip = area.contentView; var next = clip.bounds; next.origin.x += dx; next.origin.y += clip.isFlipped ? dy : -dy
            clip.scroll(to: clip.constrainBoundsRect(next).origin); area.reflectScrolledClipView(clip)
        }
    }
}

struct BookZoomPad: NSViewRepresentable {
    let zoom: BookZoom
    func makeNSView(context: Context) -> BookZoom.Pad { let pad = BookZoom.Pad(); pad.zoom = zoom; zoom.pad = pad; return pad }
    func updateNSView(_ pad: BookZoom.Pad, context: Context) { pad.zoom = zoom; zoom.pad = pad }
    static func dismantleNSView(_ pad: BookZoom.Pad, coordinator: ()) { pad.stop() }
}

/// Meldet, wo eine Seite gerade liegt.
struct BookPlace: View {
    let zoom: BookZoom, page: UUID
    @State private var me = UUID()
    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .named("book"))
            Color.clear.onAppear { zoom.appeared(page, by: me, frame) }.onDisappear { zoom.gone(page, by: me) }.onChange(of: frame) { _, now in zoom.moved(page, by: me, now) }
        }
    }
}
