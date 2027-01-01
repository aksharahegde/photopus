import CoreImage
import Vision

extension AutoFacts {
    /// Looks at the unedited photo, so the answer never depends on the edits. Takes about 0.2 s, not on the main thread.
    /// Light and colour are measured inside `crop`, or inside the straightening Auto will make, because that is what will show.
    static func look(at photo: Photo, crop: Crop = Crop()) async -> AutoFacts {
        async let hasSubject = photo.subject.find(in: photo)
        async let hasDepth = photo.depth.find(in: photo)
        async let hasPerson = person(in: photo)
        async let labels = labels(of: photo)
        async let hasAreas = photo.areas.find(in: photo)
        async let frameFacts = FrameFacts.look(at: photo, forCrop: false)
        let found = await (subject: hasSubject, depth: hasDepth, person: hasPerson, areas: hasAreas), faces = found.person.faces
        let level = AutoFrame.level(await frameFacts), depth = found.depth ? photo.depth.found : nil
        let frame = (crop != Crop() ? crop : level.map { AutoFrame.whole(photo.size, turnedBy: $0) }).flatMap { $0.checked(in: photo.size) == $0 ? $0 : nil }
        var facts = measure(photo, hasSubject: found.subject, depth: frame == nil ? depth : nil, faces: faces, in: frame ?? Crop())
        // The depth map has no turned version, and how far away the subject is does not change with the frame.
        if frame != nil, depth != nil {
            let whole = measure(photo, hasSubject: found.subject, depth: depth, faces: faces)
            (facts.subjectDepth, facts.haze, facts.airlight) = (whole.subjectDepth, whole.haze, whole.airlight)
        }
        (facts.hasPerson, facts.level, facts.labels) = (found.person.found, level, await labels)
        facts.faces = Self.faces(faces, in: photo)
        (facts.noise, facts.colourNoise) = Self.noise(in: photo)
        return facts
    }

    /// A small copy with the photo's own shape.
    static func small(_ photo: Photo, longEdge: CGFloat) -> CIImage {
        let plain = photo.plain(fullSize: false), scale = min(1, longEdge / max(plain.extent.width, plain.extent.height))
        let width = max((plain.extent.width * scale).rounded(), 1), height = max((plain.extent.height * scale).rounded(), 1)
        return plain.transformed(by: .init(scaleX: width / plain.extent.width, y: height / plain.extent.height), highQualityDownsample: true)
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Whether there is a person, and the faces, as fractions of the photo with y up.
    private static func person(in photo: Photo) async -> (found: Bool, faces: [CGRect]) {
        let image = small(photo, longEdge: 1024)
        guard let picture = Renderer.shared.export.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return (false, []) }
        let handler = ImageRequestHandler(picture)
        if let faces = try? await handler.perform(DetectFaceRectanglesRequest()), !faces.isEmpty { return (true, faces.map(\.boundingBox.cgRect)) }
        return ((try? await handler.perform(DetectHumanRectanglesRequest()))?.isEmpty == false, [])
    }

