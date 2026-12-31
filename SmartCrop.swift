import Vision
import CoreGraphics

/// Sucht in einem Foto das Quadrat, in dem das Wichtige gut zu sehen ist. Alles wird auf dem Mac gerechnet.
enum SmartCrop {
    /// Etwas, das nicht angeschnitten werden soll. Zählt entlang der Seite, an der das Quadrat verschoben wird, von 0 bis 1.
    struct Subject: Equatable { var from: Double, to: Double, weight: Double }

    /// Beginn des Fensters von 0 bis 1 - `window`. `heat` sagt, wie auffällig das Foto entlang der Seite ist.
    static func place(_ heat: [Double], _ subjects: [Subject], window: Double) -> Double {
        let free = 1 - window
        guard free > 0.001 else { return 0 }
        // Gleichmäßig Auffälliges sagt nichts über das Motiv, nur was heraussticht zählt.
        let low = heat.min() ?? 0, raised = heat.map { $0 - low }, all = raised.reduce(0, +)
        func score(_ start: Double) -> Double {
            let middle = start + window/2
            func off(_ x: Double) -> Double { min(1, abs(x - middle)/(window/2)) }
            var sum = -0.03*abs(start - free/2)/(free/2)
            if all > 0.0001 {
                for (i, v) in raised.enumerated() {
                    let x = (Double(i) + 0.5)/Double(raised.count)
                    if x >= start, x <= start + window { sum += v/all*(1 - 0.4*off(x)*off(x)) }
                }
            }
            for s in subjects {
                let size = max(0.0001, s.to - s.from), seen = max(0, min(s.to, start + window) - max(s.from, start))/size
                let c = off((s.from + s.to)/2)
                // Ganz im Bild ist gut, halb abgeschnitten ist schlechter als gar nicht zu sehen.
                if size <= window { sum += s.weight*(seen > 0.999 ? 1 - 0.3*c*c : seen > 0.001 ? -0.4*(1 - seen) : 0) }
                else { sum += s.weight*(1 - 0.6*c) }
            }
            return sum
        }
        let steps = 200, all0 = (0...steps).map { Double($0)/Double(steps)*free }
        return all0.map { ($0, score($0)) }.max { $0.1 < $1.1 }!.0
    }

    /// Das größte Quadrat im Foto in Bildpunkten, von oben links gezählt.
    static func square(_ image: CGImage) -> CGRect {
        let w = Double(image.width), h = Double(image.height), edge = min(w, h), wide = w > h
        let middle = CGRect(x: (w - edge)/2, y: (h - edge)/2, width: edge, height: edge)
        guard edge/max(w, h) < 0.995 else { return middle }
        let salient = VNGenerateAttentionBasedSaliencyImageRequest(), faces = VNDetectFaceRectanglesRequest(), humans = VNDetectHumanRectanglesRequest(), animals = VNRecognizeAnimalsRequest(), things = VNGenerateObjectnessBasedSaliencyImageRequest()
        humans.upperBodyOnly = false
        // Fällt eine Erkennung aus, zählen die übrigen.
        for request in [salient, faces, humans, animals, things] as [VNRequest] { try? VNImageRequestHandler(cgImage: image).perform([request]) }
        // Vision zählt von unten, das Foto von oben.
        func along(_ b: CGRect, _ weight: Double, air: Double = 0) -> Subject {
            let a = wide ? b.minX : 1 - b.maxY, z = wide ? b.maxX : 1 - b.minY, more = (z - a)*air
            return Subject(from: max(0, a - more), to: min(1, z + more), weight: weight)
        }
        var subjects = [Subject]()
        func add(_ boxes: [CGRect], _ weight: Double, air: Double = 0) {
            // Die Größten sind gemeint, nicht jemand weit hinten.
            let biggest = boxes.map { $0.width*$0.height }.max() ?? 0
            guard biggest > 0 else { return }
            let shares = boxes.map { ($0.width*$0.height/biggest).squareRoot() }, total = shares.reduce(0, +)
            for (b, share) in zip(boxes, shares) { subjects.append(along(b, weight*share/total, air: air)) }
        }
        add((faces.results ?? []).map(\.boundingBox), 1.6, air: 0.35)
        add((humans.results ?? []).filter { $0.confidence > 0.5 }.map(\.boundingBox), 0.8)
        add((animals.results ?? []).filter { $0.confidence > 0.5 }.map(\.boundingBox), 1.2)
        // Blumen, Häuser, Boote: Gegenstände, die sich vom Hintergrund abheben.
        add(((things.results?.first as? VNSaliencyImageObservation)?.salientObjects ?? []).map(\.boundingBox), 0.6, air: 0.08)
        let start = place(heat(salient.results?.first as? VNSaliencyImageObservation, wide), subjects, window: edge/max(w, h))
        return wide ? CGRect(x: (start*w).rounded(), y: 0, width: edge, height: edge) : CGRect(x: 0, y: (start*h).rounded(), width: edge, height: edge)
    }

    /// Auffälligkeit, quer zur Schieberichtung zusammengezählt.
    private static func heat(_ found: VNSaliencyImageObservation?, _ wide: Bool) -> [Double] {
        guard let map = found?.pixelBuffer else { return [] }
        CVPixelBufferLockBaseAddress(map, .readOnly); defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map), CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_OneComponent32Float else { return [] }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        var sums = [Double](repeating: 0, count: wide ? w : h)
        for y in 0..<h {
            let line = (base + y*row).assumingMemoryBound(to: Float.self)
            for x in 0..<w { sums[wide ? x : y] += Double(line[x]) }
        }
        return sums
    }
}
