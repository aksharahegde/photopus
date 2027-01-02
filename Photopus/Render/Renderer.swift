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
    /// For pictures made ahead of time. Its own queue at low priority, so it does not hold up the canvas.
    let background: CIContext
    /// Set around such work: every `bake` inside it then uses `background`.
    @TaskLocal static var isBackground = false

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
        // The limit, in MB, makes Core Image work in tiles. Without it, preparing a 12 MP export with many edits took the app to 5 GB
        // instead of 3, in the same time. 128 was slower and saved less. Tiles can leave seams: on real skies they stayed
        // under 0.15 of one 8-bit level, and under 1 with every slider at its end.
        background = CIContext(mtlCommandQueue: device.makeCommandQueue() ?? queue, options: [
            .workingColorSpace: Self.workingSpace, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false, .priorityRequestLow: true, .memoryTarget: 256,
        ])
    }

    /// Renders now, so later edits do not repeat the decoding and scaling.
    /// Skip the wait only for a step whose result goes straight into another bake that is not `precise`.
    /// `precise` works in 32-bit, on the export context's own queue. `SubjectMask.refine` needs it.
    func bake(_ image: CIImage, format: MTLPixelFormat = .rgba16Float, waits: Bool = true, precise: Bool = false) -> CIImage {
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
        guard let task = try? (precise ? export : Self.isBackground ? background : preview).startTask(toRender: image, from: extent, to: destination, at: .zero),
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

    /// Every edit applied. Only the brightness limit is missing, the one step that depends on where the picture goes.
    struct Edited { var image: CIImage, peak: RenderGraph.Peak, cut: Cut, isHDR: Bool }

    /// The finished image for a given headroom: 1.0 for SDR, the screen's for the canvas, nil for all the photo has.
    func finished(_ photo: Photo, _ state: EditDocumentState, size: Photo.RenderSize, headroom: Double?, cacheBefore: UUID? = nil, isDragging: Bool = false) -> CIImage {
        finished(edited(photo, state, size: size, cacheBefore: cacheBefore, isDragging: isDragging), headroom: headroom)
    }

    func finished(_ edited: Edited, headroom: Double?) -> CIImage {
        let highest = edited.peak.highest, target = edited.isHDR ? min(headroom ?? highest, highest) : 1
        return edited.cut.trimmed(RenderGraph.output(edited.image, target: target, peak: edited.peak))
    }

    func edited(_ photo: Photo, _ state: EditDocumentState, size: Photo.RenderSize, cacheBefore: UUID? = nil, isDragging: Bool = false) -> Edited {
        let image = blurred(photo, state, size: size, cacheBefore: cacheBefore, isDragging: isDragging), cut = Cut(state.crop, photo: photo.size, extent: image.extent)
        // The same steps for the picture and for how bright each part of it can be.
        var peak = RenderGraph.spread(RenderGraph.peak(state, source: photo.proxy(for: state).peak, isDecodedRAW: photo.isRAW, extent: image.extent) { photo.mask($0, in: $1, isLive: cacheBefore != nil) }, by: state.lensBlur)
        peak = RenderGraph.monochrome(peak, state.monochrome)
        peak.map = peak.map.map(cut.turned)
        let done = finish(image, state, cut)
        peak = RenderGraph.vignette(peak, state.vignette, cut.visible, extent: done.extent)
        return Edited(image: done, peak: peak, cut: cut, isHDR: state.dynamicRange == .hdr)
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
        var image = sharp(photo, state, size: size, cacheBefore: cacheBefore)
        let blur = state.lensBlur
        guard blur.isActive, let amounts = photo.blurAmounts(blur, in: image.extent, isDragging: isDragging) else { return image }
        // Needed twice below: to blur, and for the parts that stay sharp.
        if isDragging, size != .full { image = bake(image, waits: false) }
        let layers = photo.blurLayers(state, samples: isDragging ? 48 : 192) {
            RenderGraph.blurLayers(size == .full ? sharp(photo, state, size: .preview, cacheBefore: cacheBefore) : image, blur, amounts, samples: isDragging ? 48 : 192)
        }
        return RenderGraph.compose(image, blur, amounts, layers)
    }

    /// Everything before lens blur.
    private func sharp(_ photo: Photo, _ state: EditDocumentState, size: Photo.RenderSize, cacheBefore: UUID?) -> CIImage {
        let mask: RenderGraph.MaskSource = { photo.mask($0, in: $1, isLive: cacheBefore != nil) }
        // Read when drawing, after `cached` notes what is known, so depth arriving in between can't be kept as known.
        func build(_ state: EditDocumentState) -> CIImage {
            RenderGraph.build(state, source: photo.source(for: state, size: size), guide: size == .full ? photo.proxy(for: state).image : nil,
                              depth: photo.depth.found?.haze, isDecodedRAW: photo.isRAW, mask: mask)
        }
        let index = cacheBefore == LensBlur.step ? state.localEdits.endIndex : state.localEdits.firstIndex { $0.id == cacheBefore }
        guard size != .full, let index else { return build(state) }
        var below = state
        below.localEdits = Array(state.localEdits[..<index])
        below.lensBlur = LensBlur()
        let start = photo.cached(below, size) { bake(build(below)) }
        return RenderGraph.apply(state.localEdits[index...], to: start, depth: photo.depth.found?.haze, mask: mask)
    }
}