    /// How bright each face is, on the same scale as `middle`: the mean of the middle of its box, which leaves out hair and background.
    /// And how much darker one half of that is than the other, top against bottom and left against right: a shadow across the face.
    private static func faces(_ boxes: [CGRect], in photo: Photo) -> [AutoFacts.Face] {
        let image = small(photo, longEdge: 512), e = image.extent
        func light(_ r: CGRect) -> Double? {
            let r = r.intersection(e)
            guard !r.isEmpty else { return nil }
            var mean = [Float](repeating: 0, count: 4)
            Renderer.shared.export.render(image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)]), toBitmap: &mean, rowBytes: 16,
                                          bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: Renderer.workingSpace)
            return log2(max(Double(0.2289746 * mean[0] + 0.6917385 * mean[1] + 0.0792869 * mean[2]), 1e-4) / 0.18)
        }
        return boxes.filter { $0.width * $0.height >= 0.002 }.sorted { $0.width * $0.height > $1.width * $1.height }.prefix(3).compactMap { box in
            let inner = CGRect(x: e.minX + (box.midX - box.width * 0.25) * e.width, y: e.minY + (box.midY - box.height * 0.25) * e.height,
                               width: box.width * 0.5 * e.width, height: box.height * 0.5 * e.height)
            guard let all = light(inner) else { return nil }
            let (top, bottom) = inner.divided(atDistance: inner.height / 2, from: .maxYEdge), (left, right) = inner.divided(atDistance: inner.width / 2, from: .minXEdge)
            let halves = [(top, bottom), (left, right)].compactMap { a, b in light(a).flatMap { a in light(b).map { abs(a - $0) } } }
            return AutoFacts.Face(box: box, light: all, shade: halves.max() ?? 0)
        }
    }

    /// Immerkær's mask, which cancels any locally flat or sloping surface, in a full-size crop from the middle: shrinking
    /// would average the noise away. On log brightness, and on colour (log red and blue against green): texture is mostly
    /// brightness, while a sensor's noise is speckled with colour. The lowest quarter of the responses, where there is least
    /// texture, read as a standard deviation (`|N(0, σ)|` has its 25th percentile at 0.3186 σ; the mask's norm is 6).
    // ponytail: one crop and a fixed percentile; noise that varies across the photo can read wrong.
    static func noise(in photo: Photo) -> (light: Double, colour: Double) { noise(of: photo.plain(fullSize: true)) }

    static func noise(of full: CIImage) -> (light: Double, colour: Double) {
        let e = full.extent, side = min(768, e.width, e.height)
        let area = CGRect(x: (e.midX - side / 2).rounded(), y: (e.midY - side / 2).rounded(), width: side.rounded(), height: side.rounded())
        let width = Int(area.width), height = Int(area.height)
        guard width >= 8, height >= 8 else { return (0, 0) }
        var pixels = [Float](repeating: 0, count: width * height * 4)
        Renderer.shared.export.render(full, toBitmap: &pixels, rowBytes: width * 16, bounds: area, format: .RGBAf, colorSpace: Renderer.workingSpace)
        func channel(_ value: (Float, Float, Float) -> Float) -> [Float] { (0..<width * height).map { i in value(max(pixels[i * 4], 1e-6), max(pixels[i * 4 + 1], 1e-6), max(pixels[i * 4 + 2], 1e-6)) } }
        let light = channel { r, g, b in max(log2((0.2289746 * r + 0.6917385 * g + 0.0792869 * b) / 0.18), -8) }
        let red = channel { r, g, _ in log2(r / g) }, blue = channel { _, g, b in log2(b / g) }
        func sigma(_ v: [Float]) -> Double {
            var responses: [Float] = []
            responses.reserveCapacity(width * height)
            for y in 1..<height - 1 {
                // Not in black, where log values are only noise of the encoding.
                for x in 1..<width - 1 where light[y * width + x] > -6 {
                    let a = y * width + x, up = a - width, down = a + width
                    responses.append(abs(v[up - 1] - 2 * v[up] + v[up + 1] - 2 * v[a - 1] + 4 * v[a] - 2 * v[a + 1] + v[down - 1] - 2 * v[down] + v[down + 1]))
                }
            }
            guard responses.count > 100 else { return 0 }
            responses.sort()
            let s = Double(responses[responses.count / 4]) / 0.3186 / 6
            return s.isFinite ? s : 0
        }
        return (sigma(light), (sigma(red) + sigma(blue)) / 2)
    }

    /// The dark channel prior, as `RenderGraph.haze` works it out: the least of red, green and blue, then the least over a
    /// 15 px patch at 640 px (13 at these 512), then the most (an opening, so edges stay put). The airlight is its brightest patch.
    /// Haze is how much higher the dark channel is on the far third of the land than on the near third: haze grows with
    /// distance, while pale sand, a white wall or fog over everything is as pale near as far. Without depth, 0.
    static func haze(_ pixels: [Float], width: Int, height: Int, skip: [Bool], depth: DepthMap.Found?) -> (haze: Double, airlight: Double) {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return (0, 1) }
        let r = 6
        var dark = (0..<width * height).map { i in min(max(min(pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2]), 0), 1) }
        // Over a square is over the rows, then over the columns.
        func square(_ pick: (Float, Float) -> Float) {
            var rows = dark
            for y in 0..<height {
                for x in 0..<width {
                    var v = dark[y * width + x]
                    for i in max(x - r, 0)...min(x + r, width - 1) { v = pick(v, dark[y * width + i]) }
                    rows[y * width + x] = v
                }
            }
            for y in 0..<height {
                for x in 0..<width {
                    var v = rows[y * width + x]
                    for j in max(y - r, 0)...min(y + r, height - 1) { v = pick(v, rows[j * width + x]) }
                    dark[y * width + x] = v
                }
            }
        }
        square(min)
        square(max)
        let airlight = Double(dark.max() ?? 1)
        guard airlight > 1e-3, let depth, !depth.values.isEmpty else { return (0, max(airlight, 1e-3)) }
        let land = dark.indices.filter { !(skip.indices.contains($0) && skip[$0]) }
            .map { i in (distance: depth.values[i / width * depth.height / height * depth.width + i % width * depth.width / width], dark: Double(dark[i]) / airlight) }
            .sorted { $0.distance < $1.distance }
        // Each third must be a few percent of the photo to say anything.
        guard land.count * 10 >= dark.count else { return (0, airlight) }
        func middle(_ part: ArraySlice<(distance: Float, dark: Double)>) -> Double { let d = part.map(\.dark).sorted(); return d[d.count / 2] }
        let haze = middle(land.prefix(land.count / 3)) - middle(land.suffix(land.count / 3))
        return (haze.isFinite ? max(haze, 0) : 0, airlight)
    }

    /// What Vision thinks the photo shows, only for the labels Auto has rules for.
    private static func labels(of photo: Photo) async -> [String: Double] {
        let image = small(photo, longEdge: 1024)
        guard let picture = Renderer.shared.export.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!),
              let found = try? await ImageRequestHandler(picture).perform(ClassifyImageRequest()) else { return [:] }
        return Dictionary(found.filter { $0.confidence >= 0.05 && AutoEdit.Scene.labels.contains($0.identifier) }.map { ($0.identifier, Double($0.confidence)) }) { a, _ in a }
    }

    private static func measure(_ photo: Photo, hasSubject: Bool, depth: DepthMap.Found?, faces: [CGRect] = [], in frame: Crop = Crop()) -> AutoFacts {
        let whole = small(photo, longEdge: 512), cut = Cut(frame, photo: photo.size, extent: whole.extent)
        let image = cut(whole), width = Int(image.extent.width), height = Int(image.extent.height), context = Renderer.shared.export
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &pixels, rowBytes: width * 16, bounds: image.extent, format: .RGBAf, colorSpace: Renderer.workingSpace)
        // The same brightness as in the tone kernel.
        let light = (0..<width * height).map { i in
            log2(max(0.2289746 * pixels[i * 4] + 0.6917385 * pixels[i * 4 + 1] + 0.0792869 * pixels[i * 4 + 2], 1e-4) / 0.18)
        }
        let sorted = light.sorted()
        func level(_ part: Double) -> Double { Double(sorted[Int(Double(sorted.count - 1) * part)]) }
        var facts = AutoFacts(dark: level(0.05), middle: level(0.5), bright: level(0.95))

        func middle(_ values: [Float]) -> Double { values.isEmpty ? 0 : Double(values.sorted()[values.count / 2]) }
        func covered(by mask: CIImage) -> [Float] {
            var values = [Float](repeating: 0, count: width * height)
            context.render(cut(mask.transformed(by: .init(scaleX: whole.extent.width / mask.extent.width, y: whole.extent.height / mask.extent.height))),
                           toBitmap: &values, rowBytes: width * 4, bounds: image.extent, format: .Rf, colorSpace: nil)
            return values
        }

        (facts.sky, facts.water, facts.nature) = (photo.areas.share(.sky), photo.areas.share(.water), photo.areas.natureShare)

        // White balance without sky and water, which have their own colour, and without faces: skin is warm, and balancing it away turns people blue.
        var skip = [Bool](repeating: false, count: width * height)
        let sky = photo.areas.image(.sky, for: photo, fullSize: false).map(covered(by:))
        let left = faces.reduce(CIImage.empty()) { $0.composited(over: CIImage(color: .white).cropped(to: CGRect(x: $1.minX * whole.extent.width, y: $1.minY * whole.extent.height,
                                                                                                                  width: $1.width * whole.extent.width, height: $1.height * whole.extent.height))) }
        // Cropped, because a face cut off at the edge has a box past it, and a mask bigger than the photo would be scaled down to fit.
        let water = photo.areas.image(.water, for: photo, fullSize: false).map(covered(by:)), skin = faces.isEmpty ? nil : covered(by: left.composited(over: CIImage(color: .black)).cropped(to: whole.extent))
        for case let mask? in [sky, water, skin] {
            for (i, v) in mask.enumerated() where v > 0.5 { skip[i] = true }
        }
        // A close-up face is much of the picture: a face in shadow would darken `middle` with it. Without sky, water and
        // white, which are bright whatever the light on the face. Nil when hardly anything is left, rather than a made-up grey.
        if skin != nil {
            let around = light.indices.filter { !skip[$0] && light[$0] < 2.3 }.map { light[$0] }
            if around.count * 20 >= light.count { facts.aroundFaces = middle(around) }
        }
        // From the pixels already measured, so that each of the solver's dozen tries does not shrink the whole photo again.
        let measured = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16, size: image.extent.size, format: .RGBAf, colorSpace: Renderer.workingSpace)
        func neutral(_ light: ([Float], Int, Int, [Bool]) -> (u: Double, v: Double)?) -> AutoFacts.White? {
            WhiteLook.neutral { t, n in
                var balanced = [Float](repeating: 0, count: width * height * 4)
                context.render(WhiteBalance.applied(to: measured, temperature: t, tint: n), toBitmap: &balanced, rowBytes: width * 16, bounds: measured.extent,
                               format: .RGBAf, colorSpace: Renderer.workingSpace)
                return light(balanced, width, height, skip)
            }.map { AutoFacts.White(temperature: $0.temperature, tint: $0.tint) }
        }
        // The other guesses only count when the first is one Auto could use (`AutoEdit.white`), so they are skipped otherwise.
        if let edges = neutral(WhiteLook.edges) {
            facts.whites = [edges] + (AutoEdit.isLikely(edges) ? [neutral(WhiteLook.greys), neutral(WhiteLook.bright)].compactMap { $0 } : [])
        }
        (facts.haze, facts.airlight) = haze(pixels, width: width, height: height, skip: skip, depth: depth)
        if let sky {
            let inside = sky.indices.filter { sky[$0] > 0.8 }
            let red = middle(inside.map { pixels[$0 * 4] }), blue = middle(inside.map { pixels[$0 * 4 + 2] })
            (facts.skyBlue, facts.skyLight) = ((blue - red) / max(blue, red, 1e-4), middle(inside.map { light[$0] }))
        }

        guard hasSubject, let mask = photo.subject.small(-1) else { return facts }
        let covered = covered(by: mask)
        // The edge belongs to neither.
        let on = covered.indices.filter { covered[$0] > 0.8 }, around = covered.indices.filter { covered[$0] < 0.05 }
        (facts.subjects, facts.focus) = (photo.subject.count, photo.subject.focus)
        facts.subjectShare = Double(on.count) / Double(covered.count)
        guard !on.isEmpty, !around.isEmpty else { return facts }

        func detail(_ area: [Int]) -> Double {
            middle(area.filter { $0 % width > 0 && $0 % width < width - 1 && $0 >= width && $0 < light.count - width }
                .map { abs(4 * light[$0] - light[$0 - 1] - light[$0 + 1] - light[$0 - width] - light[$0 + width]) })
        }
        facts.subjectLight = middle(on.map { light[$0] }) - middle(around.map { light[$0] })
        facts.backgroundLight = Double(around.map { light[$0] }.sorted()[around.count * 3 / 4])
        facts.backgroundDetail = detail(around) / max(detail(on), 0.001)
        if let depth {
            func distance(_ area: [Int]) -> Double { middle(area.map { depth.values[$0 / width * depth.height / height * depth.width + $0 % width * depth.width / width] }) }
            facts.subjectDepth = distance(on) - distance(around)
        }
        return facts
    }
}
