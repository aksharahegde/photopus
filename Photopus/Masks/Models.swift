import CoreImage
import CoreML
import Synchronization

/// The models are not in git: scripts/get-model.sh downloads them. Without them the app works, except for what they find.
extension MLModel {
    /// On the GPU, because the Neural Engine is a little faster but needs 6 seconds the first time on each Mac.
    /// Use it through `BundledModel`.
    static func bundled(_ name: String) -> MLModel? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndGPU
        return try? MLModel(contentsOf: url, configuration: configuration)
    }

    /// For models with one picture in and one result out.
    func look(at image: CIImage) -> MLFeatureValue? {
        guard let input = modelDescription.inputDescriptionsByName.first, let size = input.value.imageConstraint,
              let output = modelDescription.outputDescriptionsByName.keys.first else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.pixelsWide, size.pixelsHigh, size.pixelFormatType, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        // The models take one shape only. Stretching photos into it works: see docs/research.md.
        let area = CGRect(x: 0, y: 0, width: size.pixelsWide, height: size.pixelsHigh)
        Renderer.shared.export.render(image.transformed(by: .init(scaleX: area.width / image.extent.width, y: area.height / image.extent.height), highQualityDownsample: true),
                                      to: buffer, bounds: area, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        guard let features = try? MLDictionaryFeatureProvider(dictionary: [input.key: buffer]) else { return nil }
        return try? prediction(from: features).featureValue(for: output)
    }
}

/// One of the app's models, loaded when it is first needed and freed when it has not been used for a while: together
/// they hold about 200 MB, and loading them again adds about 0.3 s. Locked, because a model may only be used by one thread at a time.
final class BundledModel: Sendable {
    private let name: String, rest: Duration
    private let model = Mutex<MLModel?>(nil)
    private let uses = Atomic(0)

    init(_ name: String, rest: Duration = .seconds(60)) { (self.name, self.rest) = (name, rest) }

    var isLoaded: Bool { model.withLock { $0 != nil } }

    /// Nil when the model is missing.
    func look(at image: CIImage) -> MLFeatureValue? {
        defer { freeLater() }
        return model.withLock { model in
            if model == nil { model = .bundled(name) }
            return model?.look(at: image)
        }
    }

    private func freeLater() {
        let use = uses.add(1, ordering: .relaxed).newValue
        Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(for: rest)
            model.withLock { if uses.load(ordering: .relaxed) == use { $0 = nil } }
        }
    }
}
