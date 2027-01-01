import CoreImage
import CoreML
import Synchronization
import Vision

/// Finds a photo's sky and water once, and keeps their masks. Land is everything else.
/// DETR finds *which* areas there are and roughly where. Vision's iterative segmenter, seeded with DETR's boxes, draws
/// their edges, and the subject keeps its own edge. See docs/phases/phase-27.md.
final class AreaMasks: Sendable {
    private struct Found {
        /// Sky, then water, as DETR sees them. Nil when there is none.
        var small: [CIImage?]
        /// Vision's edge for each, at the preview size. Nil when Vision could not draw it: then DETR's label is refined.
        var drawn: [CIImage?] = [nil, nil]
        var preview: [CIImage?] = [nil, nil], full: [CIImage?] = [nil, nil]
        /// How much of the photo is sky, water and land.
        var shares: [Double]
        var nature: Double
    }

    private let found = Mutex<Found?>(nil)
    private let task = Mutex<Task<Bool, Never>?>(nil)

    var isFound: Bool { found.withLock { $0 != nil } }

    /// Apple's Core ML version of DETR, from scripts/get-model.sh.
    private static let model = Mutex<MLModel?>(.bundled("DETRResnet50SemanticSegmentationF16P8"))
    /// The model's numbers for its 200 kinds of things. Water is river, sea and other water.
    private static let sky: Set<Int32> = [187], water: Set<Int32> = [148, 155, 178]

    /// Sand, snow, trees, mountains, grass, dirt and rock.
    private static let nature: Set<Int32> = [154, 159, 184, 192, 193, 194, 198]

    /// How much of the photo is land without buildings, 0...1.
    var natureShare: Double { found.withLock { $0?.nature ?? 0 } }

    /// False if the model is missing. Later calls wait for, or reuse, the first one.
    func find(in photo: Photo) async -> Bool {
        let task = task.withLock { task in
            if let task { return task }
            let new = Task.detached(priority: .userInitiated) { await self.search(photo) }
            task = new
            return new
        }
        return await task.value
    }

    private func search(_ photo: Photo) async -> Bool {
        // The subject keeps its edge against sky and water, so it has to be known whenever they are, export included.
        _ = await photo.subject.find(in: photo)
        // Always the unedited SDR photo, so the masks never depend on the edits.
        let guide = photo.plain(fullSize: false)
        guard let result = Self.model.withLock({ $0?.look(at: guide) })?.multiArrayValue, result.dataType == .int32, result.shape.count == 2 else { return false }
        let height = result.shape[0].intValue, width = result.shape[1].intValue, row = result.strides[0].intValue, column = result.strides[1].intValue
        let kinds = result.withUnsafeBufferPointer(ofType: Int32.self) { kinds in (0..<width * height).map { kinds[$0 / width * row + $0 % width * column] } }
        let raw = kinds.map { Self.sky.contains($0) ? 0 : Self.water.contains($0) ? 1 : 2 }
        let areas = Self.withoutIslands(raw, width)
        var drawn: [CIImage?] = [nil, nil]
        for area in 0..<2 { drawn[area] = await Self.draw(area, areas, width, height, on: guide) }
        set(raw, width, height, nature: Double(kinds.count(where: Self.nature.contains)) / Double(kinds.count), drawn: drawn)
        return true
    }

    /// `raw` is 0 for sky, 1 for water and 2 for land, top row first. `drawn` is Vision's edge for each, at the preview size.
    func set(_ raw: [Int], _ width: Int, _ height: Int, nature: Double = 0, drawn: [CIImage?] = [nil, nil]) {
        let areas = Self.withoutIslands(raw, width)
        let shares = (0..<3).map { area in Double(areas.count { $0 == area }) / Double(areas.count) }
        let small = (0..<2).map { area -> CIImage? in
            guard shares[area] > 0 else { return nil }
            let values = areas.map { $0 == area ? Float(1) : 0 }
            return Renderer.shared.bake(CIImage(bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * 4, size: CGSize(width: width, height: height),
                                                format: .Rf, colorSpace: nil), format: .r16Float)
        }
        found.withLock { $0 = Found(small: small, drawn: (0..<2).map { shares[$0] > 0 ? drawn[$0] : nil }, shares: shares, nature: nature) }
    }

