import CoreImage
import Metal
import Synchronization

/// Draws brush strokes into masks, and keeps the ones on screen. Everything here can be rebuilt from the strokes.
final class BrushMasks: Sendable {
    private struct Drawn {
        var strokes: [BrushStroke], width, height: Int
        var texture: any MTLTexture, buffer: any MTLCommandBuffer, image: CIImage
        var isUsed = true
    }
    private let drawn = Mutex<[Drawn]>([])

    /// The mask for these strokes. Looking it up by the strokes themselves means undo can never show an old one.
    /// `isLive` skips waiting for the GPU. That is only safe on the canvas, which draws on the same queue.
    func image(_ strokes: [BrushStroke], size: CGSize, isLive: Bool = false) -> CIImage? {
        guard !strokes.isEmpty else { return nil }
        // The largest texture Metal allows.
        let scale = min(1, 16384 / max(size.width, size.height))
        let width = max(Int((size.width * scale).rounded()), 1), height = max(Int((size.height * scale).rounded()), 1)
        let result = drawn.withLock { drawn -> Drawn? in
            func find(_ wanted: some Collection<BrushStroke>) -> Int? {
                drawn.firstIndex { $0.width == width && $0.height == height && $0.strokes.count == wanted.count && $0.strokes.elementsEqual(wanted) }
            }
            if let hit = find(strokes) {
                drawn[hit].isUsed = true
                return drawn[hit]
            }
            // While painting only the last stroke is new, so it goes on a copy of the rest.
            let base = find(strokes.dropLast())
            if let base { drawn[base].isUsed = true }
            guard let new = Self.draw(strokes, width, height, over: base.map { drawn[$0].texture }) else { return nil }
            drawn.append(new)
            return new
        }
        if !isLive { result?.buffer.waitUntilCompleted() }
        return result?.image
    }

    /// Frees every mask that was not needed since the last call. The canvas calls this after each frame.
    func releaseUnused() {
        drawn.withLock { drawn in
            drawn.removeAll { !$0.isUsed }
            for i in drawn.indices { drawn[i].isUsed = false }
        }
    }

    var bytes: Int { drawn.withLock { $0.reduce(0) { $0 + $1.width * $1.height * 2 } } }

    private struct Shape { var canvas: SIMD2<Float>, inner, outer: Float }

    private static let segment = pipeline("brushSegment", "brushCover"), apply = pipeline("brushBox", "brushApply")

    private static func pipeline(_ vertex: String, _ fragment: String) -> any MTLRenderPipelineState {
        let device = Renderer.shared.device, library = device.makeDefaultLibrary(), descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library?.makeFunction(name: vertex)
        descriptor.fragmentFunction = library?.makeFunction(name: fragment)
        for i in 0...1 { descriptor.colorAttachments[i].pixelFormat = .r16Float }
        do { return try device.makeRenderPipelineState(descriptor: descriptor) }
        catch { fatalError("Brush shaders failed to load: \(error)") }
    }

    /// With `base`, only the last stroke is drawn.
    private static func draw(_ strokes: [BrushStroke], _ width: Int, _ height: Int, over base: (any MTLTexture)?) -> Drawn? {
        let device = Renderer.shared.device
        func texture(_ storage: MTLStorageMode) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: width, height: height, mipmapped: false)
            descriptor.usage = storage == .memoryless ? .renderTarget : [.renderTarget, .shaderRead]
            descriptor.storageMode = storage
            return device.makeTexture(descriptor: descriptor)
        }
        guard let mask = texture(.private), let coverage = texture(.memoryless), let buffer = Renderer.shared.queue.makeCommandBuffer(),
              let image = CIImage(mtlTexture: mask, options: [.colorSpace: Renderer.workingSpace]) else { return nil }
        if let base, let copy = buffer.makeBlitCommandEncoder() {
            copy.copy(from: base, to: mask)
            copy.endEncoding()
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = mask
        pass.colorAttachments[0].loadAction = base == nil ? .clear : .load
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = coverage
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].storeAction = .dontCare
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let canvas = SIMD2(Float(width), Float(height)), long = canvas.max()
        for stroke in base == nil ? strokes[...] : strokes.suffix(1) {
            var points = stroke.points.map { SIMD2(Float($0.x), Float($0.y)) * canvas }
            guard let first = points.first else { continue }
            if points.count == 1 { points.append(first) } // a click is a dot
            // The edge is never sharper than one pixel, or it would look jagged.
            let radius = Float(stroke.size) / 2 * long, inner = min(radius * Float(stroke.hardness), radius - 0.5), outer = max(radius, inner + 1)
            guard outer.isFinite, let data = device.makeBuffer(bytes: points, length: points.count * MemoryLayout<SIMD2<Float>>.stride) else { continue }
            var shape = Shape(canvas: canvas, inner: inner, outer: outer)
            encoder.setVertexBytes(&shape, length: MemoryLayout<Shape>.stride, index: 1)
            encoder.setFragmentBytes(&shape, length: MemoryLayout<Shape>.stride, index: 1)
            encoder.setRenderPipelineState(segment)
            encoder.setVertexBuffer(data, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: points.count - 1)

            var low = first, high = first
            for p in points { (low, high) = (pointwiseMin(low, p), pointwiseMax(high, p)) }
            var box = SIMD4(lowHalf: low - outer, highHalf: high + outer), opacity = Float(stroke.opacity), erases = stroke.mode == .erase
            encoder.setRenderPipelineState(apply)
            encoder.setVertexBytes(&box, length: 16, index: 0)
            encoder.setFragmentBytes(&opacity, length: 4, index: 0)
            encoder.setFragmentBytes(&erases, length: 1, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        buffer.commit()
        return Drawn(strokes: strokes, width: width, height: height, texture: mask, buffer: buffer, image: image)
    }
}
