import CoreImage
import CoreML
import Synchronization
import Vision

/// Finds a photo's sky, water, plants, buildings and ground once, and keeps their masks. Land is everything but sky and water.
/// DETR finds *which* areas there are and roughly where. Vision's iterative segmenter, seeded with DETR's boxes, draws
/// their edges, and the subject keeps its own edge. See docs/phases/phase-27.md and phase-30.md.
///
/// Areas are numbered 0 sky, 1 water, 2 the rest of the land, 3 plants, 4 buildings, 5 ground.
final class AreaMasks: Sendable {
    private struct Found {
        /// Each area as DETR sees it, by number. Nil when there is none, and always for the rest of the land.
        var small: [CIImage?]
        /// Vision's edge for each, at the preview size. Nil when Vision could not draw it: then DETR's label is refined.
        var drawn: [CIImage?] = AreaMasks.none
        var preview = AreaMasks.none, full = AreaMasks.none
        /// How much of the photo each area is. The rest of the land's share is all of land: everything but sky and water.
        var shares: [Double]
        var nature: Double
        /// DETR's areas after islands, top row first, for drawing the parts later.
        var areas: [Int], width: Int, height: Int
        /// Plants, buildings and ground are drawn only when an edit first needs them: drawing them with sky and water
        /// made every search, Auto's included, 0.2 to 0.7 s slower. See docs/phases/phase-30.md.
        var arePartsDrawn: Bool
    }

    private let found = Mutex<Found?>(nil)
    private let task = Mutex<Task<Bool, Never>?>(nil), partsTask = Mutex<Task<Bool, Never>?>(nil)

    var isFound: Bool { found.withLock { $0 != nil } }
    var arePartsFound: Bool { found.withLock { $0?.arePartsDrawn == true } }

    /// Apple's Core ML version of DETR, from scripts/get-model.sh.
    private static let model = Mutex<MLModel?>(.bundled("DETRResnet50SemanticSegmentationF16P8"))
    /// The model's numbers for its 200 kinds of things. Water is river, sea and other water.
    private static let sky: Set<Int32> = [187], water: Set<Int32> = [148, 155, 178]
    /// Tree, grass, flower and potted plant.
    private static let plants: Set<Int32> = [184, 193, 119, 64]
    /// House, building, roof, walls, door, windows, stairs, bridge and tent.
    private static let buildings: Set<Int32> = [128, 197, 151, 171, 175, 176, 177, 199, 112, 180, 181, 161, 95, 166]
    /// Sand, snow, dirt, gravel, rock, mountain, road, pavement, railroad, platform, playing field, floors and rug.
    private static let ground: Set<Int32> = [154, 159, 194, 125, 198, 192, 149, 191, 147, 144, 145, 118, 190, 200]

