import CoreImage
import Metal

/// Owns the Core Image contexts: one tuned for live preview, one for export.
final class Renderer: Sendable {
    static let shared = Renderer()

    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let preview: CIContext
    let export: CIContext

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            fatalError("Photopus needs a Metal GPU")
        }
        self.device = device
        self.queue = queue
        preview = CIContext(mtlCommandQueue: queue, options: [
            .workingColorSpace: Self.workingSpace, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: true,
        ])
        export = CIContext(mtlDevice: device, options: [
            .workingColorSpace: Self.workingSpace, .workingFormat: CIFormat.RGBAf, .cacheIntermediates: false,
        ])
    }

    /// Renders now, so later edits do not repeat the decoding and scaling.
    func bake(_ image: CIImage) -> CIImage {
        let extent = image.extent.integral
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: Int(extent.width), height: Int(extent.height), mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard extent.width >= 1, let texture = device.makeTexture(descriptor: descriptor) else { return image }
        // Wait for the GPU: the export context uses another queue and could otherwise read a half-drawn texture.
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: nil)
        destination.colorSpace = Self.workingSpace
        guard let task = try? preview.startTask(toRender: image, from: extent, to: destination, at: .zero),
              (try? task.waitUntilCompleted()) != nil else { return image }
        return CIImage(mtlTexture: texture, options: [.colorSpace: Self.workingSpace]) ?? image
    }

    func brightest(_ image: CIImage) -> Double {
        let maximum = image.applyingFilter("CIAreaMaximum", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var pixel = [Float](repeating: 0, count: 4)
        preview.render(maximum, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: Self.workingSpace)
        return Double(pixel[0...2].max() ?? 1)
    }

    /// The finished image for a given headroom: 1.0 for SDR, the screen's for the canvas, nil for all the photo has.
    func finished(_ photo: Photo, _ state: EditDocumentState, fullSize: Bool, headroom: Double?) -> CIImage {
        let proxy = photo.proxy(for: state)
        let graded = RenderGraph.build(state, source: fullSize ? photo.full(for: state) : proxy.image, isDecodedRAW: photo.isRAW)
        let peak = Self.peak(state, source: proxy.peak, isDecodedRAW: photo.isRAW)
        let target = state.dynamicRange == .hdr ? min(headroom ?? peak, peak) : 1
        return RenderGraph.output(graded, target: target, peak: peak)
    }

    /// Predicts the brightest value after grading, so the roll-off grows smoothly with the edit.
    static func peak(_ state: EditDocumentState, source: Double, isDecodedRAW: Bool) -> Double {
        var a = state.globalAdjustments
        if isDecodedRAW { a.exposure = 0 }
        return max(1, ToneCurve(a)(source) * exp2(a.highlightGrade.luminance / 100))
    }

    // MARK: Export (basic versions; Phase 8 adds options)

    func exportTIFF(_ photo: Photo, _ state: EditDocumentState, to url: URL) throws {
        try export.writeTIFFRepresentation(of: finished(photo, state, fullSize: true, headroom: 1), to: url,
                                           format: .RGBA16, colorSpace: Self.displayP3)
    }

    /// An SDR JPEG plus a gain map, so the same file looks right on both kinds of screen.
    func exportHDRJPEG(_ photo: Photo, _ state: EditDocumentState, to url: URL) throws {
        let sdr = finished(photo, state, fullSize: true, headroom: 1)
        let hdr = finished(photo, state, fullSize: true, headroom: nil)
        try export.writeJPEGRepresentation(of: sdr, to: url, colorSpace: Self.displayP3, options: [
            .hdrImage: hdr, kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.95,
        ])
    }
}
