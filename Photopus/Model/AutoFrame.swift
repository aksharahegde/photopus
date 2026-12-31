import CoreGraphics

/// What Auto knows about how a photo is framed. Positions are fractions of the unturned photo, with y up, like `Crop`.
/// Only numbers, so every rule in `AutoFrame` can be tested without a photo.
struct FrameFacts: Equatable, Sendable {
    struct Face: Equatable, Sendable {
        var box: CGRect
        /// Which way the face turns in the picture: −1 left, 1 right, 0 straight at the camera.
        var looks = 0.0
    }

    /// Each is the turn, in `Crop.rotationDegrees`, that would make the photo level. Nil when that signal saw nothing.
    var horizon: Double?, skyLine: Double?, verticals: Double?
    /// Where the sky line crosses the middle of the photo, 0 bottom to 1 top.
    var skyLineHeight: Double?
    /// Where water ends, 0 bottom to 1 top, when land or sky lies above it: a far shore. Nil when the water reaches the top.
    var waterLine: Double?
    /// Where the eye goes and where the subject is, on a small grid whose first row is the bottom one. Each adds up to 1, or is empty.
    var attention: [Float] = [], subject: [Float] = []
    var gridWidth = 0, gridHeight = 0
    var faces: [Face] = []
    /// Wrists, elbows, knees and ankles. A crop must not cut through them.
    var joints: [CGPoint] = []
    /// How alike the two halves are, 0...1.
    var symmetry = 0.0
}

/// Straightening and cropping by the rules in docs/composition-research.md, sections 3 and 4.
enum AutoFrame {
    /// Two signals must agree, because each one alone gets fooled: Vision found a 5° horizon in a beach with none.
    static let agreement = 0.75
    /// Below this nobody sees it, and above it the tilt is probably meant.
    static let turns = 0.3...8.0

    static func level(_ f: FrameFacts) -> Double? {
        let signals = [f.horizon, f.skyLine, f.verticals].compactMap { $0 }.filter(\.isFinite)
        var best: (gap: Double, angle: Double)?
        for i in signals.indices {
            for j in signals.indices where j > i {
                let gap = abs(signals[i] - signals[j])
                if gap <= agreement, gap < best?.gap ?? .infinity { best = (gap, (signals[i] + signals[j]) / 2) }
            }
        }
        guard let pair = best?.angle else { return nil }
        // A third signal that agrees too counts as well.
        let agreeing = signals.filter { abs($0 - pair) <= agreement }, angle = agreeing.reduce(0, +) / Double(agreeing.count)
        return turns.contains(abs(angle)) ? angle : nil
    }

    /// The whole photo, turned, in its own shape.
    static func whole(_ photo: CGSize, turnedBy degrees: Double) -> Crop {
        degrees == 0 ? Crop() : Crop().adapted(to: degrees, nil, in: photo)
    }

    /// Crops that are clearly better framed than the whole photo, best first. Empty when the whole photo is best, which is often.
    static func crops(_ f: FrameFacts, photo: CGSize, turnedBy degrees: Double, limit: Int = 3) -> [Crop] {
        guard photo.width >= 1, photo.height >= 1, degrees.isFinite, abs(degrees) <= 45 else { return [] }
        let scene = Scene(f, photo, degrees), whole = whole(photo, turnedBy: degrees).rect(in: photo)
        let best = scene.score(whole, against: whole)
        var found: [(score: Double, rect: CGRect, preset: String?)] = []
        for (ratio, preset) in shapes(whole) {
            // The largest of this shape around the middle, then smaller ones.
            let largest = largestWidth(ratio, scene, whole)
            for scale in [1.0, 0.92, 0.84] {
                let w = largest * scale, h = w / ratio
                // The whole photo is what every crop is measured against, not a candidate.
                guard w >= 1, h >= 1, abs(w - whole.width) >= 1 || abs(h - whole.height) >= 1 else { continue }
                for i in 0..<9 {
                    for j in 0..<9 {
                        let x = whole.minX + (whole.width - w) * Double(i) / 8, y = whole.minY + (whole.height - h) * Double(j) / 8
                        let r = CGRect(x: x, y: y, width: w, height: h)
                        guard Crop.contains(r, degrees, photo), scene.allowed(r, whole) else { continue }
                        let score = scene.score(r, against: whole)
                        if score > best + margin { found.append((score, r, preset)) }
                    }
                }
            }
        }
        // Neighbours on the grid are nearly the same crop.
        var kept: [(score: Double, rect: CGRect, preset: String?)] = []
        for c in found.sorted(by: { $0.score > $1.score }) where kept.count < limit {
            if !kept.contains(where: { $0.preset == c.preset && overlap($0.rect, c.rect) > 0.9 }) { kept.append(c) }
        }
        return kept.map {
            var crop = Crop().with($0.rect, in: photo)
            (crop.rotationDegrees, crop.aspectRatioPreset) = (degrees, $0.preset)
            return crop
        }
    }

