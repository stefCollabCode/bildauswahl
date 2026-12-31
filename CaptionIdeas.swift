import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Vorschläge für Bildunterschriften aus dem, was auf dem Foto zu sehen ist.
// Das macht das Modell von Apple Intelligence auf diesem Mac, das Foto wird nicht verschickt. Es läuft im Hilfsprogramm helper/Describe.swift.

@MainActor final class CaptionIdeas: ObservableObject {
    static let shared = CaptionIdeas()
    enum Stop: Error, Equatable {
        /// Apple Intelligence ist aus, das Modell lädt noch, dieser Mac kann es nicht, zu diesem Foto gibt es keinen Vorschlag, etwas anderes ging schief.
        case off, loading, never, none, failed
        init(code: Int32) { self = switch code { case 3: .off; case 4: .loading; case 5: .never; case 6: .none; default: .failed } }
        var text: String {
            switch self {
            case .off: "Schalte in den Systemeinstellungen Apple Intelligence ein. Dann schlägt die App hier Texte vor."
            case .loading: "Dein Mac lädt Apple Intelligence noch. Versuch es später noch einmal."
            case .never: ""
            case .none: "Zu diesem Foto gibt es keinen Vorschlag."
            case .failed: "Das hat gerade nicht geklappt."
            }
        }
    }
    struct Key: Hashable {
        let url: URL, edit: PhotoEdit
        func hash(into h: inout Hasher) { h.combine(url) }
    }
    enum State: Equatable { case busy, ready([String]), stopped(Stop) }
    typealias Ask = @Sendable (_ photo: Data, _ old: [String]) async throws -> String

    @Published private(set) var states = [Key: State]()
    /// Falsch, wenn dieser Mac es nicht kann. Dann ist von den Vorschlägen nichts zu sehen.
    @Published private(set) var possible: Bool
    private var shown = [Key: [String]]()
    private let ask: Ask

    init(ask: Ask? = nil) {
        let helper = Self.helper
        possible = ask != nil || helper != nil
        self.ask = ask ?? { photo, old in
            guard let helper else { throw Stop.never }
            return try await Self.run(helper, photo, old)
        }
    }
    /// Das Hilfsprogramm braucht macOS 27 und einen Mac mit Apple Chip.
    nonisolated static var helper: URL? {
        #if arch(arm64)
        guard #available(macOS 27, *) else { return nil }
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Describe")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
        #else
        return nil
        #endif
    }

    /// Sucht Vorschläge, falls es noch keine gibt. Mit `more` andere als bisher.
    func find(_ key: Key, more: Bool = false) async {
        guard possible else { return }
        // Eine abgebrochene Suche zum selben Foto räumt noch auf.
        while states[key] == .busy { do { try await Task.sleep(for: .seconds(0.1)) } catch { return } }
        if case .ready = states[key], !more { return }
        let before = states[key]
        states[key] = .busy
        do {
            let url = key.url, edit = key.edit
            // Das Foto so, wie es im Buch steht, verkleinert und ohne Aufnahmedaten.
            let photo = await Loading.run(url) { preview(url, pixels: 1024).flatMap { Darkroom.render($0, edit) }.flatMap(Self.jpeg) }
            try Task.checkCancellation()
            guard let photo else { throw Stop.failed }
            let old = shown[key] ?? []; var ideas = Self.clean(try await ask(photo, Array(old.suffix(9))), without: old)
            try Task.checkCancellation()
            // Fällt dem Modell nichts Neues ein, geht es wieder von vorn los.
            if ideas.isEmpty { ideas = Array(old.prefix(3)); shown[key] = nil }
            guard !ideas.isEmpty else { throw Stop.none }
            shown[key] = (shown[key] ?? []) + ideas; states[key] = .ready(ideas)
        } catch {
            // Nicht mehr gebraucht: beim nächsten Mal von vorn.
            if Task.isCancelled { states[key] = before; return }
            let stop = error as? Stop ?? .failed
            if stop == .never { possible = false }
            states[key] = .stopped(stop)
        }
    }

