import SwiftUI

// Schreiben direkt auf der Buchseite und rechts im Feld, beides mit Rechtschreibprüfung.

/// Ein Textfeld von macOS. Falsch geschriebene Wörter werden rot unterstrichen, ein Rechtsklick zeigt Vorschläge.
final class WritingView: NSTextView {
    var escape: () -> Void = {}
    var focused: (Bool) -> Void = { _ in }
    /// Beim Erscheinen gleich schreiben können.
    var eager = false
    /// Baut die Ansicht auf. Das Nachschlagen übernimmt macOS auf diesem Mac.
    static func make() -> WritingView {
        let view = WritingView(frame: .zero)
        view.isRichText = false; view.importsGraphics = false; view.allowsUndo = true; view.drawsBackground = false
        view.textContainerInset = .zero; view.textContainer?.lineFragmentPadding = 0; view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false; view.maxSize = NSSize(width: 1e6, height: 1e6)
        view.isContinuousSpellCheckingEnabled = true
        // Nur anzeigen, nie von selbst ändern: Ortsnamen wie „Hovden“ sollen stehen bleiben.
        view.isAutomaticSpellingCorrectionEnabled = false; view.isAutomaticTextReplacementEnabled = false; view.isGrammarCheckingEnabled = false
        return view
    }
    override func cancelOperation(_ sender: Any?) { escape() }
    // Escape würde sonst Wortvorschläge öffnen.
    override func complete(_ sender: Any?) { escape() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard eager, window != nil else { return }
        eager = false
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self); self.setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
        }
    }
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { focused(true) }; return ok }
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); if ok { focused(false) }; return ok }
}

final class WritingCoordinator: NSObject, NSTextViewDelegate {
    var change: (String) -> Void = { _ in }
    /// Das zuletzt gesetzte Aussehen.
    var look: BookText?
    /// Tab springt ins nächste Feld, statt einen Abstand zu schreiben.
    var tabs = false
    func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
        guard tabs else { return false }
        if command == #selector(NSResponder.insertTab(_:)) { view.window?.selectNextKeyView(view); return true }
        if command == #selector(NSResponder.insertBacktab(_:)) { view.window?.selectPreviousKeyView(view); return true }
        return false
    }
    func textDidChange(_ note: Notification) { if let view = note.object as? NSTextView { change(view.string) } }
}

/// Das Schreibfeld in der Leiste rechts.
struct WritingField: NSViewRepresentable {
    @Binding var text: String
    var focused: (Bool) -> Void = { _ in }, escape: () -> Void = {}
    var name = "Text schreiben", tabs = false, eager = false
    func makeCoordinator() -> WritingCoordinator { WritingCoordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let area = NSScrollView(), view = WritingView.make()
        view.font = .preferredFont(forTextStyle: .body); view.textColor = .labelColor; view.textContainerInset = NSSize(width: 4, height: 4)
        view.autoresizingMask = [.width]; view.delegate = context.coordinator; view.string = text; view.eager = eager
        view.setAccessibilityLabel(name); context.coordinator.tabs = tabs
        area.documentView = view; area.hasVerticalScroller = true; area.autohidesScrollers = true; area.drawsBackground = false; area.borderType = .noBorder
        return area
    }
    func updateNSView(_ area: NSScrollView, context: Context) {
        guard let view = area.documentView as? WritingView else { return }
        context.coordinator.change = { text = $0 }; view.escape = escape
        view.focused = { on in DispatchQueue.main.async { focused(on) } }
        // Während ein Akzent halb getippt ist, darf sich nichts ändern.
        if view.string != text, !view.hasMarkedText() { view.string = text }
    }
}

/// Das Schreibfeld auf der Seite. Es rechnet in Punkt wie der Druck und wird als Ganzes vergrößert, damit die Zeilen an denselben Stellen umbrechen.
struct PageWriting: NSViewRepresentable {
    let text: BookText, size: CGSize
    let change: (String) -> Void, done: () -> Void, gone: () -> Void
    final class Holder: NSView {
        let view = WritingView.make()
        var points = CGSize.zero { didSet { if points != oldValue { fit() } } }
        var gone: () -> Void = {}
        override var isFlipped: Bool { true }
        override init(frame: NSRect) { super.init(frame: frame); addSubview(view) }
        required init?(coder: NSCoder) { nil }
        override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); fit() }
        private func fit() {
            guard points.width > 0, points.height > 0, frame.width > 0, frame.height > 0 else { return }
            setBoundsSize(points); view.minSize = points; view.frame = CGRect(origin: .zero, size: points)
        }
    }
    func makeCoordinator() -> WritingCoordinator { WritingCoordinator() }
    func makeNSView(context: Context) -> Holder {
        let holder = Holder(), view = holder.view
        view.string = text.text; view.eager = true; view.delegate = context.coordinator
        view.setAccessibilityLabel("Text auf der Seite schreiben")
        return holder
    }
    func updateNSView(_ holder: Holder, context: Context) {
        let view = holder.view
        context.coordinator.change = change; holder.gone = gone; view.escape = done
        // Klickst du woanders hin, ist das Schreiben auf der Seite beendet.
        view.focused = { on in if !on { DispatchQueue.main.async { done() } } }
        holder.points = size
        guard !view.hasMarkedText() else { return }
        if view.string != text.text { view.string = text.text }
        let look = text.look
        var bare = text; bare.text = ""; bare.x = 0; bare.y = 0; bare.width = 0
        if context.coordinator.look != bare {
            context.coordinator.look = bare
            view.textStorage?.setAttributes(look, range: NSRange(location: 0, length: (view.string as NSString).length))
            view.typingAttributes = look; view.insertionPointColor = look[.foregroundColor] as? NSColor ?? .black
        }
    }
    static func dismantleNSView(_ holder: Holder, coordinator: WritingCoordinator) {
        holder.view.focused = { _ in }; let gone = holder.gone
        DispatchQueue.main.async { gone() }
    }
}
