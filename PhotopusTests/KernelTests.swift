import CoreImage
import Testing
@testable import Photopus

struct KernelTests {
    /// Also checks that values above 1.0 survive, because HDR depends on it.
    @Test func scaleKernelRendersAndKeepsHDR() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        let color = try #require(CIColor(red: 0.25, green: 0.5, blue: 1.0, colorSpace: space))
        let rect = CGRect(x: 0, y: 0, width: 4, height: 4)
        let input = CIImage(color: color).cropped(to: rect)

        let output = try #require(try Kernels.color("scaleRGB").apply(extent: rect, arguments: [input, Float(3)]))

        let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh])
        var pixel = [Float](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 16,
                       bounds: CGRect(x: 1, y: 1, width: 1, height: 1), format: .RGBAf, colorSpace: space)

        for (actual, expected) in zip(pixel, [0.75, 1.5, 3.0, 1.0] as [Float]) {
            #expect(abs(actual - expected) < 0.01)
        }
    }
}
