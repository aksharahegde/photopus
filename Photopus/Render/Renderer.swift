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
        // The largest texture Metal allows. Wider panoramas stay undecoded: slower, but they work.
        guard max(extent.width, extent.height) <= 16384 else { return image }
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
        let peak = Self.peak(state, source: photo.proxy(for: state).peak, isDecodedRAW: photo.isRAW)
        let target = state.dynamicRange == .hdr ? min(headroom ?? peak, peak) : 1
        return RenderGraph.output(graded(photo, state, fullSize: fullSize), target: target, peak: peak)
    }

    /// Every edit applied, before the roll-off, so highlights can still be above 1.0.
    func graded(_ photo: Photo, _ state: EditDocumentState, fullSize: Bool) -> CIImage {
        RenderGraph.build(state, source: fullSize ? photo.full(for: state) : photo.proxy(for: state).image, isDecodedRAW: photo.isRAW)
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

    /// A normal JPEG. HDR photos also get a gain map, so the same file looks right on both kinds of screen.
    func exportJPEG(_ photo: Photo, _ state: EditDocumentState, to url: URL, original: URL? = nil) throws {
        // Two names can lead to the same file, so compare the files themselves.
        func identity(_ url: URL) -> (any NSObjectProtocol)? { try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier }
        if let a = identity(url), let b = original.flatMap(identity), a.isEqual(b) { throw ExportError.wouldReplaceOriginal }

        var options: [CIImageRepresentationOption: Any] = [.init(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]
        if state.dynamicRange == .hdr { options[.hdrImage] = finished(photo, state, fullSize: true, headroom: nil).settingProperties([:]) }
        // Write beside the target first, so a failed export never leaves a broken file.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let temporary = folder.appending(path: url.lastPathComponent)
        // Core Image would copy the photo's metadata, including where it was taken. Phase 8 makes this a choice.
        let image = finished(photo, state, fullSize: true, headroom: 1).settingProperties([:])
        try export.writeJPEGRepresentation(of: image, to: temporary,
                                           colorSpace: Self.displayP3, options: options)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }
}

enum ExportError: Error { case wouldReplaceOriginal }
