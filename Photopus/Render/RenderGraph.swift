import CoreImage

/// Turns an edit into an image. Preview, export and tests all call `build`, which keeps them matching.
enum RenderGraph {
    /// Draws a mask over the given area. Nil means the edit has nothing to act on, such as a photo without a subject.
    typealias MaskSource = (Mask, CGRect) -> CIImage?

    /// `source` is always the whole photo, at any size. Every radius is relative to its long edge,
    /// so a small preview and a full-size export get the same look.
    /// `isDecodedRAW` means exposure and white balance were already applied by the RAW decoder.
    /// `guide` is the same photo at preview size. Clarity needs to see the whole photo, and reading that from
    /// the guide means a full-size render only touches the part being drawn.
    /// `depth` is `DepthMap.Found.small` when it is known: added haze grows with it.
    static func build(_ state: EditDocumentState, source: CIImage, guide: CIImage? = nil, depth: CIImage? = nil, isDecodedRAW: Bool = false,
                      mask: MaskSource = { $0.gradient(in: $1) }) -> CIImage {
        let a = global(state, isDecodedRAW)
        return apply(state.localEdits, to: adjust(source, a, guide: guide, depth: depth), guide: guide.map { adjust($0, a, depth: depth) }, depth: depth, mask: mask)
        // `Renderer` adds lens blur, black & white, crop and vignette, in PRD §6 order.
    }

    private static func global(_ state: EditDocumentState, _ isDecodedRAW: Bool) -> LayerAdjustment {
        var a = state.globalAdjustments
        if isDecodedRAW { (a.exposure, a.temperature, a.tint) = (0, 0, 0) }
        return a
    }

    /// Local edits stack in list order.
    static func apply(_ edits: some Sequence<LocalEdit>, to image: CIImage, guide: CIImage? = nil, depth: CIImage? = nil, mask: MaskSource) -> CIImage {
        func one(_ edit: LocalEdit, _ image: CIImage, _ guide: CIImage?) -> CIImage {
            let edited = adjust(image, edit.adjustments, guide: guide, depth: depth)
            guard edited !== image, let area = mask(edit.mask, image.extent) else { return image }
            return Kernels.blendEdit(image, edited, area, Float(edit.opacity))
        }
        var (image, guide) = (image, guide)
        for edit in edits where edit.isEnabled && edit.opacity > 0 {
            image = one(edit, image, guide)
            guide = guide.map { one(edit, $0, nil) }
        }
        return image
    }

    /// The brightest value possible after grading, so the roll-off grows smoothly with the edit.
    struct Peak {
        /// The highest value anywhere.
        var highest: Double
        /// Per pixel, only when local edits make areas differ. One value for the whole photo would let
        /// a brighter face dim the sky.
        var map: CIImage?
    }

    static func peak(_ state: EditDocumentState, source: Double, isDecodedRAW: Bool = false, extent: CGRect,
                     mask: MaskSource = { $0.gradient(in: $1) }) -> Peak {
        func raised(_ peak: Double, _ a: LayerAdjustment) -> Double { max(1, ToneCurve(a)(peak) * exp2(a.highlightGrade.luminance / 100)) }
        var result = Peak(highest: raised(source, global(state, isDecodedRAW)))
        for edit in state.localEdits where edit.isEnabled && edit.opacity > 0 {
            let a = edit.adjustments, t = ToneCurve(a), after = raised(result.highest, a)
            let isNeutral = t == ToneCurve(LayerAdjustment()) && a.highlightGrade.luminance == 0
            // Without a map every pixel has the same value, so an edit that keeps it needs no map either.
            guard !isNeutral, result.map != nil || after != result.highest, let area = mask(edit.mask, extent) else { continue }
            let before = result.map ?? CIImage(color: CIColor(red: result.highest, green: 0, blue: 0, colorSpace: Renderer.workingSpace)!).cropped(to: extent)
            result.map = Kernels.raisePeak(before, area, Float(edit.opacity), Float(t.exposure), Float(t.contrast), Float(t.highlights),
                                           Float(t.shadows), Float(t.whites), Float(t.blacks), Float(exp2(a.highlightGrade.luminance / 100)))
            result.highest = max(result.highest, after)
        }
        return result
    }

    /// The last step for canvas and export. `target` is 1.0 for SDR, or the headroom to fill for HDR.
    static func output(_ image: CIImage, target: Double, peak: Peak) -> CIImage {
        let target = Float(max(target, 1))
        let fitted = peak.map.map { Kernels.rollOffMasked(image, $0, target) } ?? Kernels.rollOff(image, target, Float(max(peak.highest, 1)))
        // The source's headroom label would otherwise stick, and exporters would tone-map again.
        return fitted.settingContentHeadroom(target)
    }

