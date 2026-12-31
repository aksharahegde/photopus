import CoreImage
import Testing
@testable import Photopus

/// In 16-bit the guided filter leaves squares in smooth areas such as a sky, where the photo hardly varies.
struct MaskPrecisionTests {
    @Test(arguments: [0.4, 0.6, 0.8]) func masksAreCleanInSmoothAreas(_ brightness: Double) {
        let small = CGRect(x: 0, y: 0, width: 512, height: 512), large = CGRect(x: 0, y: 0, width: 2560, height: 1920)
        // A sky that gets slowly darker, above dark land. The mask misses the skyline by a few pixels, as real ones do.
        let sky = CIImage(color: .clear).applyingFilter("CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 700), "inputPoint1": CIVector(x: 300, y: 1920),
            "inputColor0": CIColor(red: brightness, green: brightness * 1.1, blue: brightness * 1.2, colorSpace: Renderer.workingSpace)!,
            "inputColor1": CIColor(red: brightness * 0.7, green: brightness * 0.8, blue: brightness, colorSpace: Renderer.workingSpace)!])
        let guide = Renderer.shared.bake(Fixtures.color(0.02, 0.04, 0.02).cropped(to: CGRect(x: 0, y: 0, width: 2560, height: 800)).composited(over: sky).cropped(to: large))
        let mask = Renderer.shared.bake(Fixtures.color(1, 0, 0).cropped(to: CGRect(x: 0, y: 217, width: 512, height: 295))
            .composited(over: Fixtures.color(0, 0, 0)).cropped(to: small), format: .r16Float)

        let refined = SubjectMask.refine(mask, guide: guide)
        func red(_ image: CIImage) -> [Float] { let p = image.pixels(); return stride(from: 0, to: p.count, by: 4).map { p[$0] } }
        // `pixels` renders in 32-bit.
        let worst = zip(red(Renderer.shared.bake(refined, format: .r16Float, precise: true)), red(refined)).map { abs($0 - $1) }.max()!
        print("value mask precision \(brightness): \(worst)")
        #expect(worst < 0.01)
    }

    @Test func aDragDoesNotLeaveRoughBlurEdges() throws {
        let photo = try Photo(url: Fixtures.jpeg), guide = photo.plain(fullSize: false), blur = LensBlur(enabled: true, intensity: 50)
        photo.depth.set((0..<100 * 100).map { Float($0 / 100) / 100 }, 100, 100, guide: guide)
        let quick = try #require(photo.blurAmounts(blur, in: guide.extent, isDragging: true)).far
        let exact = try #require(photo.blurAmounts(blur, in: guide.extent)).far
        #expect(quick !== exact)
        // Once there, the next drag uses them too.
        let again = try #require(photo.blurAmounts(blur, in: guide.extent, isDragging: true)).far
        #expect(again === exact)
    }
}
