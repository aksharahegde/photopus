import CoreImage
import CoreML
import Synchronization

/// The models are not in git: scripts/get-model.sh downloads them. Without them the app works, except for what they find.
extension MLModel {
    /// On the GPU, because the Neural Engine is a little faster but needs 6 seconds the first time on each Mac.
    /// Keep it behind a lock, because a model may only be used by one thread at a time.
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
