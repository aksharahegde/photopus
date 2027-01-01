import CoreImage
import Vision

extension FrameFacts {
    /// Looks at the unedited photo. The signals for straightening always; with `forCrop` also what a crop needs. Not on the main thread.
    static func look(at photo: Photo, forCrop: Bool) async -> FrameFacts {
        async let hasAreas = photo.areas.find(in: photo)
        async let hasSubject = forCrop ? photo.subject.find(in: photo) : false
        let image = AutoFacts.small(photo, longEdge: 1024)
        guard let picture = Renderer.shared.export.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return FrameFacts() }
        let handler = ImageRequestHandler(picture)
        var f = FrameFacts()
        // Vision's angle is already the turn that levels the photo. Checked by turning photos and asking again.
        f.horizon = (try? await handler.perform(DetectHorizonRequest()))?.angle.converted(to: .degrees).value
        f.verticals = verticals(image)
        if await hasAreas, let sky = photo.areas.image(.sky, for: photo, fullSize: false) { (f.skyLine, f.skyLineHeight) = skyLine(grid(sky, longEdge: 128)) }
        guard forCrop else { return f }
        if await hasAreas, let water = photo.areas.image(.water, for: photo, fullSize: false) { f.waterLine = waterLine(grid(water, longEdge: 128)) }

        (f.gridWidth, f.gridHeight) = size(of: image.extent.size, longEdge: 32)
        if let heat = try? await handler.perform(GenerateAttentionBasedSaliencyImageRequest()), let map = try? heat.heatMap.cgImage {
            f.attention = normalised(grid(CIImage(cgImage: map), f.gridWidth, f.gridHeight))
        }
        f.symmetry = symmetry(grid(image, f.gridWidth, f.gridHeight, brightness: true), f.gridWidth)
        if await hasSubject, let mask = photo.subject.small(-1) { f.subject = normalised(grid(mask, f.gridWidth, f.gridHeight)) }
        // A face turned to the left of the picture has a negative yaw. Checked on a portrait.
        f.faces = ((try? await handler.perform(DetectFaceRectanglesRequest())) ?? []).map { face in
            Face(box: face.boundingBox.cgRect, looks: min(max(face.yaw.converted(to: .degrees).value / 20, -1), 1))
        }
        let names: [HumanBodyPoseObservation.JointName] = [.leftWrist, .rightWrist, .leftElbow, .rightElbow, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
        for body in (try? await handler.perform(DetectHumanBodyPoseRequest())) ?? [] {
            f.joints += names.compactMap { body.joint(for: $0) }.filter { $0.confidence > 0.3 }.map(\.location.cgPoint)
        }
        return f
    }

    // MARK: Signals

    /// From the lowest sky in each column. Only a long, straight line counts: not trees, roofs or mountains.
    static func skyLine(_ sky: (values: [Float], width: Int, height: Int)) -> (angle: Double?, height: Double?) {
        let (values, width, height) = sky
        guard width > 3, height > 3, values.count == width * height else { return (nil, nil) }
        var points: [(x: Double, y: Double)] = []
        for x in 0..<width where values[(height - 1) * width + x] > 0.5 {
            var y = height - 1
            while y > 0, values[(y - 1) * width + x] > 0.5 { y -= 1 }
            if y > 0 { points.append((Double(x), Double(y))) }
        }
        guard Double(points.count) >= 0.6 * Double(width) else { return (nil, nil) }
        // The median of the slopes between points far enough apart. A few odd columns, a mast or a tree, change nothing.
        var slopes: [Double] = []
        for i in points.indices {
            for j in points.indices where points[j].x - points[i].x >= Double(width) / 4 { slopes.append((points[j].y - points[i].y) / (points[j].x - points[i].x)) }
        }
        guard !slopes.isEmpty else { return (nil, nil) }
        let slope = median(slopes), offset = median(points.map { $0.y - slope * $0.x })
        guard median(points.map { abs($0.y - slope * $0.x - offset) }) <= max(1.5, 0.015 * Double(height)) else { return (nil, nil) }
        // A line that rises to the right is turned anticlockwise, so it is turned back the other way.
        return (-atan(slope) * 180 / .pi, (slope * Double(width) / 2 + offset + 0.5) / Double(height))
    }

