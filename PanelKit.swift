import AppKit
import SwiftUI

// Gemeinsame Bausteine der Einstellungen, damit sie überall gleich aussehen.

/// Eine Zeile mit Name links und Eingabe rechts. Alle Eingaben einer Leiste beginnen an derselben Stelle und sind gleich breit.
struct PanelRow<Control: View>: View {
    static var column: Double { 148 }
    let title: String, width: Double, control: Control
    init(_ title: String, width: Double = Self.column, @ViewBuilder control: () -> Control) { self.title = title; self.width = width; self.control = control() }
    var body: some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, alignment: .leading)
            control.labelsHidden().frame(width: width, alignment: .leading)
        }
    }
}

// Aufbau jeder Leiste: Bereiche mit Überschrift, getrennt durch einen Strich. Darin graue Zwischentitel, ganz unten Hinweise.
// Einstellungen zur Schrift stehen immer in dieser Reihenfolge: Schriftart, Schriftgröße, Schriftstil, Ausrichtung, Lage, Textfarbe, Hintergrund.

/// Überschrift eines Bereichs.
struct PanelHead: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) }
}
/// Führt von einem einzelnen Foto oder Titel zurück zu den Einstellungen der ganzen Seite. Steht immer ganz oben.
struct PanelBack: View {
    let title: String, act: () -> Void
    var body: some View {
        Button(action: act) { HStack(spacing: 6) { Image(systemName: "chevron.left").font(.body.weight(.semibold)); Text(title).lineLimit(1); Spacer(minLength: 0) }.contentShape(Rectangle()) }.controlSize(.large)
    }
}
/// Zwischentitel in einem Bereich.
struct PanelPart: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).font(.callout).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader) }
}
/// Kleiner Hinweis, als Warnung orange.
struct PanelNote: View {
    let text: String, warn: Bool
    init(_ text: String, warn: Bool = false) { self.text = text; self.warn = warn }
    var body: some View { Text(text).font(.caption).foregroundStyle(warn ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true) }
}

/// Auswahl einer Schriftgröße.
struct SizeRow: View {
    let sizes: [Double], points: Double, choose: (Double) -> Void
    var body: some View {
        PanelRow("Schriftgröße") { PanelMenu(options: Set(sizes + [points]).sorted().map { ($0, "\(Int($0.rounded())) pt") }, chosen: points, name: "Schriftgröße", choose: choose) }
    }
}

/// Aufklappmenü, das die ganze Spalte füllt.
struct PanelMenu<Value: Hashable>: View {
    let options: [(Value, String)], chosen: Value, name: String, choose: (Value) -> Void
    var body: some View {
        PopUp(name: name, entries: options.map { value, title in PopUp.Entry(title: title, on: value == chosen) { if value != chosen { choose(value) } } })
    }
}
/// Aufklappmenü von macOS. Das von SwiftUI wird nur so breit wie sein Text, dieses füllt die Spalte.
struct PopUp: NSViewRepresentable {
    struct Entry {
        var title: String, on = false, children: [Entry] = [], divider = false
        var act: () -> Void = {}
        static var line: Entry { Entry(title: "", divider: true) }
        var key: String { "\(title)|\(on)|\(divider)|" + children.map(\.key).joined(separator: ",") }
    }
    let name: String, entries: [Entry]
    @MainActor final class Target: NSObject {
        var entries = [Entry](), key = ""
        weak var button: NSPopUpButton?
        func settle() { if let button, let i = entries.firstIndex(where: \.on), button.indexOfSelectedItem != i { button.selectItem(at: i) } }
        @objc func pick(_ item: NSMenuItem) {
            guard var at = item.representedObject as? [Int], !at.isEmpty else { return }
            var entry = entries[at.removeFirst()]; for i in at { entry = entry.children[i] }
            entry.act()
            // Nach einem Befehl wie „Stile verwalten …“ steht wieder die gültige Auswahl da.
            DispatchQueue.main.async { [self] in settle() }
        }
        func menu(_ list: [Entry], _ path: [Int]) -> NSMenu {
            let menu = NSMenu(); menu.autoenablesItems = false
            for (i, e) in list.enumerated() {
                if e.divider { menu.addItem(.separator()); continue }
                let item = NSMenuItem(title: e.title, action: #selector(pick), keyEquivalent: ""); item.target = self; item.representedObject = path + [i]; item.state = e.on ? .on : .off
                if !e.children.isEmpty { item.action = nil; item.submenu = self.menu(e.children, path + [i]) }
                menu.addItem(item)
            }
            return menu
        }
    }
    func makeCoordinator() -> Target { Target() }
    func makeNSView(context: Context) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: false); b.setContentHuggingPriority(.defaultLow, for: .horizontal); b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (b.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle
        return b
    }
    func updateNSView(_ b: NSPopUpButton, context: Context) {
        let target = context.coordinator, key = entries.map(\.key).joined(separator: ";"); target.entries = entries; target.button = b
        if key != target.key { target.key = key; b.menu = target.menu(entries, []) }
        target.settle()
        b.isEnabled = context.environment.isEnabled; b.setAccessibilityLabel(name)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? { CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: nsView.intrinsicContentSize.height) }
}
/// Umschalter von macOS mit gleich breiten Teilen über die ganze Spalte.
struct Segments<Value: Equatable>: NSViewRepresentable {
    let name: String, options: [(value: Value, title: String, icon: String?)], chosen: Value, choose: (Value) -> Void
    @MainActor final class Target: NSObject {
        var act: (Int) -> Void = { _ in }
        @objc func pick(_ s: NSSegmentedControl) { act(s.selectedSegment) }
    }
    func makeCoordinator() -> Target { Target() }
    func makeNSView(context: Context) -> NSSegmentedControl {
        let s = NSSegmentedControl(); s.segmentCount = options.count; s.trackingMode = .selectOne; s.segmentDistribution = .fillEqually
        for (i, o) in options.enumerated() {
            if let icon = o.icon { s.setImage(NSImage(systemSymbolName: icon, accessibilityDescription: o.title), forSegment: i); s.setToolTip(o.title, forSegment: i) } else { s.setLabel(o.title, forSegment: i) }
        }
        s.target = context.coordinator; s.action = #selector(Target.pick); s.setAccessibilityLabel(name)
        s.setContentHuggingPriority(.defaultLow, for: .horizontal); s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return s
    }
    func updateNSView(_ s: NSSegmentedControl, context: Context) {
        context.coordinator.act = { i in if options.indices.contains(i) { choose(options[i].value) } }
        s.selectedSegment = options.firstIndex { $0.value == chosen } ?? -1; s.isEnabled = context.environment.isEnabled
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? { CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: nsView.intrinsicContentSize.height) }
}
struct PanelMenuLabel: View {
    let title: String
    var body: some View {
        HStack(spacing: 5) { Text(title).lineLimit(1).truncationMode(.middle); Spacer(minLength: 2); Image(systemName: "chevron.up.chevron.down").font(.caption2) }.frame(maxWidth: .infinity)
    }
}

