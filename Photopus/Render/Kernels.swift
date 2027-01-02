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
    static let denoise = load("denoise")
    static let darkChannel = load("darkChannel")
    static let hazeMoments = load("hazeMoments")
    static let hazeCoefficients = load("hazeCoefficients")
    static let dehaze = load("dehaze")
    static let hazeByDepth = load("hazeByDepth")
    static let hazeWeight = load("hazeWeight")
    static let rollOff = load("rollOff")
    static let rollOffMasked = load("rollOffMasked")
    static let raisePeak = load("raisePeak")
    static let linearMask = load("linearMask")
    static let radialMask = load("radialMask")
    static let invertMask = load("invertMask")
    static let landMask = load("landMask")
    static let areaShare = load("areaShare")
    static let partShare = load("partShare")
    static let blendEdit = load("blendEdit")
    static let maskOverlay = load("maskOverlay")
    static let hdrStripes = load("hdrStripes")
    static let clipping = load("clipping")
    static let brightestChannel = load("brightestChannel")
    static let blurAmounts = load("blurAmounts")
    static let blurTotal = load("blurTotal")
    static let blurFarClosed = load("blurFarClosed")
    static let depthHole = load("depthHole")
    static let depthFill = load("depthFill")
    static let bandMask = load("bandMask")
    static let depthView = load("depthView")
    static let blurField = load("blurField")
    static let blurOpen = load("blurOpen")
    static let blurCompose = load("blurCompose")
    static let largerRed = load("largerRed")
    static let vignette = load("vignette")
    static let atLeastOne = load("atLeastOne")
    static let dither = load("dither")
    static let turnPhoto = loadArea("turnPhoto")
    static let sharpen = loadArea("sharpen")
    static let blurBehind = loadArea("blurBehind")
    static let blurFront = loadArea("blurFront")

    /// For kernels that read more than one pixel of each input.
    private static func loadArea(_ name: String) -> CIKernel {
        do { return try CIKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("Kernel \(name) failed to load: \(error)") }
    }
}

extension CIColorKernel {
    /// Runs over the image's own extent.
    func callAsFunction(_ image: CIImage, _ arguments: Any...) -> CIImage {
        apply(extent: image.extent, arguments: [image] + arguments)!
    }
}