    nonisolated static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(to) ? data as Data : nil
    }
    /// Eine Zeile je Vorschlag, ohne Nummer, Anführungszeichen und Schlusspunkt.
    nonisolated static func clean(_ answer: String, without old: [String] = []) -> [String] {
        var seen = Set(old.map { $0.lowercased() }), all = [String]()
        for line in answer.split(whereSeparator: \.isNewline) {
            var t = line.replacingOccurrences(of: #"^\s*([-–•*]|\d{1,2}[.)])\s+"#, with: "", options: .regularExpression)
            t = t.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"„“”»«*.;,"))
            guard let first = t.first, t.count <= 60, !t.hasSuffix(":") else { continue }
            t = first.uppercased() + t.dropFirst()
            if seen.insert(t.lowercased()).inserted { all.append(t) }
        }
        return Array(all.prefix(3))
    }
    /// Startet das Hilfsprogramm. Das Foto geht direkt hinein und wird nicht auf der Festplatte abgelegt.
    nonisolated static func run(_ helper: URL, _ photo: Data, _ old: [String], limit: Double = 40) async throws -> String {
        let task = Process(), into = Pipe(), out = Pipe()
        task.executableURL = helper; task.arguments = old; task.standardInput = into; task.standardOutput = out; task.standardError = FileHandle.nullDevice
        let (ended, end) = AsyncStream.makeStream(of: Int32.self)
        task.terminationHandler = { end.yield($0.terminationReason == .exit ? $0.terminationStatus : 1); end.finish() }
        // Endet das Hilfsprogramm früh, darf das Schreiben die App nicht beenden.
        _ = fcntl(into.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try task.run()
        DispatchQueue.global(qos: .userInitiated).async { try? into.fileHandleForWriting.write(contentsOf: photo); try? into.fileHandleForWriting.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if task.isRunning { task.terminate() } }
        let code = await withTaskCancellationHandler { () -> Int32 in for await c in ended { return c }; return 1 } onCancel: { if task.isRunning { task.terminate() } }
        let answer = (try? out.fileHandleForReading.readToEnd()) ?? nil
        guard code == 0 else { throw Stop(code: code) }
        return String(decoding: answer ?? Data(), as: UTF8.self)
    }
}

/// Steht unter dem Textfeld eines Fotos. Ist das Feld leer, kommen die Vorschläge von selbst, sonst auf Klick.
struct CaptionIdeasView: View {
    let file: URL, edit: PhotoEdit, text: String, choose: (String) -> Void
    @ObservedObject var ideas = CaptionIdeas.shared
    @State private var wanted = false
    @State private var round = 0
    private struct Turn: Hashable { let key: CaptionIdeas.Key, open: Bool, round: Int }
    var body: some View {
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, open = blank || wanted, key = CaptionIdeas.Key(url: file, edit: edit)
        if ideas.possible {
            VStack(alignment: .leading, spacing: 6) {
                if open {
                    HStack {
                        PanelPart("Vorschläge aus dem Foto"); Spacer()
                        if case .ready = ideas.states[key] { Button("Andere") { round += 1 }.controlSize(.small).help("Neue Vorschläge zu diesem Foto") }
                    }
                    switch ideas.states[key] {
                    case .ready(let all):
                        ForEach(all, id: \.self) { idea in
                            Button { wanted = false; choose(idea) } label: { Text(idea).lineLimit(2).multilineTextAlignment(.leading).padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }
                                .buttonStyle(.plain).help(blank ? "Diesen Text unter das Foto schreiben" : "Deinen Text durch diesen ersetzen")
                        }
                        PanelNote("Schau kurz drüber: Apple Intelligence erkennt nicht alles richtig. Dein Foto bleibt auf dem Mac.")
                    case .stopped(let stop):
                        PanelNote(stop.text)
                        if stop != .off { Button("Noch einmal versuchen") { round += 1 }.controlSize(.small) }
                    default:
                        HStack(spacing: 6) { ProgressView().controlSize(.small); PanelNote("Das Foto wird angesehen …") }
                    }
                } else {
                    Button { wanted = true } label: { Label("Vorschläge aus dem Foto", systemImage: "sparkles") }.help("Zeigt Texte, die zu diesem Foto passen")
                }
            }
            .task(id: Turn(key: key, open: open, round: round)) {
                guard open else { return }
                // Beim schnellen Durchklicken nicht für jedes Foto anfangen.
                do { try await Task.sleep(for: .seconds(0.3)) } catch { return }
                await ideas.find(key, more: round > 0)
            }
        }
    }
}