/// Fett und kursiv.
struct TraitRow: View {
    @Binding var bold: Bool
    @Binding var italic: Bool
    var name = "Text"
    var body: some View {
        PanelRow("Schriftstil") {
            HStack(spacing: 6) {
                Toggle(isOn: $bold) { Image(systemName: "bold").frame(maxWidth: .infinity) }.help("Fett").accessibilityLabel(name + " fett")
                Toggle(isOn: $italic) { Image(systemName: "italic").frame(maxWidth: .infinity) }.help("Kursiv, falls die Schrift das hat").accessibilityLabel(name + " kursiv")
            }.toggleStyle(.button)
        }
    }
}
struct AlignRow: View {
    let align: BookText.Align, choose: (BookText.Align) -> Void
    var body: some View {
        PanelRow("Ausrichtung") {
            Segments(name: "Ausrichtung", options: BookText.Align.allCases.map { ($0, $0.title, $0.icon) }, chosen: align, choose: choose)
        }
    }
}

/// Dieselben Farben für Texte, Ortsbeschriftung, Seiten und Cover.
enum Palette {
    static let colors: [(Int, String)] = [
        (0xFFFFFF, "Weiß"), (0xF7F1E5, "Creme"), (0xE8DCC8, "Sand"), (0xE5E7E9, "Hellgrau"), (0xD2DCCF, "Salbei"), (0xD5E1EA, "Himmelblau"), (0x77777C, "Grau"),
        (0xB98A2F, "Ocker"), (0x9C4A33, "Rostrot"), (0x3F5E4B, "Waldgrün"), (0x2F6B73, "Petrol"), (0x27435E, "Nachtblau"), (0x404040, "Anthrazit"), (0x262626, "Schwarz")]
    static func name(_ value: Int) -> String { colors.first { $0.0 == value }?.1 ?? "Eigene Farbe" }
}

/// Farbauswahl mit eigener Farbe.
struct ColorRows: View {
    let title: String
    /// nil heißt automatisch.
    let chosen: Int?
    /// Was die automatische Farbe gerade ist.
    var plain = 0x404040
    /// Was ohne gewählte Farbe dasteht.
    var blank = "Automatisch"
    /// Zurück zur automatischen Farbe, wo es eine gibt.
    var reset: (() -> Void)?
    /// `live` ist wahr, solange im Farbwähler gezogen wird.
    let choose: (_ value: Int, _ live: Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title); Spacer()
                Text(chosen.map(Palette.name) ?? blank).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 7), alignment: .leading, spacing: 6) {
                ForEach(Palette.colors, id: \.0) { value, name in
                    Button { choose(value, false) } label: {
                        Circle().fill(Color(cgColor: BookText.color(value))).frame(width: 20, height: 20)
                            .overlay { Circle().strokeBorder(.gray.opacity(0.5), lineWidth: 1) }
                            .padding(3).overlay { if chosen == value { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                    }.buttonStyle(.plain).help(name).accessibilityLabel(title + ": " + name).accessibilityAddTraits(chosen == value ? .isSelected : [])
                }
            }.padding(.leading, -3)
            PanelRow("Eigene Farbe") {
                HStack {
                    ColorPicker("Eigene Farbe", selection: Binding(get: { Color(cgColor: BookText.color(chosen ?? plain)) }, set: { if let v = BookPaper.value($0), v != chosen ?? plain { choose(v, true) } }), supportsOpacity: false)
                    if let reset, chosen != nil { Spacer(minLength: 0); Button("Automatisch", action: reset).controlSize(.small).help("Die App wählt eine gut lesbare Farbe") }
                }
            }
        }
    }
}
