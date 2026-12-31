import CoreImage
import CoreML
import Synchronization

/// Finds a photo's sky and water once, and keeps their masks. Land is everything else.
final class AreaMasks: Sendable {
    private struct Found {
        /// Sky, then water, as the model sees them. Nil when there is none.
        var small: [CIImage?]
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
            let new = Task.detached(priority: .userInitiated) { self.search(photo) }
            task = new
            return new
        }
        return await task.value
    }

    private func search(_ photo: Photo) -> Bool {
        // Always the unedited SDR photo, so the masks never depend on the edits.
        let guide = photo.plain(fullSize: false)
        guard let result = Self.model.withLock({ $0?.look(at: guide) })?.multiArrayValue, result.dataType == .int32, result.shape.count == 2 else { return false }
        let height = result.shape[0].intValue, width = result.shape[1].intValue, row = result.strides[0].intValue, column = result.strides[1].intValue
        let kinds = result.withUnsafeBufferPointer(ofType: Int32.self) { kinds in (0..<width * height).map { kinds[$0 / width * row + $0 % width * column] } }
        set(kinds.map { Self.sky.contains($0) ? 0 : Self.water.contains($0) ? 1 : 2 }, width, height, nature: Double(kinds.count(where: Self.nature.contains)) / Double(kinds.count))
        return true
    }

    /// `raw` is 0 for sky, 1 for water and 2 for land, top row first.
    func set(_ raw: [Int], _ width: Int, _ height: Int, nature: Double = 0) {
        let areas = Self.withoutIslands(raw, width)
        let shares = (0..<3).map { area in Double(areas.count { $0 == area }) / Double(areas.count) }
        let small = (0..<2).map { area -> CIImage? in
            guard shares[area] > 0 else { return nil }
            let values = areas.map { $0 == area ? Float(1) : 0 }
            return Renderer.shared.bake(CIImage(bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * 4, size: CGSize(width: width, height: height),
                                                format: .Rf, colorSpace: nil), format: .r16Float)
        }
        found.withLock { $0 = Found(small: small, shares: shares, nature: nature) }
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

    /// How much of the photo a Sky, Water or Land mask covers, 0...1.
    func share(_ mask: Mask) -> Double {
        guard let area = mask.area else { return 0 }
        return found.withLock { $0?.shares[area] ?? 0 }
    }

    /// Nil when the photo has no such area, or they have not been found yet.
    func image(_ mask: Mask, for photo: Photo, fullSize: Bool) -> CIImage? {
        guard let area = mask.area, share(mask) > 0 else { return nil }
        guard mask == .land else { return refined(area, photo, fullSize) }
        let parts = (0..<2).compactMap { refined($0, photo, fullSize) }
        guard let first = parts.first else { return CIImage.white.cropped(to: photo.plain(fullSize: fullSize).extent) }
        return Kernels.landMask(first, parts.count > 1 ? parts[1] : CIImage.black.cropped(to: first.extent))
    }

    private func refined(_ area: Int, _ photo: Photo, _ fullSize: Bool) -> CIImage? {
        let part: WritableKeyPath<Found, [CIImage?]> = fullSize ? \.full : \.preview
        guard let kept = found.withLock({ $0 }), let small = kept.small[area] else { return nil }
        if let ready = kept[keyPath: part][area] { return ready }
        // Not inside the lock: the canvas asks `isFound` meanwhile.
        let new = Renderer.shared.bake(SubjectMask.refine(small, guide: photo.plain(fullSize: fullSize)), format: .r16Float, precise: true)
        found.withLock { $0?[keyPath: part][area] = new }
        return new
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