    static let none = [CIImage?](repeating: nil, count: 6)
    /// The areas with masks of their own: all but the rest of the land.
    static let drawable = [0, 1, 3, 4, 5], parts = [3, 4, 5]
    static func area(of kind: Int32) -> Int {
        sky.contains(kind) ? 0 : water.contains(kind) ? 1 : plants.contains(kind) ? 3 : buildings.contains(kind) ? 4 : ground.contains(kind) ? 5 : 2
    }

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
        let raw = kinds.map(Self.area(of:))
        let areas = Self.areas(raw, width)
        var drawn = Self.none
        for area in [0, 1] { drawn[area] = await Self.draw(area, areas, width, height, on: guide) }
        set(raw, width, height, nature: Double(kinds.count(where: Self.nature.contains)) / Double(kinds.count), drawn: drawn, arePartsDrawn: false)
        return true
    }

    /// Plants, buildings and ground, with Vision's edges. False if the areas can't be found. Later calls wait for, or reuse, the first one.
    func findParts(in photo: Photo) async -> Bool {
        guard await find(in: photo) else { return false }
        let task = partsTask.withLock { task in
            if let task { return task }
            let new = Task.detached(priority: .userInitiated) { await self.drawParts(photo) }
            task = new
            return new
        }
        return await task.value
    }

    private func drawParts(_ photo: Photo) async -> Bool {
        guard let kept = found.withLock({ $0 }) else { return false }
        guard !kept.arePartsDrawn else { return true }
        let guide = photo.plain(fullSize: false)
        var drawn = kept.drawn
        for area in Self.parts where kept.small[area] != nil { drawn[area] = await Self.draw(area, kept.areas, kept.width, kept.height, on: guide) }
        found.withLock { found in
            guard var kept = found else { return }
            // Nothing of the parts is cached yet: `image` gives none until now.
            (kept.drawn, kept.arePartsDrawn) = (drawn, true)
            found = kept
        }
        return true
    }

    /// `raw` is each pixel's area by number, top row first. `drawn` is Vision's edge for each, at the preview size.
    func set(_ raw: [Int], _ width: Int, _ height: Int, nature: Double = 0, drawn: [CIImage?] = AreaMasks.none, arePartsDrawn: Bool = true) {
        let areas = Self.areas(raw, width)
        var shares = (0..<6).map { area in Double(areas.count { $0 == area }) / Double(areas.count) }
        shares[2] = Double(areas.count { $0 >= 2 }) / Double(areas.count)
        let small = (0..<6).map { area -> CIImage? in
            guard area != 2, shares[area] > 0 else { return nil }
            let values = areas.map { $0 == area ? Float(1) : 0 }
            return Renderer.shared.bake(CIImage(bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * 4, size: CGSize(width: width, height: height),
                                                format: .Rf, colorSpace: nil), format: .r16Float)
        }
        found.withLock {
            $0 = Found(small: small, drawn: (0..<6).map { small[$0] != nil ? drawn[$0] : nil }, shares: shares, nature: nature,
                       areas: areas, width: width, height: height, arePartsDrawn: arePartsDrawn)
        }
    }

    /// Islands joined in two passes. Sky and water come out exactly as they did before plants, buildings and ground had
    /// areas of their own: a small house on the horizon, now its own patch, must not join the sky around it.
    static func areas(_ raw: [Int], _ width: Int) -> [Int] {
        let open = withoutIslands(raw.map { min($0, 2) }, width)
        // Land keeps its part. A sky or water island that became land starts as the rest of the land.
        let parts = zip(open, raw).map { open, raw in open == 2 ? max(raw, 2) : open }
        return withoutIslands(parts, width, leaving: [0, 1])
    }

    /// Patches under 0.5% of the photo are mostly mistakes. They join the area that surrounds most of them.
    /// Areas in `leaving` are neither joined nor joined to.
    static func withoutIslands(_ raw: [Int], _ width: Int, leaving: Set<Int> = []) -> [Int] {
        var areas = raw, isSeen = [Bool](repeating: false, count: raw.count)
        for start in areas.indices where !isSeen[start] && !leaving.contains(areas[start]) {
            let area = areas[start]
            var patch = [start], around = [Int](repeating: 0, count: 6), next = 0
            isSeen[start] = true
            while next < patch.count {
                let i = patch[next], x = i % width
                next += 1
                for (isInside, n) in [(x > 0, i - 1), (x < width - 1, i + 1), (i >= width, i - width), (i < areas.count - width, i + width)] where isInside {
                    if areas[n] != area { if !leaving.contains(areas[n]) { around[areas[n]] += 1 } } else if !isSeen[n] { isSeen[n] = true; patch.append(n) }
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

    /// How much of the photo an area's mask covers, 0...1.
    func share(_ mask: Mask) -> Double {
        guard let area = mask.area else { return 0 }
        return found.withLock { $0?.shares[area] ?? 0 }
    }

    /// Nil when the photo has no such area, or they have not been found yet: for plants, buildings and ground, see `findParts`.
    func image(_ mask: Mask, for photo: Photo, fullSize: Bool) -> CIImage? {
        guard let area = mask.area, share(mask) > 0, area <= 2 || arePartsFound else { return nil }
        // Sky and water are all land needs. A land part also needs the other parts.
        let wanted = area <= 2 ? [0, 1] : Self.drawable
        let parts = (0..<6).map { wanted.contains($0) ? refined($0, photo, fullSize) : nil }
        // Land, with neither sky nor water, is the whole photo.
        guard let extent = parts.compactMap({ $0?.extent }).first else { return CIImage.white.cropped(to: photo.plain(fullSize: fullSize).extent) }
        let none = CIImage.black.cropped(to: extent)
        let subject = photo.subject.image(for: photo, fullSize: fullSize).map {
            $0.transformed(by: .init(scaleX: extent.width / $0.extent.width, y: extent.height / $0.extent.height)).cropped(to: extent)
        } ?? none
        let shares = (0..<2).map { Kernels.areaShare(parts[$0] ?? none, parts[1 - $0] ?? none, subject) }
        if area < 2 { return shares[area] }
        let land = Kernels.landMask(shares[0], shares[1])
        guard area > 2 else { return land }
        // Sky and water come first, so they stay exactly as they are. The parts share what is left of the land.
        let others = [3, 4, 5].filter { $0 != area }.map { parts[$0] ?? none }
        return Kernels.partShare(parts[area] ?? none, others[0], others[1], land, subject)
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

    func releaseFull() { found.withLock { $0?.full = Self.none } }
}

private extension Mask {
    var area: Int? {
        switch self {
        case .sky: 0
        case .water: 1
        case .land: 2
        case .plants: 3
        case .buildings: 4
        case .ground: 5
        default: nil
        }
    }
}
