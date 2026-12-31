import CoreImage

/// Core Image kernels compiled into the app.
enum Kernels {
    private static let library: Data = {
        guard let url = Bundle.main.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url) else { fatalError("The app is missing its Metal library") }
        return data
    }()

    private static func load(_ name: String) -> CIColorKernel {
        do { return try CIColorKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("Kernel \(name) failed to load: \(error)") }
    }

    static let tone = load("tone")
    static let grade = load("grade")
    static let logMoments = load("logMoments")
    static let guidedCoefficients = load("guidedCoefficients")
    static let clarity = load("clarity")
    static let rollOff = load("rollOff")
    static let rollOffMasked = load("rollOffMasked")
    static let raisePeak = load("raisePeak")
    static let linearMask = load("linearMask")
    static let radialMask = load("radialMask")
    static let invertMask = load("invertMask")
    static let blendEdit = load("blendEdit")
    static let maskOverlay = load("maskOverlay")
    static let hdrStripes = load("hdrStripes")
    static let sharpen: CIKernel = {
        do { return try CIKernel(functionName: "sharpen", fromMetalLibraryData: library) }
        catch { fatalError("Kernel sharpen failed to load: \(error)") }
    }()
}

extension CIColorKernel {
    /// Runs over the image's own extent.
    func callAsFunction(_ image: CIImage, _ arguments: Any...) -> CIImage {
        apply(extent: image.extent, arguments: [image] + arguments)!
    }
}