    static func adjust(_ input: CIImage, _ a: LayerAdjustment, guide: CIImage? = nil, depth: CIImage? = nil) -> CIImage {
        let extent = input.extent
        let longEdge = max(extent.width, extent.height)
        var image = input

        // Cached: three blurs at full size are the slowest part of the chain, and the sliders after it change more often.
        if a.noiseReduction > 0 { image = denoised(image, amount: a.noiseReduction / 100, longEdge: longEdge).insertingIntermediate() }
        if a.dehaze != 0 { image = dehazed(image, base: guide, depth: depth, amount: a.dehaze / 100) }
        image = WhiteBalance.applied(to: image, temperature: a.temperature, tint: a.tint)
        if ToneCurve(a) != ToneCurve(LayerAdjustment()) {
            let t = ToneCurve(a)
            image = Kernels.tone(image, Float(t.exposure), Float(t.contrast), Float(t.highlights),
                                 Float(t.shadows), Float(t.whites), Float(t.blacks))
        }
        if a.saturation != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + a.saturation / 100])
        }
        if a.vibrance != 0 {
            image = image.applyingFilter("CIVibrance", parameters: ["inputAmount": a.vibrance / 100])
        }
        if !(a.shadowGrade.isNeutral && a.midtoneGrade.isNeutral && a.highlightGrade.isNeutral) {
            image = Kernels.grade(image, a.shadowGrade.vector, a.midtoneGrade.vector, a.highlightGrade.vector)
        }
        if a.clarity != 0 {
            // The guide needs the same changes up to this point.
            var before = a
            (before.clarity, before.sharpening) = (0, 0)
            image = clarity(image.insertingIntermediate(), base: guide.map { adjust($0, before, depth: depth) }, amount: a.clarity / 100)
        }
        if a.sharpening != 0 {
            let radius = longEdge * 0.0005, reach = ceil(radius * 1.5) + 1
            image = Kernels.sharpen.apply(extent: extent, roiCallback: { _, r in r.insetBy(dx: -reach, dy: -reach) },
                                          arguments: [image.clampedToExtent(), Float(radius), Float(a.sharpening / 100 * 1.5)])!
        }
        return image.cropped(to: extent)
    }

    /// Boosts texture while leaving strong edges alone, so there are no halos.
    private static func clarity(_ image: CIImage, base: CIImage?, amount: Double) -> CIImage {
        // Always worked out at the same small size, whatever the render size.
        let base = base ?? image, scale = min(1, 640 / max(base.extent.width, base.extent.height))
        let small = base.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
        let mean = blurred(Kernels.logMoments(small))
        let coefficients = blurred(Kernels.guidedCoefficients(mean, Float(0.25)))
        let full = coefficients.clampedToExtent()
            .transformed(by: .init(scaleX: image.extent.width / small.extent.width, y: image.extent.height / small.extent.height)).cropped(to: image.extent)
        return Kernels.clarity(image, full, Float(amount > 0 ? amount : amount * 0.7))
    }

    /// How much haze there is and its brightness are worked out at the same small size as Clarity, so preview and export
    /// match and the 15 px patch of the dark channel means the same at every size. Only applying it is at full size, where
    /// the guided filter's coefficients follow the full-size edges. See docs/phases/phase-26.md.
    /// Adding haze follows the depth map when there is one, and takes its tint from the far part. Removing it never
    /// looks at either, so it is the same as in Phase 26. See docs/phases/phase-32.md.
    private static func dehazed(_ image: CIImage, base: CIImage?, depth: CIImage?, amount: Double) -> CIImage {
        let (haze, airlight, far) = haze(base ?? image, depth: depth, adds: amount < 0)
        let full = haze.clampedToExtent()
            .transformed(by: .init(scaleX: image.extent.width / haze.extent.width, y: image.extent.height / haze.extent.height)).cropped(to: image.extent)
        return Kernels.dehaze(image, full, airlight, far, Float(0.95 * amount), Float(0.1))
    }

    /// How fast added haze thickens with distance. Tuned by eye on the test photos.
    static let hazeBeta: Float = 0.3

    /// The guided filter's coefficients for the haze, at 640 px, and the airlight as an endless grey image.
    /// The airlight is the brightest patch of the dark channel: haze, or the sky seen through it.
    /// When `adds`, the haze comes from `depth` if given, and `far` is the average colour where it is thick, as an
    /// endless premultiplied colour (rgb / alpha). Otherwise `far` is clear, and the renderer ignores it.
    static func haze(_ base: CIImage, depth: CIImage? = nil, adds: Bool = false) -> (coefficients: CIImage, airlight: CIImage, far: CIImage) {
        let scale = min(1, 640 / max(base.extent.width, base.extent.height))
        let small = base.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
        // The least over a 15 px patch, then the most: an opening. The minimum alone pushes a dark area's low haze 7 px
        // into its bright neighbour, which shows as a halo; the maximum puts large areas' edges back, and small bright
        // things (a white sign, a lamp) still don't count as haze.
        let dark = Kernels.darkChannel(small).clampedToExtent().applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 7])
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 7]).cropped(to: small.extent)
        let airlight = dark.applyingFilter("CIAreaMaximum", parameters: [kCIInputExtentKey: CIVector(cgRect: small.extent)]).clampedToExtent()
        // The depth model squashes the photo into its own shape, so it is stretched back on each axis. Its haze is
        // already 0…1, so it is divided by an airlight of 1.
        let byDepth = adds ? depth.map { depth in
            Kernels.hazeByDepth(depth.clampedToExtent().transformed(by: .init(scaleX: small.extent.width / depth.extent.width, y: small.extent.height / depth.extent.height))
                .cropped(to: small.extent), hazeBeta)
        } : nil
        let one = CIImage(color: .white).cropped(to: small.extent)
        let moments = byDepth.map { Kernels.hazeMoments(small, $0, one) } ?? Kernels.hazeMoments(small, dark, airlight)
        // Epsilon is a variance in stops²: edges of a quarter of a stop or more keep their own haze.
        let coefficients = blurred(Kernels.hazeCoefficients(blurred(moments), Float(0.01)))
        guard adds else { return (coefficients, airlight, CIImage(color: .clear)) }
        let weights = Kernels.hazeWeight(small, byDepth ?? dark) // its scale cancels out in rgb / alpha
        let far = weights.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: small.extent)]).clampedToExtent()
        return (coefficients, airlight, far)
    }

    /// Sizes are fractions of the long edge, so preview and export look the same: on a small preview the radius is
    /// under a pixel and little changes, as the noise is already averaged away there.
    private static func denoised(_ image: CIImage, amount: Double, longEdge: CGFloat) -> CIImage {
        let sigma = longEdge * 0.0006
        guard sigma >= 0.3 else { return image }
        func blur(_ i: CIImage, _ s: CGFloat) -> CIImage { i.clampedToExtent().applyingGaussianBlur(sigma: s).cropped(to: image.extent) }
        // Epsilon is a variance in stops²: detail weaker than about `amount × 0.8` stops is taken for noise.
        let epsilon = Float(pow(amount * 0.8, 2))
        let moments = blur(Kernels.logMoments(image), sigma), coefficients = blur(Kernels.guidedCoefficients(moments, epsilon), sigma)
        // Colour speckles are bigger than a pixel, and the eye sees colour detail coarsely. Edges are where the lightly
        // blurred copy still varies by a quarter of a stop or more over the colour blur's reach.
        let edges = Kernels.guidedCoefficients(blur(Kernels.logMoments(blur(image, sigma)), sigma * 5), Float(0.0625))
        return Kernels.denoise(image, coefficients, blur(image, sigma * 5), moments, edges, Float(min(amount * 2, 1)), Float(2.5 / max(amount, 0.05)))
    }

    private static func blurred(_ image: CIImage) -> CIImage {
        image.clampedToExtent().applyingGaussianBlur(sigma: 8).cropped(to: image.extent)
    }
}

