import CoreImage
import Synchronization
import Vision

/// Finds a photo's subject once and keeps the mask for every Subject and Background edit.
final class SubjectMask: Sendable {
    private struct Found {
        /// Everyone together.
        var all: Version
        /// Each on their own, for focusing on one of them. Empty when there is only one.
        var single: [Version]
        var focus: CGPoint
    }
    private struct Version {
        var small: CIImage, preview: CIImage? = nil, full: CIImage? = nil
        /// Top row first.
        var values: [Float], width, height: Int

        func contains(_ p: CGPoint) -> Bool {
            guard p.x >= 0, p.x < 1, p.y > 0, p.y <= 1 else { return false }
            return values[Int((1 - p.y) * Double(height)) * width + Int(p.x * Double(width))] > 0.5
        }
    }

    private let found = Mutex<Found?>(nil)
    private let task = Mutex<Task<Bool, Never>?>(nil)

    var isFound: Bool { found.withLock { $0 != nil } }

    /// True if there is a subject. Later calls wait for, or reuse, the first one.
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
        // Always the unedited SDR photo, so the mask never depends on the edits.
        let guide = photo.plain(fullSize: false)
        guard let picture = Renderer.shared.export.createCGImage(guide, from: guide.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!),
              let result = try? await ImageRequestHandler(picture).perform(GenerateForegroundInstanceMaskRequest()), !result.allInstances.isEmpty,
              var all = Self.version(result, result.allInstances) else { return false }
        all.preview = Renderer.shared.bake(Self.refine(all.small, guide: guide), format: .r16Float, precise: true)
        let single = result.allInstances.count > 1 ? result.allInstances.compactMap { Self.version(result, [$0]) } : []
        found.withLock { $0 = Found(all: all, single: single, focus: Self.middle(of: all)) }
        return true
    }

    private static func version(_ result: InstanceMaskObservation, _ instances: IndexSet) -> Version? {
        guard let buffer = try? result.generateMask(for: instances) else { return nil }
        let small = Renderer.shared.bake(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()]), format: .r16Float)
        let width = Int(small.extent.width), height = Int(small.extent.height)
        var values = [Float](repeating: 0, count: width * height)
        Renderer.shared.export.render(small, toBitmap: &values, rowBytes: width * 4, bounds: small.extent, format: .Rf, colorSpace: nil)
        return Version(small: small, values: values, width: width, height: height)
    }

    /// The point on the subject closest to its middle. The middle itself can miss, as with a ring.
    private static func middle(of mask: Version) -> CGPoint {
        let inside = mask.values.indices.filter { mask.values[$0] > 0.5 }.map { (x: $0 % mask.width, y: $0 / mask.width) }
        guard !inside.isEmpty else { return CGPoint(x: 0.5, y: 0.5) }
        let x = inside.reduce(0) { $0 + $1.x } / inside.count, y = inside.reduce(0) { $0 + $1.y } / inside.count
        let p = inside.min { ($0.x - x) * ($0.x - x) + ($0.y - y) * ($0.y - y) < ($1.x - x) * ($1.x - x) + ($1.y - y) * ($1.y - y) }!
        return CGPoint(x: (Double(p.x) + 0.5) / Double(mask.width), y: 1 - (Double(p.y) + 0.5) / Double(mask.height))
    }

    /// Where to focus first. Nil when there is no subject.
    var focus: CGPoint? { found.withLock { $0?.focus } }

    var count: Int { found.withLock { $0.map { max($0.single.count, 1) } ?? 0 } }

    /// Which subject is at this point: -1 when there is only one, nil when there is none.
    func instance(at p: CGPoint) -> Int? {
        found.withLock { found in
            guard let found, found.all.contains(p) else { return nil }
            return found.single.firstIndex { $0.contains(p) } ?? -1
        }
    }

    func small(_ instance: Int) -> CIImage? { found.withLock { instance < 0 ? $0?.all.small : $0?.single[instance].small } }

    /// The refined mask at preview size or full size. Nil when there is no subject. `instance` is from `instance(at:)`.
    func image(for photo: Photo, instance: Int = -1, fullSize: Bool) -> CIImage? {
        guard let mask = found.withLock({ instance < 0 ? $0?.all : $0?.single[instance] }) else { return nil }
        if let ready = fullSize ? mask.full : mask.preview { return ready }
        // Not inside the lock: the canvas asks `isFound` meanwhile.
        let new = Renderer.shared.bake(Self.refine(mask.small, guide: photo.plain(fullSize: fullSize)), format: .r16Float, precise: true)
        let part: WritableKeyPath<Version, CIImage?> = fullSize ? \.full : \.preview
        return found.withLock { found in
            if instance < 0 { found?.all[keyPath: part] = new } else { found?.single[instance][keyPath: part] = new }
            return new
        }
    }

    func releaseFull() {
        found.withLock { found in
            found?.all.full = nil
            for i in found?.single.indices ?? 0..<0 { found?.single[i].full = nil }
        }
    }

    /// Moves the mask's edge onto the photo's. Clamping between a shrunk and a grown copy keeps
    /// solid areas solid. Values were chosen by testing: see docs/research.md, "Subject masks".
    /// `lock` is how far the edge may move, in pixels of the small mask. Lens blur uses this for depth too.
    /// Bake the result with `precise`: in 16-bit, `CIGuidedFilter` leaves squares in smooth skies and water.
    static func refine(_ small: CIImage, guide: CIImage, lock: Double = 6, soften: Double = 1) -> CIImage {
        let extent = guide.extent
        func enlarge(_ image: CIImage) -> CIImage {
            image.transformed(by: .init(scaleX: extent.width / image.extent.width, y: extent.height / image.extent.height))
        }
        // The filter has no typed Swift version.
        let refined = small.applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": guide, kCIInputRadiusKey: 4, "inputEpsilon": 0.001])
        func edge(_ filter: String) -> CIImage {
            enlarge(small.clampedToExtent().applyingFilter(filter, parameters: [kCIInputRadiusKey: lock])
                .applyingGaussianBlur(sigma: soften).cropped(to: small.extent))
        }
        return enlarge(refined.applyingFilter("CIColorClamp"))
            .applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: edge("CIMorphologyMaximum")])
            .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: edge("CIMorphologyMinimum")])
            .cropped(to: extent)
    }
}