    /// How much better than the whole photo a crop must be. Most photos were framed on purpose.
    static let margin = 0.15

    // MARK: Inside

    private static func shapes(_ whole: CGRect) -> [(CGFloat, String?)] {
        let wide = whole.width >= whole.height
        // "original" keeps the shape when you drag a handle afterwards.
        var shapes: [(CGFloat, String?)] = [(whole.width / whole.height, "original"), (1, "1:1"), wide ? (5.0 / 4, "5:4") : (4.0 / 5, "4:5")]
        if wide { shapes.append((16.0 / 9, "16:9")) }
        return shapes
    }

    private static func largestWidth(_ ratio: CGFloat, _ scene: Scene, _ whole: CGRect) -> CGFloat {
        var (low, high) = (0.0, min(whole.width, whole.height * ratio))
        for _ in 0..<20 {
            let w = (low + high) / 2, h = w / ratio
            if Crop.contains(CGRect(x: whole.midX - w / 2, y: whole.midY - h / 2, width: w, height: h), scene.degrees, scene.photo) { low = w } else { high = w }
        }
        return low
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b), area = { (r: CGRect) in r.width * r.height }
        return i.isNull ? 0 : area(i) / max(area(a), area(b))
    }

    /// Everything in the turned photo's pixels, where the crop lives.
    private struct Scene {
        let photo: CGSize, degrees: Double
        var attention: [(CGPoint, Double)] = [], subject: [(CGPoint, Double)] = []
        var faces: [(box: CGRect, eyes: CGPoint, head: Double, looks: Double)] = []
        var joints: [CGPoint] = []
        var horizon: Double?
        let isSymmetric: Bool
        /// How much of each the whole photo holds. Less than all of it when the photo is turned.
        var subjectInWhole = 0.0, attentionInWhole = 0.0

        init(_ f: FrameFacts, _ photo: CGSize, _ degrees: Double) {
            (self.photo, self.degrees, isSymmetric) = (photo, degrees, f.symmetry > 0.85)
            func place(_ p: CGPoint) -> CGPoint { Crop.turned(CGPoint(x: p.x * photo.width, y: p.y * photo.height), degrees, photo) }
            func points(_ map: [Float]) -> [(CGPoint, Double)] {
                guard map.count == f.gridWidth * f.gridHeight, map.allSatisfy(\.isFinite) else { return [] }
                return map.indices.compactMap { i in
                    map[i] > 0 ? (place(CGPoint(x: (Double(i % f.gridWidth) + 0.5) / Double(f.gridWidth), y: (Double(i / f.gridWidth) + 0.5) / Double(f.gridHeight))), Double(map[i])) : nil
                }
            }
            (attention, subject) = (points(f.attention), points(f.subject))
            faces = f.faces.filter { [$0.box.minX, $0.box.minY, $0.box.width, $0.box.height, $0.looks].allSatisfy(\.isFinite) }.map { face in
                let b = face.box, corners = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY)].map(place)
                let xs = corners.map(\.x), ys = corners.map(\.y), box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                // Vision's box runs from the chin to the brows. The eyes are a little above its middle, the top of the head well above it.
                return (box, place(CGPoint(x: b.midX, y: b.minY + b.height * 0.62)), box.maxY + box.height * 0.35, face.looks)
            }
            joints = f.joints.filter { $0.x.isFinite && $0.y.isFinite }.map(place)
            // Only when the photo is turned by about the sky line's own angle is the line level, and so a height.
            if let height = f.skyLineHeight, let line = f.skyLine, height.isFinite, abs(line - degrees) < 1 { horizon = place(CGPoint(x: 0.5, y: height)).y }
            // A far shore is a horizon too: a crop must not cut it away.
            else if let height = f.waterLine, height.isFinite { horizon = place(CGPoint(x: 0.5, y: height)).y }
            let whole = AutoFrame.whole(photo, turnedBy: degrees).rect(in: photo)
            (subjectInWhole, attentionInWhole) = (share(subject, in: whole), share(attention, in: whole))
        }

        private func share(_ points: [(CGPoint, Double)], in r: CGRect) -> Double { points.reduce(0) { r.contains($1.0) ? $0 + $1.1 : $0 } }

        private func centre(_ points: [(CGPoint, Double)]) -> CGPoint? {
            let total = points.reduce(0) { $0 + $1.1 }
            guard total > 0 else { return nil }
            return CGPoint(x: points.reduce(0) { $0 + $1.0.x * $1.1 } / total, y: points.reduce(0) { $0 + $1.0.y * $1.1 } / total)
        }

        /// The hard limits: what a crop must never do.
        func allowed(_ r: CGRect, _ whole: CGRect) -> Bool {
            guard r.width * r.height >= 0.7 * whole.width * whole.height, max(r.width, r.height) >= min(2000, max(whole.width, whole.height)) else { return false }
            let side = min(r.width, r.height), band = side * 0.03
            if faces.contains(where: { !r.insetBy(dx: side * 0.02, dy: side * 0.02).contains($0.box) }) { return false }
            for p in joints {
                let besideSides = (r.minY - band...r.maxY + band).contains(p.y), besideEnds = (r.minX - band...r.maxX + band).contains(p.x)
                if besideSides, abs(p.x - r.minX) < band || abs(p.x - r.maxX) < band { return false }
                if besideEnds, abs(p.y - r.minY) < band || abs(p.y - r.maxY) < band { return false }
            }
            if !subject.isEmpty, share(subject, in: r) < 0.9 * subjectInWhole { return false }
            // The attention map is soft, so a crop always loses a little of it. Only losing a lot is wrong.
            if !attention.isEmpty, share(attention, in: r) < 0.85 * attentionInWhole { return false }
            if let horizon, (whole.minY...whole.maxY).contains(horizon), !(r.minY + r.height * 0.05...r.maxY - r.height * 0.05).contains(horizon) { return false }
            return true
        }

        /// Higher is better framed.
        func score(_ r: CGRect, against whole: CGRect) -> Double {
            func u(_ x: Double) -> Double { (x - r.minX) / r.width }
            func v(_ y: Double) -> Double { (y - r.minY) / r.height }
            func nearest(_ value: Double, _ targets: [Double]) -> Double { targets.map { abs(value - $0) }.min()! }
            var total = 0.0
            // Keep what draws the eye, and leave nothing that does at the edges.
            let kept = attention.isEmpty ? 1 : share(attention, in: r)
            total += kept
            if !attention.isEmpty, kept > 0 {
                let inner = r.insetBy(dx: r.width * 0.06, dy: r.height * 0.06)
                total += 0.75 * (1 - min((kept - share(attention, in: inner)) / kept / 0.25, 1))
            }
            // The eyes, or the subject, on a third. A face turned to one side gets room in front of it. A symmetrical scene stays centred.
            let face = faces.max { $0.box.width < $1.box.width }
            if let point = face?.eyes ?? centre(subject) ?? centre(attention) {
                let looks = face?.looks ?? 0
                let across = isSymmetric ? [0.5] : looks > 0.3 ? [1.0 / 3] : looks < -0.3 ? [2.0 / 3] : [1.0 / 3, 2.0 / 3]
                let down = face != nil ? [2.0 / 3] : [1.0 / 3, 2.0 / 3]
                total += 1 - min(hypot(nearest(u(point.x), across), nearest(v(point.y), down)) / 0.25, 1)
            }
            if let horizon { total += 1 - min(nearest(v(horizon), [1.0 / 3, 2.0 / 3]) / 0.17, 1) }
            // A little room above the head, unless the face fills the frame.
            if let face, face.box.height < r.height * 0.35 {
                let gap = (r.maxY - face.head) / r.height
                total += 0.5 * (1 - min(max(0.04 - gap, gap - 0.12, 0) / 0.1, 1))
            }
            // Bigger is better, all else being equal.
            total += 0.25 * min(max((r.width * r.height / (whole.width * whole.height) - 0.7) / 0.3, 0), 1)
            return total
        }
    }
}