    /// The middle height of the highest water in each column, when most columns have land or sky above their water.
    static func waterLine(_ water: (values: [Float], width: Int, height: Int)) -> Double? {
        let (values, width, height) = water
        guard width > 0, height > 1, values.count == width * height else { return nil }
        let tops = (0..<width).compactMap { x in (0..<height).last { values[$0 * width + x] > 0.5 } }
        let below = tops.filter { $0 < height - 2 }.sorted()
        guard Double(below.count) >= 0.6 * Double(width) else { return nil }
        return (Double(below[below.count / 2]) + 1) / Double(height)
    }

    /// From the strong, straight edges that are nearly upright: walls, poles, door frames. Nil unless most of them lean the same way.
    static func verticals(_ image: CIImage) -> Double? {
        let (light, width, height) = grid(image, longEdge: 512, brightness: true)
        guard width > 8, height > 8 else { return nil }
        // Gradients, then summed over 5 × 5 pixels: one pixel's direction is a few degrees off, a short stretch of edge is not.
        var xx = [Double](repeating: 0, count: width * height), yy = xx, xy = xx
        for y in 1..<height - 1 {
            for x in 1..<width - 1 {
                func l(_ dx: Int, _ dy: Int) -> Double { Double(light[(y + dy) * width + x + dx]) }
                let gx = l(1, -1) + 2 * l(1, 0) + l(1, 1) - l(-1, -1) - 2 * l(-1, 0) - l(-1, 1)
                let gy = l(-1, 1) + 2 * l(0, 1) + l(1, 1) - l(-1, -1) - 2 * l(0, -1) - l(1, -1)
                let i = y * width + x
                (xx[i], yy[i], xy[i]) = (gx * gx, gy * gy, gx * gy)
            }
        }
        let (sxx, syy, sxy) = (summed(xx, width, height), summed(yy, width, height), summed(xy, width, height))
        var edges: [(angle: Double, strength: Double)] = []
        for y in 3..<height - 3 {
            for x in 3..<width - 3 {
                let a = sxx(x, y), b = syy(x, y), c = sxy(x, y), trace = a + b
                guard trace > 1e-3 else { continue }
                // Near 1 where all the gradients point the same way, as along a straight edge. Leaves and grass are lower.
                let coherence = ((a - b) * (a - b) + 4 * c * c).squareRoot() / trace
                // An upright edge has a sideways gradient. Its angle is how far the edge leans, anticlockwise.
                if coherence > 0.85 { edges.append((atan2(2 * c, a - b) / 2 * 180 / .pi, trace)) }
            }
        }
        guard edges.count > 100 else { return nil }
        let strong = edges.map(\.strength).sorted()[edges.count * 3 / 4], kept = edges.filter { $0.strength >= strong }
        let total = kept.reduce(0) { $0 + $1.strength }, near = kept.filter { abs($0.angle) <= 6 }, window = near.reduce(0) { $0 + $1.strength }
        // Edges pointing every way put about 7% of their weight in this window by chance.
        guard total > 0, window / total >= 0.15 else { return nil }
        var bins = [Double](repeating: 0, count: 48)
        for e in near { bins[min(Int((e.angle + 6) / 0.25), 47)] += e.strength }
        let smooth = bins.indices.map { i in (i > 0 ? bins[i - 1] : 0) + 2 * bins[i] + (i < 47 ? bins[i + 1] : 0) }
        let peak = Double(smooth.indices.max { smooth[$0] < smooth[$1] }!) * 0.25 - 6 + 0.125
        let around = near.filter { abs($0.angle - peak) <= 1 }, weight = around.reduce(0) { $0 + $1.strength }
        guard weight >= 0.5 * window else { return nil }
        return -around.reduce(0) { $0 + $1.angle * $1.strength } / weight
    }

    /// The sum over the 5 × 5 pixels around each one, from a summed-area table.
    private static func summed(_ values: [Double], _ width: Int, _ height: Int) -> (Int, Int) -> Double {
        var table = [Double](repeating: 0, count: (width + 1) * (height + 1))
        for y in 0..<height {
            var row = 0.0
            for x in 0..<width {
                row += values[y * width + x]
                table[(y + 1) * (width + 1) + x + 1] = table[y * (width + 1) + x + 1] + row
            }
        }
        return { x, y in
            let (x0, y0, x1, y1) = (x - 2, y - 2, x + 3, y + 3), w = width + 1
            return table[y1 * w + x1] - table[y0 * w + x1] - table[y1 * w + x0] + table[y0 * w + x0]
        }
    }