    /// Patches under 0.5% of the photo are mostly mistakes. They join the area that surrounds most of them.
    static func withoutIslands(_ raw: [Int], _ width: Int) -> [Int] {
        var areas = raw, isSeen = [Bool](repeating: false, count: raw.count)
        for start in areas.indices where !isSeen[start] {
            let area = areas[start]
            var patch = [start], around = [0, 0, 0], next = 0
            isSeen[start] = true
            while next < patch.count {
                let i = patch[next], x = i % width
                next += 1
                for (isInside, n) in [(x > 0, i - 1), (x < width - 1, i + 1), (i >= width, i - width), (i < areas.count - width, i + width)] where isInside {
                    if areas[n] != area { around[areas[n]] += 1 } else if !isSeen[n] { isSeen[n] = true; patch.append(n) }
                }
            }
            if patch.count * 200 < areas.count, let most = around.max(), most > 0 { for i in patch { areas[i] = around.firstIndex(of: most)! } }
        }
        return areas
    }

    /// The separate patches of one area, largest first, as indices into `areas`.
    static func patches(of area: Int, in areas: [Int], _ width: Int) -> [[Int]] {
        var isSeen = [Bool](repeating: false, count: areas.count), found: [[Int]] = []
        for start in areas.indices where areas[start] == area && !isSeen[start] {
            var patch = [start], next = 0
            isSeen[start] = true
            while next < patch.count {
                let i = patch[next], x = i % width
                next += 1
                for (isInside, n) in [(x > 0, i - 1), (x < width - 1, i + 1), (i >= width, i - width), (i < areas.count - width, i + width)] where isInside && areas[n] == area && !isSeen[n] {
                    isSeen[n] = true
                    patch.append(n)
                }
            }
            found.append(patch)
        }
        return found.sorted { $0.count > $1.count }
    }

