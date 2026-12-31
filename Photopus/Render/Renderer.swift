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
    /// Skip the wait only for a step whose result goes straight into another bake.
    func bake(_ image: CIImage, format: MTLPixelFormat = .rgba16Float, waits: Bool = true) -> CIImage {
        let extent = image.extent.integral
        // The largest texture Metal allows. Wider panoramas stay undecoded: slower, but they work.
        guard max(extent.width, extent.height) <= 16384 else { return image }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: Int(extent.width), height: Int(extent.height), mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard extent.width >= 1, let texture = device.makeTexture(descriptor: descriptor) else { return image }
        // Wait for the GPU: the export context uses another queue and could otherwise read a half-drawn texture.
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: nil)
        destination.colorSpace = Self.workingSpace
        guard let task = try? preview.startTask(toRender: image, from: extent, to: destination, at: .zero),
              !waits || (try? task.waitUntilCompleted()) != nil else { return image }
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
    func finished(_ photo: Photo, _ state: EditDocumentState, size: Photo.RenderSize, headroom: Double?, cacheBefore: UUID? = nil, isDragging: Bool = false) -> CIImage {
        let image = blurred(photo, state, size: size, cacheBefore: cacheBefore, isDragging: isDragging), cut = Cut(state.crop, photo: photo.size, extent: image.extent)
        // The same steps for the picture and for how bright each part of it can be.
        var peak = RenderGraph.spread(RenderGraph.peak(state, source: photo.proxy(for: state).peak, isDecodedRAW: photo.isRAW, extent: image.extent) { photo.mask($0, in: $1, isLive: cacheBefore != nil) }, by: state.lensBlur)
        peak = RenderGraph.monochrome(peak, state.monochrome)
        peak.map = peak.map.map(cut.turned)
        let done = finish(image, state, cut)
        peak = RenderGraph.vignette(peak, state.vignette, cut.visible, extent: done.extent)
        let target = state.dynamicRange == .hdr ? min(headroom ?? peak.highest, peak.highest) : 1
        return cut.trimmed(RenderGraph.output(done, target: target, peak: peak))
    }

    /// Every edit applied, before the roll-off, so highlights can still be above 1.0.
    /// `cacheBefore` names the edit being dragged, or `LensBlur.step`. Everything below it is drawn once and kept.
    /// `isDragging` saves time on the blur.
    func graded(_ photo: Photo, _ state: EditDocumentState, size: Photo.RenderSize, cacheBefore: UUID? = nil, isDragging: Bool = false) -> CIImage {
        let image = blurred(photo, state, size: size, cacheBefore: cacheBefore, isDragging: isDragging), cut = Cut(state.crop, photo: photo.size, extent: image.extent)
        return cut.trimmed(finish(image, state, cut))
    }

    /// Not trimmed yet: moving a crop by part of a pixel here and scaling it later would soften it twice.
    private func finish(_ image: CIImage, _ state: EditDocumentState, _ cut: Cut) -> CIImage {
        RenderGraph.vignette(cut.turned(RenderGraph.monochrome(image, state.monochrome)), state.vignette, cut.visible)
    }

    /// Everything up to and including lens blur. Always the whole photo.
    private func blurred(_ photo: Photo, _ state: EditDocumentState, size: Photo.RenderSize, cacheBefore: UUID?, isDragging: Bool) -> CIImage {
        let state = state.withoutFinish
        let image = sharp(photo, state, size: size, cacheBefore: cacheBefore), blur = state.lensBlur
        guard blur.isActive, let amounts = photo.blurAmounts(blur, in: image.extent) else { return image }
        let layers = photo.blurLayers(state, samples: isDragging ? 48 : 192) {
            RenderGraph.blurLayers(size == .full ? sharp(photo, state, size: .preview, cacheBefore: cacheBefore) : image, blur, amounts, samples: isDragging ? 48 : 192)
        }
        return RenderGraph.compose(image, blur, amounts, layers)
    }

    /// Everything before lens blur.
    private func sharp(_ photo: Photo, _ state: EditDocumentState, size: Photo.RenderSize, cacheBefore: UUID?) -> CIImage {
        let mask: RenderGraph.MaskSource = { photo.mask($0, in: $1, isLive: cacheBefore != nil) }
        func build(_ state: EditDocumentState) -> CIImage {
            RenderGraph.build(state, source: photo.source(for: state, size: size), guide: size == .full ? photo.proxy(for: state).image : nil,
                              isDecodedRAW: photo.isRAW, mask: mask)
        }
        let index = cacheBefore == LensBlur.step ? state.localEdits.endIndex : state.localEdits.firstIndex { $0.id == cacheBefore }
        guard size != .full, let index else { return build(state) }
        var below = state
        below.localEdits = Array(state.localEdits[..<index])
        below.lensBlur = LensBlur()
        let start = photo.cached(below, size) { bake(build(below)) }
        return RenderGraph.apply(state.localEdits[index...], to: start, mask: mask)
    }

    // MARK: Export (basic versions; Phase 8 adds options)

    func exportTIFF(_ photo: Photo, _ state: EditDocumentState, to url: URL) throws {
        try export.writeTIFFRepresentation(of: finished(photo, state, size: .full, headroom: 1), to: url,
                                           format: .RGBA16, colorSpace: Self.displayP3)
    }

    /// A normal JPEG. HDR photos also get a gain map, so the same file looks right on both kinds of screen.
    func exportJPEG(_ photo: Photo, _ state: EditDocumentState, to url: URL, original: URL? = nil) throws {
        // Two names can lead to the same file, so compare the files themselves.
        func identity(_ url: URL) -> (any NSObjectProtocol)? { try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier }
        if let a = identity(url), let b = original.flatMap(identity), a.isEqual(b) { throw ExportError.wouldReplaceOriginal }

        var options: [CIImageRepresentationOption: Any] = [.init(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]
        if state.dynamicRange == .hdr { options[.hdrImage] = finished(photo, state, size: .full, headroom: nil).settingProperties([:]) }
        // Write beside the target first, so a failed export never leaves a broken file.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let temporary = folder.appending(path: url.lastPathComponent)
        // Core Image would copy the photo's metadata, including where it was taken. Phase 8 makes this a choice.
        var image = finished(photo, state, size: .full, headroom: 1).settingProperties([:])
        // Smooth changes over a clear sky would show as rings with only 256 levels.
        if state.lensBlur.enabled || state.vignette.isActive { image = Kernels.dither(image) }
        try export.writeJPEGRepresentation(of: image, to: temporary,
                                           colorSpace: Self.displayP3, options: options)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }
}

enum ExportError: Error { case wouldReplaceOriginal }
