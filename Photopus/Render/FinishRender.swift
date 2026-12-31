import CoreImage

/// The steps after lens blur, for the whole photo: black & white, turning and cropping, vignette.
extension EditDocumentState {
    /// Everything up to and including lens blur. What is kept in memory for those steps must not depend on these.
    var withoutFinish: EditDocumentState {
        var s = self
        (s.monochrome, s.crop, s.vignette) = (Monochrome(), Crop(), Vignette())
        return s
    }
}

extension Monochrome {
    /// Contrast and tint use the same curve and colour wheels as everything else.
    var toning: LayerAdjustment {
        var a = LayerAdjustment(contrast: contrast)
        a.shadowGrade = ToneGrade(hue: tintHue, saturation: tintIntensity / 50)
        (a.midtoneGrade, a.highlightGrade) = (a.shadowGrade, a.shadowGrade)
        return a
    }
}

extension Vignette {
    var isActive: Bool { enabled && intensity != 0 }
    /// At the edge. Lightening is weaker, because it soon looks like fog.
    var stops: Double { intensity / 100 * (intensity < 0 ? 3 : 1.5) }
}

/// Turns and crops an image of the whole photo, at any size.
struct Cut {
    private let crop: Crop
    private let extent: CGRect
    /// The visible part, in the image `turned` returns.
    let rect: CGRect

    init(_ crop: Crop, photo: CGSize, extent: CGRect) {
        (self.crop, self.extent) = (crop, extent)
        let r = crop.pixels(in: photo), x = extent.width / photo.width, y = extent.height / photo.height
        // Whole pixels, or Core Image fades out the last row. At preview size that moves things by half a pixel at most.
        let size = CGSize(width: max((r.width * x).rounded(), 1), height: max((r.height * y).rounded(), 1)), isTurned = crop.rotationDegrees != 0
        rect = crop == Crop() ? extent : CGRect(origin: CGPoint(x: isTurned ? r.minX * x : (r.minX * x).rounded(), y: isTurned ? r.minY * y : (r.minY * y).rounded()), size: size)
    }

    private var origin: CGPoint { crop.rotationDegrees == 0 ? .zero : rect.origin }

    /// Still in the photo's own pixels unless it is turned, so a plain crop never resamples anything.
    func turned(_ image: CIImage) -> CIImage {
        guard crop.rotationDegrees != 0 else { return image }
        let a = crop.rotationDegrees * .pi / 180, c = CGPoint(x: extent.midX, y: extent.midY)
        let back = CGAffineTransform(translationX: origin.x - c.x, y: origin.y - c.y).concatenating(.init(rotationAngle: -a)).concatenating(.init(translationX: c.x, y: c.y))
        // The edge repeats, so the border has no half-transparent pixels.
        return Kernels.turnPhoto.apply(extent: CGRect(origin: .zero, size: rect.size), roiCallback: { _, r in r.applying(back).insetBy(dx: -3, dy: -3) },
                                       arguments: [image.clampedToExtent(), CIVector(x: c.x, y: c.y), CIVector(x: cos(a), y: sin(a)), CIVector(x: origin.x, y: origin.y)])!
    }

    /// The visible part in what `turned` returns.
    var visible: CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }

    /// Cuts out the visible part and moves its corner to zero.
    func trimmed(_ image: CIImage) -> CIImage {
        guard crop != Crop() else { return image }
        return image.cropped(to: visible).transformed(by: .init(translationX: -visible.minX, y: -visible.minY))
    }

    func callAsFunction(_ image: CIImage) -> CIImage { trimmed(turned(image)) }
}

extension RenderGraph {
    static func monochrome(_ image: CIImage, _ m: Monochrome) -> CIImage {
        guard m.enabled else { return image }
        let v = CIVector(x: m.redWeight, y: m.greenWeight, z: m.blueWeight, w: 0)
        return adjust(image.applyingFilter("CIColorMatrix", parameters: ["inputRVector": v, "inputGVector": v, "inputBVector": v]), m.toning)
    }

    static func monochrome(_ peak: Peak, _ m: Monochrome) -> Peak {
        guard m.enabled else { return peak }
        let gain = max(m.redWeight, 0) + max(m.greenWeight, 0) + max(m.blueWeight, 0), curve = ToneCurve(m.toning)
        let map = peak.map.map {
            let mixed = $0.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0)])
            return Kernels.raisePeak(mixed, CIImage(color: .white).cropped(to: mixed.extent), Float(1), Float(0), Float(curve.contrast), Float(0), Float(0), Float(0), Float(0), Float(1))
        }
        return Peak(highest: max(1, curve(peak.highest * gain)), map: map)
    }

    static func vignette(_ image: CIImage, _ v: Vignette, _ frame: CGRect) -> CIImage {
        guard v.isActive else { return image }
        // Radius moves the middle of the change outwards, and softness makes it wider.
        let middle = 0.25 + 0.75 * v.radius / 100, half = max(0.45 * v.falloff / 100, 0.01)
        return Kernels.vignette(image, CIVector(x: frame.midX + v.centerOffset.x * frame.width, y: frame.midY + v.centerOffset.y * frame.height),
                                CIVector(x: frame.width / 2, y: frame.height / 2), Float(v.stops), Float(middle - half), Float(middle + half))
    }

    /// Lightening needs a map, or a brighter corner would dim the rest. Darkening leaves the roll-off as it was.
    static func vignette(_ peak: Peak, _ v: Vignette, _ frame: CGRect, extent: CGRect) -> Peak {
        guard v.isActive, v.stops > 0 else { return peak }
        let map = peak.map ?? CIImage(color: CIColor(red: peak.highest, green: 0, blue: 0, colorSpace: Renderer.workingSpace)!).cropped(to: extent)
        return Peak(highest: peak.highest * exp2(v.stops), map: Kernels.atLeastOne(vignette(map, v, frame)))
    }
}
