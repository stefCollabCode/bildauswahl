import SwiftUI

// Schreiben direkt auf der Buchseite und rechts im Feld, beides mit Rechtschreibprüfung.

/// Ein Textfeld von macOS. Falsch geschriebene Wörter werden rot unterstrichen, ein Rechtsklick zeigt Vorschläge.
final class WritingView: NSTextView {
    var escape: () -> Void = {}
    var focused: (Bool) -> Void = { _ in }
    /// Beim Erscheinen gleich schreiben können.
    var eager = false
    /// Wo der Cursor dann steht. Ohne Angabe am Ende.
    var start: (WritingView) -> Int? = { _ in nil }
    /// Übernimmt einen Text, der sich außerhalb geändert hat. Der Cursor bleibt dabei an seiner Stelle im Text.
    func take(_ new: String) {
        guard string != new else { return }
        let a = string as NSString, b = new as NSString, old = selectedRange()
        var head = 0; while head < min(a.length, b.length), a.character(at: head) == b.character(at: head) { head += 1 }
        var tail = 0; while tail < min(a.length, b.length) - head, a.character(at: a.length - 1 - tail) == b.character(at: b.length - 1 - tail) { tail += 1 }
        // Vor dem Einsetzen rechnen: `a` zeigt danach schon den neuen Text.
        func moved(_ i: Int) -> Int { i < head ? i : i >= a.length - tail ? i + b.length - a.length : min(i, b.length - tail) }
        let from = max(0, min(b.length, moved(old.location))), to = max(from, min(b.length, moved(NSMaxRange(old))))
        string = new; setSelectedRange(NSRange(location: from, length: to - from))
    }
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
            window.makeFirstResponder(self)
            let text = self.string as NSString, at = max(0, min(text.length, self.start(self) ?? text.length))
            // Nie mitten in ein Zeichen, das aus mehreren Teilen besteht.
            self.setSelectedRange(NSRange(location: at < text.length ? text.rangeOfComposedCharacterSequence(at: at).location : at, length: 0))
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
    var name = "Text schreiben", tabs = false, eager = false, caret: Int?
    func makeCoordinator() -> WritingCoordinator { WritingCoordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let area = NSScrollView(), view = WritingView.make()
        view.font = .preferredFont(forTextStyle: .body); view.textColor = .labelColor; view.textContainerInset = NSSize(width: 4, height: 4)
        view.autoresizingMask = [.width]; view.delegate = context.coordinator; view.string = text; view.eager = eager; view.start = { [caret] _ in caret }
        view.setAccessibilityLabel(name); context.coordinator.tabs = tabs
        area.documentView = view; area.hasVerticalScroller = true; area.autohidesScrollers = true; area.drawsBackground = false; area.borderType = .noBorder
        return area
    }
    func updateNSView(_ area: NSScrollView, context: Context) {
        guard let view = area.documentView as? WritingView else { return }
        context.coordinator.change = { text = $0 }; view.escape = escape
        view.focused = { on in DispatchQueue.main.async { focused(on) } }
        // Während ein Akzent halb getippt ist, darf sich nichts ändern.
        if !view.hasMarkedText() { view.take(text) }
    }
}

/// Das Schreibfeld auf der Seite. Es rechnet in Punkt wie der Druck und wird als Ganzes vergrößert, damit die Zeilen an denselben Stellen umbrechen.
struct PageWriting: NSViewRepresentable {
    let text: BookText, size: CGSize
    /// Die angeklickte Stelle in Punkt, dort steht zuerst der Cursor. Ohne sie am Ende.
    var start: CGPoint?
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
            guard points.width > 0, points.height > 0 else { return }
            view.minSize = points; view.frame = CGRect(origin: .zero, size: points)
            if frame.width > 0, frame.height > 0 { setBoundsSize(points) }
        }
    }
    func makeCoordinator() -> WritingCoordinator { WritingCoordinator() }
    func makeNSView(context: Context) -> Holder {
        let holder = Holder(), view = holder.view
        view.string = text.text; view.eager = true; view.start = { [start] view in start.map(view.characterIndexForInsertion) }; view.delegate = context.coordinator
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
        view.take(text.text)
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