    /// One Vision request per patch, seeded with the patch's box, joined. Nil when Vision's model isn't on this Mac yet
    /// (it starts downloading, for the next photo), or when Vision's outline strays far from DETR's: then DETR's is refined instead.
    private static func draw(_ area: Int, _ areas: [Int], _ width: Int, _ height: Int, on guide: CIImage) async -> CIImage? {
        // A sky split by a tree is two patches, and one box over both would let Vision pick just one. Four is plenty.
        let patches = patches(of: area, in: areas, width).prefix(4)
        guard !patches.isEmpty, await segmenterIsReady(),
              let picture = Renderer.shared.export.createCGImage(guide, from: guide.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        let handler = ImageRequestHandler(picture)
        var joined: CIImage?
        for patch in patches {
            let xs = patch.map { $0 % width }, ys = patch.map { $0 / width }
            let box = NormalizedRect(x: Double(xs.min()!) / Double(width), y: 1 - Double(ys.max()! + 1) / Double(height),
                                     width: Double(xs.max()! - xs.min()! + 1) / Double(width), height: Double(ys.max()! - ys.min()! + 1) / Double(height))
            let request = GenerateIterativeSegmentationRequest(seedBox: box)
            request.qualityLevel = .accurate
            guard let observation = try? await handler.perform(request), let cg = try? observation.cgImage else { return nil }
            let mask = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
            joined = joined.map { mask.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? mask
        }
        guard let joined else { return nil }
        let drawn = Renderer.shared.bake(joined.transformed(by: .init(scaleX: guide.extent.width / joined.extent.width, y: guide.extent.height / joined.extent.height))
            .cropped(to: guide.extent), format: .r16Float)
        // On the test photos it was 0.66 to 0.99; lower where Vision rightly cuts around branches DETR covered.
        return agreement(drawn, with: areas.map { $0 == area }, width, height) >= 0.5 ? drawn : nil
    }

    /// How much Vision's outline and DETR's overlap: the shared part over the joined part, 0...1.
    static func agreement(_ drawn: CIImage, with label: [Bool], _ width: Int, _ height: Int) -> Double {
        var values = [Float](repeating: 0, count: width * height)
        let small = drawn.transformed(by: .init(scaleX: Double(width) / drawn.extent.width, y: Double(height) / drawn.extent.height), highQualityDownsample: true)
        Renderer.shared.export.render(small, toBitmap: &values, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .Rf, colorSpace: nil)
        var both = 0, either = 0
        for i in label.indices {
            let isDrawn = values[i] > 0.5
            if isDrawn && label[i] { both += 1 }
            if isDrawn || label[i] { either += 1 }
        }
        return either == 0 ? 0 : Double(both) / Double(either)
    }

    /// Vision downloads the segmenter's model the first time, in about 7 s. Its `assetStatus` says "not ready" even when
    /// the model is there, so this asks for the download, which returns at once when it is there, and waits a second at most.
    /// Photos found during a real download use DETR's outline.
    private static let download = Mutex<Task<Bool, Never>?>(nil)
    private static func segmenterIsReady() async -> Bool {
        let task = download.withLock { task in
            if let task { return task }
            let new = Task.detached(priority: .utility) {
                do { try await GenerateIterativeSegmentationRequest(seedPoint: NormalizedPoint(x: 0.5, y: 0.5)).downloadAssets(); return true } catch { return false }
            }
            task = new
            return new
        }
        let isReady = await withTaskGroup(of: Bool?.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(for: .seconds(1)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        // A failed download may work next time.
        if isReady == false { download.withLock { $0 = nil } }
        return isReady == true
    }

    /// How much of the photo a Sky, Water or Land mask covers, 0...1.
    func share(_ mask: Mask) -> Double {
        guard let area = mask.area else { return 0 }
        return found.withLock { $0?.shares[area] ?? 0 }
    }

    /// Nil when the photo has no such area, or they have not been found yet.
    func image(_ mask: Mask, for photo: Photo, fullSize: Bool) -> CIImage? {
        guard let area = mask.area, share(mask) > 0 else { return nil }
        let parts = (0..<2).map { refined($0, photo, fullSize) }
        guard let extent = parts.compactMap({ $0?.extent }).first else { return CIImage.white.cropped(to: photo.plain(fullSize: fullSize).extent) }
        let none = CIImage.black.cropped(to: extent)
        let subject = photo.subject.image(for: photo, fullSize: fullSize).map {
            $0.transformed(by: .init(scaleX: extent.width / $0.extent.width, y: extent.height / $0.extent.height)).cropped(to: extent)
        } ?? none
        let shares = (0..<2).map { Kernels.areaShare(parts[$0] ?? none, parts[1 - $0] ?? none, subject) }
        return area < 2 ? shares[area] : Kernels.landMask(shares[0], shares[1])
    }

    private func refined(_ area: Int, _ photo: Photo, _ fullSize: Bool) -> CIImage? {
        let part: WritableKeyPath<Found, [CIImage?]> = fullSize ? \.full : \.preview
        guard let kept = found.withLock({ $0 }), let small = kept.small[area] else { return nil }
        if let ready = kept[keyPath: part][area] { return ready }
        // Not inside the lock: the canvas asks `isFound` meanwhile.
        let guide = photo.plain(fullSize: fullSize)
        let shaped = kept.drawn[area].map { Self.edge($0, guide: guide) } ?? SubjectMask.refine(small, guide: guide)
        let new = Renderer.shared.bake(shaped, format: .r16Float, precise: true)
        found.withLock { $0?[keyPath: part][area] = new }
        return new
    }

    /// Vision's edge at any size: stretched, then fitted to the photo's own edges. The radius is 4 px at the preview's
    /// 2560 px and grows with the size, so preview and export match.
    static func edge(_ drawn: CIImage, guide: CIImage) -> CIImage {
        let extent = guide.extent, radius = 4 * max(1, max(extent.width, extent.height) / Photo.proxyLongEdge)
        return drawn.transformed(by: .init(scaleX: extent.width / drawn.extent.width, y: extent.height / drawn.extent.height))
            .applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": guide, kCIInputRadiusKey: radius, "inputEpsilon": 0.001])
            .applyingFilter("CIColorClamp").cropped(to: extent)
    }

    func releaseFull() { found.withLock { $0?.full = [nil, nil] } }
}

private extension Mask {
    var area: Int? {
        switch self {
        case .sky: 0
        case .water: 1
        case .land: 2
        default: nil
        }
    }
}