enum WhiteBalance {
    /// Equal slider steps look equal when measured in mireds, not kelvin. Positive is warmer.
    static func shifted(_ kelvin: Double, by amount: Double) -> Double {
        1e6 / max(1e6 / kelvin - amount, 20)
    }

    /// The Temperature and Tint sliders. Auto's white balance measures through this too.
    static func applied(to image: CIImage, temperature: Double, tint: Double) -> CIImage {
        temperature == 0 && tint == 0 ? image : image.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: shifted(6500, by: temperature), y: tint), "inputTargetNeutral": CIVector(x: 6500, y: 0),
        ])
    }
}

extension ToneGrade {
    /// Tint with zero luminance in xyz, brightness in stops in w. Matches the `grade` kernel.
    var vector: CIVector {
        func channel(_ offset: Double) -> Double {
            let h = (hue + offset).truncatingRemainder(dividingBy: 1) * 6
            return min(max(abs(h - 3) - 1, 0), 1)
        }
        let (r, g, b) = (channel(0), channel(2.0 / 3), channel(1.0 / 3))
        let luma = 0.2289746 * r + 0.6917385 * g + 0.0792869 * b
        let k = saturation * 0.5
        return CIVector(x: (r - luma) * k, y: (g - luma) * k, z: (b - luma) * k, w: luminance / 100)
    }
}

/// The tone kernel's curve on the CPU, used to predict how bright the brightest pixel becomes.
/// Must match `toneCurve` in Adjust.metal; a test compares them.
struct ToneCurve: Equatable {
    var exposure, contrast, highlights, shadows, whites, blacks: Double

    init(_ a: LayerAdjustment) {
        exposure = a.exposure
        contrast = a.contrast / 100
        highlights = a.highlights / 100
        shadows = a.shadows / 100
        whites = a.whites / 100
        blacks = a.blacks / 100
    }

    func callAsFunction(_ y: Double) -> Double {
        func step(_ a: Double, _ b: Double, _ x: Double) -> Double {
            let t = min(max((x - a) / (b - a), 0), 1)
            return t * t * (3 - 2 * t)
        }
        var l = log2(max(y, 1e-6) / 0.18)
        l += exposure
        l += contrast * 0.5 * l / (1 + (l / 3) * (l / 3))
        l += highlights * 1.5 * step(-1, 2.5, l)
        l += shadows * 1.5 * (1 - step(-4, 0.5, l))
        l += whites * 0.8 * step(0.5, 3, l)
        l += blacks * 1.5 * (1 - step(-7, -2, l))
        return 0.18 * exp2(l)
    }
}
