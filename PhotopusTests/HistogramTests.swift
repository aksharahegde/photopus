import CoreImage
import Metal
import Testing
@testable import Photopus

/// Phase 43: the histogram and Show Clipping.
@Suite(.serialized)
struct HistogramTests {
    /// Thirds: black, mid grey (0.5 encoded) and white, in sRGB.
    static let thirds: URL = {
        let url = Fixtures.folder.appending(path: "thirds.png")
        func third(_ v: Double, _ i: Int) -> CIImage {
            CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: CGRect(x: i * 200, y: 0, width: 200, height: 200))
        }
        try! Renderer.shared.export.writePNGRepresentation(of: third(1, 2).composited(over: third(0.5, 1)).composited(over: third(0, 0)), to: url,
                                                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return url
    }()

    @Test func findsTheLevelsAndTheClipping() throws {
        let photo = try Photo(url: Self.thirds), h = try #require(Histogram.measure(photo, EditDocumentState()))
        #expect(h.clipsShadows && h.clipsHighlights)
        #expect(abs(h.green[0] - 1 / 3) < 0.05 && abs(h.green[255] - 1 / 3) < 0.05, "a third black, a third white")
        let peak = h.green.indices.dropFirst().dropLast().max { h.green[$0] < h.green[$1] }!
        #expect(abs(peak - 128) <= 8, "the grey sits in the middle: \(peak)")

        // Highlights roll off, so only what the file has as its brightest reaches pure white: lowering Whites brings it back.
        var darker = EditDocumentState()
        darker.globalAdjustments.whites = -100
        #expect(try #require(Histogram.measure(photo, darker)).clipsHighlights == false)
    }

    /// A turned photo's empty corners are neither black nor white.
    @Test func transparentIsNotClipped() {
        let clear = CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        var p = [Float](repeating: 1, count: 4)
        Renderer.shared.export.render(Kernels.clipping(clear, CIVector(x: 1, y: 0, z: 0, w: 1), CIVector(x: 0, y: 0, z: 1, w: 1)), toBitmap: &p, rowBytes: 16,
                                      bounds: CGRect(x: 1, y: 1, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        #expect(p == [0, 0, 0, 0])
    }

    @Test @MainActor func clippingPaintsWhiteRedAndBlackBlue() throws {
        let photo = try Photo(url: Self.thirds), size = CGSize(width: 600, height: 200)
        let image = CanvasMetalView.compose(photo, .init(), viewport: .init(), canvas: size, margin: 0, headroom: 1, clipping: true)
        let plain = CanvasMetalView.compose(photo, .init(), viewport: .init(), canvas: size, margin: 0, headroom: 1)
        func pixel(_ i: CIImage, _ x: Int) -> [Float] {
            var p = [Float](repeating: 0, count: 4)
            Renderer.shared.export.render(i, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: x, y: 100, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            return p
        }
        let white = pixel(image, 500), black = pixel(image, 100)
        #expect(white[0] > 0.5 && white[1] < 0.3 && white[2] < 0.3, "pure white: red \(white)")
        #expect(black[2] > 0.5 && black[0] < 0.3, "pure black: blue \(black)")
        #expect(pixel(image, 300) == pixel(plain, 300), "grey unchanged")
    }
}
