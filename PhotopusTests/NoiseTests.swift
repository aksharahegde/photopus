import CoreImage
import Foundation
import Testing
@testable import Photopus

/// The noise measure and the filter, on made-up images.
struct NoiseTests {
    /// A smooth ramp with a hard edge, and optionally Gaussian noise of a known size in stops.
    private func image(noise: Double, size: Int = 1200) -> CIImage {
        var pixels = [Float](repeating: 1, count: size * size * 4)
        var dice = SystemRandomNumberGenerator()
        for y in 0..<size {
            for x in 0..<size {
                // Box–Muller.
                let u = Double.random(in: 1e-9..<1, using: &dice), v = Double.random(in: 0..<1, using: &dice)
                let n = noise * (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
                let stops = (x < size / 2 ? -1.0 : 0.5) + Double(y) / Double(size) + n
                let value = Float(0.18 * exp2(stops))
                (pixels[(y * size + x) * 4], pixels[(y * size + x) * 4 + 1], pixels[(y * size + x) * 4 + 2]) = (value, value, value)
            }
        }
        return CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: size * 16, size: CGSize(width: size, height: size), format: .RGBAf, colorSpace: Renderer.workingSpace)
    }

    @Test func measuresTheNoiseThatIsThere() {
        #expect(AutoFacts.noise(of: image(noise: 0)).light < 0.01)
        for sigma in [0.05, 0.1, 0.2] {
            let measured = AutoFacts.noise(of: image(noise: sigma)).light
            #expect(abs(measured - sigma) < sigma * 0.15, "\(sigma) read as \(measured)")
        }
    }

    @Test func theFilterRemovesNoiseAndKeepsTheEdge() {
        let noisy = image(noise: 0.15)
        let cleaned = RenderGraph.adjust(noisy, LayerAdjustment(denoise: 60))
        let before = AutoFacts.noise(of: noisy).light, after = AutoFacts.noise(of: cleaned).light
        #expect(after < before * 0.6, "\(before) → \(after)")
        // The step at the middle: 1.5 stops on either side, a few pixels away from it.
        func step(_ i: CIImage) -> Double {
            var row = [Float](repeating: 0, count: 40 * 4 * 200)
            Renderer.shared.export.render(i, toBitmap: &row, rowBytes: 40 * 16, bounds: CGRect(x: 580, y: 500, width: 40, height: 200), format: .RGBAf, colorSpace: Renderer.workingSpace)
            func mean(_ xs: Range<Int>) -> Double {
                var total = 0.0
                for y in 0..<200 { for x in xs { total += log2(Double(row[(y * 40 + x) * 4]) / 0.18) } }
                return total / Double(200 * xs.count)
            }
            return mean(30..<40) - mean(0..<10)
        }
        #expect(step(cleaned) > step(noisy) * 0.9 && step(cleaned) > 1.3)
    }

    /// Black text on white paper and a star on a dark sky: thin, strong detail is not noise.
    @Test func thinLinesAndSmallLightsStay() {
        let size = 600
        var pixels = [Float](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let isLine = (300...301).contains(x), isStar = (100...101).contains(x) && (100...101).contains(y)
                let value: Float = x < 200 ? (isStar ? 0.18 * 8 : 0.18 / 32) : (isLine ? 0.18 / 16 : 0.18 * 2)
                (pixels[(y * size + x) * 4], pixels[(y * size + x) * 4 + 1], pixels[(y * size + x) * 4 + 2], pixels[(y * size + x) * 4 + 3]) = (value, value, value, 1)
            }
        }
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: size * 16, size: CGSize(width: size, height: size), format: .RGBAf, colorSpace: Renderer.workingSpace)
        let cleaned = RenderGraph.adjust(image, LayerAdjustment(denoise: 80))
        func stops(_ x: Int, _ y: Int) -> Double {
            var p = [Float](repeating: 0, count: 4)
            Renderer.shared.export.render(cleaned, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: Renderer.workingSpace)
            return log2(Double(p[1]) / 0.18)
        }
        #expect(stops(300, 300) < -2.5, "the line, at -4, stays dark: \(stops(300, 300))")
        #expect(stops(100, size - 101) > 1.5, "the star, at +3, stays bright: \(stops(100, size - 101))")
    }

    /// A red flower against green leaves keeps its colour up to the edge.
    @Test func colourDoesNotBleedAcrossEdges() {
        let size = 800
        var pixels = [Float](repeating: 1, count: size * size * 4)
        for y in 0..<size { for x in 0..<size {
            let i = (y * size + x) * 4
            (pixels[i], pixels[i + 1], pixels[i + 2]) = x < size / 2 ? (0.5, 0.05, 0.05) : (0.03, 0.2, 0.03)
        } }
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: size * 16, size: CGSize(width: size, height: size), format: .RGBAf, colorSpace: Renderer.workingSpace)
        let cleaned = RenderGraph.adjust(image, LayerAdjustment(denoise: 80))
        var p = [Float](repeating: 0, count: 4)
        Renderer.shared.export.render(cleaned, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: size / 2 - 3, y: 400, width: 1, height: 1), format: .RGBAf, colorSpace: Renderer.workingSpace)
        #expect(p[0] > 0.4 && p[1] < 0.08, "red 3 px from the edge: \(p)")
    }

    @Test func nothingAtZeroAndOldFilesStayTheSame() throws {
        let plain = image(noise: 0.1)
        #expect(RenderGraph.adjust(plain, LayerAdjustment()) === plain)
        let json = try JSONEncoder().encode(LayerAdjustment())
        #expect(!String(decoding: json, as: UTF8.self).contains("denoise"), "not written when 0")
        var a = LayerAdjustment()
        a.noiseReduction = 0
        #expect(a == LayerAdjustment())
    }
}

