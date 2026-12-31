import CoreImage
import CoreML
import Synchronization

/// Works out how far away everything in a photo is, once, and keeps it for lens blur.
final class DepthMap: Sendable {
    struct Found {
        /// 0 is far and 1 is near, in the model's own shape, top row first.
        var values: [Float], width, height: Int
        /// The same as an image.
        var small: CIImage
        /// The unedited photo at preview size, for finding edges.
        var guide: CIImage

        /// Averaged over a few pixels, so one odd pixel cannot decide the focus.
        func depth(at p: CGPoint) -> Float {
            let x = min(max(Int(p.x * Double(width)), 0), width - 1), y = min(max(Int((1 - p.y) * Double(height)), 0), height - 1)
            var sum: Float = 0, count: Float = 0
            for row in max(y - 2, 0)...min(y + 2, height - 1) {
                for column in max(x - 2, 0)...min(x + 2, width - 1) { sum += values[row * width + column]; count += 1 }
            }
            return sum / count
        }
    }

    private let state = Mutex<Found?>(nil)
    private let picture = Mutex<CIImage?>(nil)
    private let task = Mutex<Task<Bool, Never>?>(nil)

    var found: Found? { state.withLock { $0 } }

    /// The model is not in git: scripts/get-model.sh downloads it. Without it the app works, except for Auto focus.
    /// On the GPU, because the Neural Engine is a little faster but needs 6 seconds the first time on each Mac.
    /// Behind a lock, because a model may only be used by one thread at a time.
    private static let model = Mutex<MLModel?>({
        guard let url = Bundle.main.url(forResource: "DepthAnythingV2SmallF16", withExtension: "mlmodelc") else { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndGPU
        return try? MLModel(contentsOf: url, configuration: configuration)
    }())

    /// False if depth is not available. Later calls wait for, or reuse, the first one.
    func find(in photo: Photo) async -> Bool {
        let task = task.withLock { task in
            if let task { return task }
            let new = Task.detached(priority: .userInitiated) { self.search(photo) }
            task = new
            return new
        }
        return await task.value
    }

    private func search(_ photo: Photo) -> Bool {
        Self.model.withLock { $0.map { self.run($0, photo) } ?? false }
    }

    private func run(_ model: MLModel, _ photo: Photo) -> Bool {
        guard let input = model.modelDescription.inputDescriptionsByName.first, let size = input.value.imageConstraint,
              let output = model.modelDescription.outputDescriptionsByName.keys.first else { return false }
        let guide = photo.plain(fullSize: false), context = Renderer.shared.export
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.pixelsWide, size.pixelsHigh, size.pixelFormatType, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return false }
        // The model takes one shape only. Stretching portrait photos into it works: see docs/research.md.
        let area = CGRect(x: 0, y: 0, width: size.pixelsWide, height: size.pixelsHigh)
        context.render(guide.transformed(by: .init(scaleX: area.width / guide.extent.width, y: area.height / guide.extent.height), highQualityDownsample: true),
                       to: buffer, bounds: area, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        guard let features = try? MLDictionaryFeatureProvider(dictionary: [input.key: buffer]),
              let result = try? model.prediction(from: features).featureValue(for: output)?.imageBufferValue else { return false }
        let raw = CIImage(cvPixelBuffer: result, options: [.colorSpace: NSNull()]), width = Int(raw.extent.width), height = Int(raw.extent.height)
        var values = [Float](repeating: 0, count: width * height)
        context.render(raw, toBitmap: &values, rowBytes: width * 4, bounds: raw.extent, format: .Rf, colorSpace: nil)
        set(values, width, height, guide: guide)
        return true
    }

    /// Stretches the values to 0...1. A flat scene becomes all zeros, which blurs nothing.
    func set(_ raw: [Float], _ width: Int, _ height: Int, guide: CIImage) {
        let low = raw.min() ?? 0, range = (raw.max() ?? 0) - low
        let values = raw.map { range > 1e-4 && $0.isFinite ? ($0 - low) / range : 0 }
        let image = CIImage(bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * 4, size: CGSize(width: width, height: height), format: .Rf, colorSpace: nil)
        let small = Renderer.shared.bake(image, format: .r16Float)
        state.withLock { $0 = Found(values: values, width: width, height: height, small: small, guide: guide) }
    }

    /// Depth in greys, near is bright, for checking the focus.
    var view: CIImage? {
        guard let found else { return nil }
        return picture.withLock { picture in
            if let picture { return picture }
            let new = Renderer.shared.bake(Kernels.depthView(SubjectMask.refine(found.small, guide: found.guide, lock: 3, soften: 0.7)), precise: true)
            picture = new
            return new
        }
    }
}
