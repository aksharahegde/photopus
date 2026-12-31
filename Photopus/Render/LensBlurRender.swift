import CoreImage
import Foundation

extension LensBlur {
    var isActive: Bool { enabled && intensity > 0 }
    /// Fraction of the photo's long edge, for the most blurred areas.
    var radius: Double { intensity / 100 * 0.04 }
    /// Stands in for an edit's id where the canvas names what is being dragged.
    static let step = UUID()

    /// How much each part is blurred, for the two modes with a shape. Nil in Auto, which needs a photo.
    func shapeAmounts(in extent: CGRect) -> BlurAmounts? {
        switch (mode, manualGeometry) {
        case (.radial, .radialGradient(let center, let radii, let rotation, _, _)?):
            return Mask.radialGradient(center: center, radii: radii, rotation: rotation, feather: falloff / 100, inverted: true).gradient(in: extent).map { BlurAmounts(far: $0) }
        case (.linear, .linearGradient(let start, let end, _)?):
            func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: extent.minX + p.x * extent.width, y: extent.minY + p.y * extent.height) }
            let a = pixel(start), b = pixel(end), half = max(hypot(b.x - a.x, b.y - a.y) / 2, 1)
            return Kernels.bandMask.apply(extent: extent, arguments: [
                CIVector(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), CIVector(x: (b.x - a.x) / 2 / half / half, y: (b.y - a.y) / 2 / half / half),
                Float(min(1 - falloff / 100, 1 - 1 / half))]).map { BlurAmounts(far: $0) }
        default: return nil
        }
    }
}

/// How much to blur, 0...1 of the full radius. The images may be any size.
struct BlurAmounts {
    /// In front of the focus. Nil when nothing is.
    var near: CIImage?
    /// Behind it.
    var far: CIImage
    /// Stays sharp whatever its depth.
    var subject: CIImage?
}

/// The blurred photo: what is at or behind the focus, and what is in front of it, with alpha.
struct BlurLayers { var behind: CIImage, front: CIImage? }

extension Photo {
    struct LayersKey {
        var state: EditDocumentState, samples: Int, hasSubject, hasDepth: Bool
        func isSame(as other: LayersKey) -> Bool { state == other.state && hasSubject == other.hasSubject && hasDepth == other.hasDepth }
    }

    /// Kept until something changes, so zooming and panning do not blur again.
    func blurLayers(_ state: EditDocumentState, samples: Int, make: () -> BlurLayers) -> BlurLayers {
        let key = LayersKey(state: state, samples: samples, hasSubject: subject.isFound, hasDepth: depth.found != nil)
        // Better ones will do, such as while a vignette is dragged.
        if let (old, layers) = layersCache.withLock({ $0 }), old.samples >= samples, old.isSame(as: key) { return layers }
        let layers = make()
        layersCache.withLock { $0 = (key, layers) }
        return layers
    }

    struct BlurKey: Equatable { var focus: CGPoint, falloff: Double, subject: Int? }

    /// `isDragging` saves 3 ms with less exact edges, which are replaced when the drag ends.
    func blurAmounts(_ blur: LensBlur, in extent: CGRect, isDragging: Bool = false) -> BlurAmounts? {
        guard blur.mode == .auto else { return blur.shapeAmounts(in: extent) }
        guard let depth = depth.found else { return nil }
        let subject = subject.instance(at: blur.focusPoint), key = BlurKey(focus: blur.focusPoint, falloff: blur.falloff, subject: subject)
        var amounts = blurCache.withLock { cached in
            if let (old, isPrecise, amounts) = cached, old == key, isPrecise || isDragging { return amounts }
            let new = Self.amounts(depth, blur, subject: subject.flatMap { self.subject.small($0) }, precise: !isDragging)
            cached = (key, !isDragging, new)
            return new
        }
        amounts.subject = subject.flatMap { self.subject.image(for: self, instance: $0, fullSize: max(extent.width, extent.height) > Self.proxyLongEdge) }
        return amounts
    }

    private static func amounts(_ found: DepthMap.Found, _ blur: LensBlur, subject: CIImage?, precise: Bool) -> BlurAmounts {
        let focus = found.depth(at: blur.focusPoint), zone: Float = 0.06, falloff = Float(0.05 + 0.8 * blur.falloff / 100)
        var depth = found.small
        let extent = depth.extent
        func morph(_ image: CIImage, _ filter: String, _ radius: Double) -> CIImage {
            image.clampedToExtent().applyingFilter(filter, parameters: [kCIInputRadiusKey: radius]).cropped(to: image.extent)
        }
        if let subject {
            // The subject's soft edge would count as blurred. Continue the surroundings behind it instead.
            let hole = morph(subject.transformed(by: .init(scaleX: extent.width / subject.extent.width, y: extent.height / subject.extent.height)).cropped(to: extent), "CIMorphologyMaximum", 6)
            let blurred = Kernels.depthHole(depth, hole).clampedToExtent().applyingGaussianBlur(sigma: 20).cropped(to: extent)
            depth = Kernels.depthFill(blurred, depth, hole.clampedToExtent().applyingGaussianBlur(sigma: 1.5).cropped(to: extent))
        }
        let both = Renderer.shared.bake(Kernels.blurAmounts(depth, focus, zone, falloff), waits: false)
        let closed = morph(morph(Kernels.blurTotal(both), "CIMorphologyMaximum", 3), "CIMorphologyMinimum", 3)
        func finish(_ image: CIImage) -> CIImage {
            // A precise bake uses another queue, so what it reads has to be finished.
            Renderer.shared.bake(SubjectMask.refine(Renderer.shared.bake(image, format: .r16Float, waits: precise), guide: found.guide, lock: 3, soften: 0.7), format: .r16Float, precise: precise)
        }
        return BlurAmounts(near: focus + zone < 1 ? finish(both) : nil, far: finish(Kernels.blurFarClosed(both, closed)))
    }
}

