import CoreImage

enum Kernels {
    /// Loads a stitchable Core Image kernel from the app's Metal library.
    static func color(_ name: String) throws -> CIColorKernel {
        guard let url = Bundle.main.url(forResource: "default", withExtension: "metallib") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try CIColorKernel(functionName: name, fromMetalLibraryData: Data(contentsOf: url))
    }
}