    /// How alike the photo and its mirror image are: 1 for a symmetrical scene, 0 or less for an unrelated one.
    /// From brightness, not from where the eye goes: one person in the middle draws the eye symmetrically in almost any scene.
    static func symmetry(_ light: [Float], _ width: Int) -> Double {
        guard width > 0, !light.isEmpty, light.count % width == 0 else { return 0 }
        let mean = Double(light.reduce(0, +)) / Double(light.count)
        var (both, alone) = (0.0, 0.0)
        for i in light.indices {
            let x = i % width, a = Double(light[i]) - mean, b = Double(light[i - x + width - 1 - x]) - mean
            (both, alone) = (both + a * b, alone + a * a)
        }
        return alone > 0 && both.isFinite ? both / alone : 0
    }

    // MARK: Small maps

    private static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    private static func normalised(_ values: [Float]) -> [Float] {
        let clean = values.map { $0.isFinite ? max($0, 0) : 0 }, total = clean.reduce(0, +)
        return total > 0 ? clean.map { $0 / total } : []
    }

    private static func size(of size: CGSize, longEdge: Int) -> (Int, Int) {
        let scale = Double(longEdge) / max(size.width, size.height, 1)
        return (max(Int((size.width * scale).rounded()), 1), max(Int((size.height * scale).rounded()), 1))
    }

    private static func grid(_ image: CIImage, longEdge: Int, brightness: Bool = false) -> (values: [Float], width: Int, height: Int) {
        let (width, height) = size(of: image.extent.size, longEdge: longEdge)
        return (grid(image, width, height, brightness: brightness), width, height)
    }

    /// A mask's value, or with `brightness` the photo's, with the first row at the bottom.
    static func grid(_ image: CIImage, _ width: Int, _ height: Int, brightness: Bool = false) -> [Float] {
        guard width > 0, height > 0, image.extent.width > 0, image.extent.height > 0, !image.extent.isInfinite else { return [] }
        let small = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY)
            .concatenating(.init(scaleX: Double(width) / image.extent.width, y: Double(height) / image.extent.height)), highQualityDownsample: true)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        Renderer.shared.export.render(small, toBitmap: &pixels, rowBytes: width * 16, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBAf, colorSpace: nil)
        // Core Image writes the top row first.
        return (0..<width * height).map { i in
            let p = ((height - 1 - i / width) * width + i % width) * 4
            return brightness ? 0.2126 * pixels[p] + 0.7152 * pixels[p + 1] + 0.0722 * pixels[p + 2] : pixels[p]
        }
    }
}

extension AutoFrame {
    /// A crop must not look much worse to Vision than the whole photo. Vision cannot choose between good crops, so it only vetoes.
    static let veto: Float = 0.15

    /// The Crop tab's Auto: level, then frame. When no crop is clearly better than the whole photo, `now` stays, only turned to level.
    /// Not on the main thread.
    static func propose(for photo: Photo, instead now: Crop) async -> Crop {
        let f = await FrameFacts.look(at: photo, forCrop: true), level = level(f), degrees = level ?? now.rotationDegrees
        let kept = level.map { now.adapted(to: $0, now.aspectRatioPreset, in: photo.size) } ?? now
        let candidates = crops(f, photo: photo.size, turnedBy: degrees)
        guard !candidates.isEmpty else { return kept }
        guard let base = await score(whole(photo.size, turnedBy: degrees), photo) else { return candidates[0] }
        for crop in candidates { if let s = await score(crop, photo), s >= base - veto { return crop } }
        return kept
    }

    private static func score(_ crop: Crop, _ photo: Photo) async -> Float? {
        var state = EditDocumentState()
        state.crop = crop
        let image = Renderer.shared.finished(photo, state, size: .preview, headroom: 1)
        guard let picture = Renderer.shared.export.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        return try? await ImageRequestHandler(picture).perform(CalculateImageAestheticsScoresRequest()).overallScore
    }
}
