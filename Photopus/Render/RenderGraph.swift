import CoreImage

/// Turns an edit into an image. Preview, export and tests all call `build`, which keeps them matching.
enum RenderGraph {
    /// `source` is always the whole photo, at any size. Every radius is relative to its long edge,
    /// so a small preview and a full-size export get the same look.
    /// `isDecodedRAW` means exposure and white balance were already applied by the RAW decoder.
    static func build(_ state: EditDocumentState, source: CIImage, isDecodedRAW: Bool = false) -> CIImage {
        var global = state.globalAdjustments
        if isDecodedRAW { (global.exposure, global.temperature, global.tint) = (0, 0, 0) }

        let image = adjust(source, global)
        // Stages still to come, in PRD §6 order:
        // local edits (Phase 4), lens blur (6), black & white, crop, vignette (7).
        return image
    }

    /// The last step for canvas and export. `target` is 1.0 for SDR, or the headroom to fill for HDR.
    static func output(_ image: CIImage, target: Double, peak: Double) -> CIImage {
        let target = Float(max(target, 1))
        // The source's headroom label would otherwise stick, and exporters would tone-map again.
        return Kernels.rollOff(image, target, Float(max(peak, 1))).settingContentHeadroom(target)
    }

    static func adjust(_ input: CIImage, _ a: LayerAdjustment) -> CIImage {
        let extent = input.extent
        let longEdge = max(extent.width, extent.height)
        var image = input

        if a.temperature != 0 || a.tint != 0 {
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: WhiteBalance.shifted(6500, by: a.temperature), y: a.tint),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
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
            image = clarity(image.insertingIntermediate(), amount: a.clarity / 100, longEdge: longEdge)
        }
        if a.sharpening != 0 {
            let radius = longEdge * 0.0005, reach = ceil(radius * 1.5) + 1
            image = Kernels.sharpen.apply(extent: extent, roiCallback: { _, r in r.insetBy(dx: -reach, dy: -reach) },
                                          arguments: [image.clampedToExtent(), Float(radius), Float(a.sharpening / 100 * 1.5)])!
        }
        return image.cropped(to: extent)
    }

    /// Boosts texture while leaving strong edges alone, so there are no halos.
    private static func clarity(_ image: CIImage, amount: Double, longEdge: CGFloat) -> CIImage {
        // The base is always worked out at the same small size, whatever the render size.
        let scale = min(1, 640 / longEdge)
        let small = image.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
        let mean = blurred(Kernels.logMoments(small))
        let coefficients = blurred(Kernels.guidedCoefficients(mean, Float(0.25)))
        let full = coefficients.clampedToExtent()
            .transformed(by: .init(scaleX: 1 / scale, y: 1 / scale)).cropped(to: image.extent)
        return Kernels.clarity(image, full, Float(amount > 0 ? amount : amount * 0.7))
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