/// Real photos: which are noisy, and what the filter does to them. Uses PHOTOPUS_TEST_PHOTOS.
@Suite(.serialized)
struct NoiseRealPhotoTests {
    @Test(.enabled(if: !Fixtures.real.isEmpty, "needs the test photos"))
    func measure() async throws {
        for url in Fixtures.real {
            let photo = try Photo(url: url), full = photo.plain(fullSize: true)
            let f = await AutoFacts.look(at: photo)
            let auto = AutoEdit.plan(f, for: EditDocumentState()).globalAdjustments.noiseReduction
            let after = AutoFacts.noise(of: RenderGraph.adjust(full, LayerAdjustment(denoise: auto)))
            print("value noise \(url.lastPathComponent): light \(f.noise) colour \(f.colourNoise) → after Auto: \(after.light) \(after.colour), auto \(auto)")
        }
    }
}

/// Auto's rule, without any photo.
struct NoiseRuleTests {
    @Test func onlyForColourSpeckledNoise() {
        let plan = { (f: AutoFacts) in AutoEdit.plan(f, for: EditDocumentState()).globalAdjustments.noiseReduction }
        #expect(plan(AutoFacts(noise: 0.08, colourNoise: 0.005)) == 0, "fabric or paper: texture in brightness only")
        #expect(plan(AutoFacts(noise: 0.085, colourNoise: 0.25)) == 34)
        #expect(plan(AutoFacts(noise: 0.9, colourNoise: 0.9)) == 80, "at most")
        var night = AutoFacts(dark: -4.5, middle: -1.9, bright: 1, noise: 0.05, colourNoise: 0.05)
        night.labels = ["night_sky": 0.9]
        #expect(plan(night) == 33, "a little more at night")
        var yours = EditDocumentState()
        yours.globalAdjustments.noiseReduction = 5
        #expect(AutoEdit.plan(AutoFacts(noise: 0.4, colourNoise: 0.4), for: yours).globalAdjustments.noiseReduction == 5)
        #expect(plan(AutoFacts(noise: .nan, colourNoise: .infinity)) == 0)
    }
}

/// Files that use it say schema 3, so an older Photopus refuses them rather than dropping it.
@MainActor
struct NoiseEditorTests {
    @Test func filesThatUseItSayThree() async throws {
        let edits = Fixtures.folder.appending(path: UUID().uuidString), editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: edits)
        func version() throws -> Int {
            Sidecar.waitForSaves()
            let files = try FileManager.default.contentsOfDirectory(at: edits, includingPropertiesForKeys: nil).filter { $0.pathExtension == "photopus" }
            return try JSONDecoder().decode(EditDocumentState.self, from: Data(contentsOf: #require(files.first))).schemaVersion
        }
        editor.change("Exposure") { $0.globalAdjustments.exposure = 0.3 }
        #expect(try version() == 1)
        editor.change("Noise Reduction") { $0.globalAdjustments.noiseReduction = 40 }
        #expect(try version() == 3)
        let again = Editor()
        await again.load(Fixtures.jpeg, editsFolder: edits)
        #expect(again.state.globalAdjustments.noiseReduction == 40 && !again.isLocked)
        editor.undo()
        #expect(try version() == 1)
    }

    /// A taste for less on noisy photos must not leave a clean one below 0, which would also mark its file as schema 3.
    @Test func tasteNeverTakesItBelowZero() async throws {
        let editor = Editor()
        editor.taste.keep(Taste.Sample(photo: "other", features: Taste.features(AutoFacts()), offset: LayerAdjustment(denoise: -15)))
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        editor.applyAuto(AutoFacts(middle: -2))
        #expect(editor.state.globalAdjustments.noiseReduction == 0)
    }
}