extension RenderGraph {
    /// The gather always runs at this size, whatever the output. Faster than following the output, and the export
    /// matches the preview. Sharp areas still come from the image itself.
    private static func gatherLongEdge(_ samples: Int) -> Double { samples < 100 ? 960 : 1280 } // smaller while dragging

    /// From half a pixel to two and a half on the preview image, where sharp turns into blurred. Fractions of the full radius.
    private static func limits(_ blur: LensBlur) -> (low: Double, high: Double) { (0.5 / 2560 / blur.radius, 2.5 / 2560 / blur.radius) }

    private static func fit(_ image: CIImage, _ target: CGRect) -> CIImage {
        guard image.extent != target else { return image }
        return image.clampedToExtent().transformed(by: .init(scaleX: target.width / image.extent.width, y: target.height / image.extent.height),
                                                   highQualityDownsample: image.extent.width > target.width).cropped(to: target)
    }

    private static func none(_ extent: CGRect) -> CIImage { CIImage(color: .clear).cropped(to: extent) }

    /// Draws the blurred photo. Everything is rendered whole, one step at a time: Core Image's wide filters give
    /// slightly different results for different parts of an image, which would show as seams.
    static func blurLayers(_ image: CIImage, _ blur: LensBlur, _ amounts: BlurAmounts, samples: Int) -> BlurLayers {
        let bake = { Renderer.shared.bake($0, waits: false) }
        let long = max(image.extent.width, image.extent.height), k = min(1, gatherLongEdge(samples) / long)
        let small = CGRect(x: 0, y: 0, width: (image.extent.width * k).rounded(), height: (image.extent.height * k).rounded())
        let tiny = CGRect(x: 0, y: 0, width: (small.width / 4).rounded(), height: (small.height / 4).rounded())
        let radius = blur.radius * long * k, reach = radius + 2, boost = Float(blur.highlightBoost / 100 * 16)
        let edges = CIVector(x: limits(blur).low * radius, y: limits(blur).high * radius)
        let source = bake(fit(image, small))
        let field = bake(Kernels.blurField(fit(amounts.near ?? none(small), small), fit(amounts.far, small), fit(amounts.subject ?? none(small), small)))

        /// The largest near amount within one radius.
        let most = amounts.near.map {
            let filtered = bake(fit($0, tiny)).clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius / 4 + 2])
            return bake(fit(filtered.applyingGaussianBlur(sigma: 1).cropped(to: tiny), small))
        }
        func gather(_ kernel: CIKernel, _ extra: [CIImage], soften: Double) -> CIImage {
            let inputs = ([source, field, most ?? none(small)] + extra).map { $0.clampedToExtent() }
            let result = kernel.apply(extent: small, roiCallback: { _, r in r.insetBy(dx: -reach, dy: -reach) },
                                      arguments: inputs + [Float(radius), edges, Float(samples), boost])!
            // Hides the last trace of the sample pattern.
            return Renderer.shared.bake(result.clampedToExtent().applyingGaussianBlur(sigma: soften).cropped(to: small))
        }
        guard let most else { return BlurLayers(behind: gather(Kernels.blurBehind, [none(small)], soften: 0.7), front: nil) }
        let open = bake(fit(Kernels.blurOpen(source, field, most, Float(radius), edges), tiny))
        let fill = bake(fit(open.clampedToExtent().applyingGaussianBlur(sigma: max(radius / 4 * 0.6, 1)).cropped(to: tiny), small))
        return BlurLayers(behind: gather(Kernels.blurBehind, [fill], soften: 0.7), front: gather(Kernels.blurFront, [], soften: max(0.7, radius / 24)))
    }

    static func compose(_ image: CIImage, _ blur: LensBlur, _ amounts: BlurAmounts, _ layers: BlurLayers) -> CIImage {
        let full = image.extent
        return Kernels.blurCompose(image, fit(layers.behind, full), layers.front.map { fit($0, full) } ?? CIImage(color: .clear).cropped(to: full),
                                   fit(amounts.near ?? none(full), full), fit(amounts.far, full), fit(amounts.subject ?? none(full), full),
                                   CIVector(x: limits(blur).low, y: limits(blur).high))
    }

    /// Blur carries bright light out of the area it was made in, so the map of possible brightness has to grow with it.
    static func spread(_ peak: Peak, by blur: LensBlur) -> Peak {
        guard blur.isActive, let map = peak.map else { return peak }
        let k = min(1, 320 / max(map.extent.width, map.extent.height)), radius = blur.radius * 320 + 3
        let small = map.transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true)
        let grown = Renderer.shared.bake(small.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: radius]).applyingGaussianBlur(sigma: 1)
            .cropped(to: small.extent))
        return Peak(highest: peak.highest, map: Kernels.largerRed(map, fit(grown, map.extent)))
    }
}
