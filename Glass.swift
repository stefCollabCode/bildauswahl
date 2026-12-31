import SwiftUI

// Liquid Glass an einer Stelle: schwebende Flächen für Bedienelemente über dem Inhalt.
// Glas bekommt nur, was bedient wird oder kurz etwas meldet. Fotos, Seiten und Karten bleiben ohne Glas, und Glas liegt nie auf Glas.
// Transparenz und Kontrast aus den Systemeinstellungen beachtet das System dabei selbst. Vor macOS 26 steht dort das bisherige Material.

enum Glass {
    /// Ecken der großen Flächen und ihr Abstand zum Fensterrand.
    static let corner = 18.0, gap = 8.0
}

extension View {
    /// Legt den Inhalt auf eine Glasfläche in dieser Form.
    @ViewBuilder func onGlass(_ shape: some InsettableShape) -> some View {
        if #available(macOS 26, *) { glassEffect(.regular, in: shape) }
        else {
            background(.regularMaterial, in: shape).overlay { shape.strokeBorder(.separator, lineWidth: 0.5).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        }
    }
    /// Große Fläche wie die Einstellungen rechts oder die Leiste unter dem Buch. Was darin rollt, endet an den runden Ecken.
    func glassPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: Glass.corner, style: .continuous)
        return clipShape(shape).onGlass(shape)
    }
    /// Leiste am Rand, unter der der Inhalt weiterläuft. Das System blendet ihn dort weich aus.
    @ViewBuilder func floatingBar(_ edge: VerticalEdge, @ViewBuilder content: () -> some View) -> some View {
        if #available(macOS 26, *) { safeAreaBar(edge: edge, spacing: 0, content: content) }
        else if edge == .top { safeAreaInset(edge: edge, spacing: 0) { content().background(.bar) } }
        else { safeAreaInset(edge: edge, spacing: 0, content: content) }
    }
    /// Klare Kante unter einer Leiste ohne eigene Fläche, damit ihre Beschriftungen über Fotos und Karten lesbar bleiben.
    @ViewBuilder func clearTopEdge() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.hard, for: .top) } else { self }
    }
}

/// Fasst benachbarte Glasflächen zusammen, so zeichnet das System sie gemeinsam.
struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        if #available(macOS 26, *) { GlassEffectContainer(spacing: Glass.gap) { content } } else { content }
    }
}
