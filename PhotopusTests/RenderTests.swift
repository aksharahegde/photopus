import CoreImage
import Testing

// Keep big pixel arrays out of #expect: on failure it prints every value and appears to hang.
@testable import Photopus

private func largestDifference(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

struct AdjustmentTests {
    @Test func neutralStateReturnsTheSameImage() {
        let image = Fixtures.scene(width: 400, height: 300, highlight: 3)
        #expect(RenderGraph.build(.init(), source: image) === image)
    }

    @Test(arguments: [0.001, 0.02, 0.18, 0.5, 1.0, 4.0])
    func toneKernelMatchesItsCPUCopy(_ y: Double) {
        let rect = CGRect(x: 0, y: 0, width: 2, height: 2)
        for a in [LayerAdjustment.strong, .init(exposure: -2, contrast: -80, highlights: 100, shadows: -100, whites: -100, blacks: 100)] {
            var only = LayerAdjustment()
            (only.exposure, only.contrast, only.highlights, only.shadows, only.whites, only.blacks)
                = (a.exposure, a.contrast, a.highlights, a.shadows, a.whites, a.blacks)
            let gpu = Double(RenderGraph.adjust(Fixtures.color(y, y, y).cropped(to: rect), only).pixels()[1])
            #expect(abs(gpu / ToneCurve(only)(y) - 1) < 0.01)
        }
    }

    /// Brighter in must stay brighter out, or gradients would band and reverse.
    @Test func toneNeverSwapsBrightnessOrder() {
        for (sign, other) in [(-1.0, -1.0), (-1, 1), (1, -1), (1, 1)] {
            let curve = ToneCurve(.init(contrast: 100 * sign, highlights: 100 * other, shadows: 100 * -other, whites: 100 * sign, blacks: 100 * other))
            let values = stride(from: -12.0, through: 4, by: 0.05).map { curve(exp2($0)) }
            #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
        }
    }

    @Test func slidersMoveTheRightWay() {
        let grey = Fixtures.color(0.18, 0.18, 0.18).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        func run(_ a: LayerAdjustment, _ i: CIImage) -> [Float] { i.extent.isEmpty ? [] : RenderGraph.adjust(i, a).pixel(0.5, 0.5) }
        #expect(abs(run(.init(exposure: 1), grey)[1] - 0.36) < 0.002)
        let warm = run(.init(temperature: 50), grey), green = run(.init(tint: -50), grey)
        #expect(warm[0] > warm[2])
        #expect(green[1] > green[0])
        let muted = run(.init(saturation: -100), Fixtures.color(0.5, 0.1, 0.1).cropped(to: grey.extent))
        #expect(abs(muted[0] - muted[2]) < 0.01)
        let blue = run(.init(midtoneGrade: .init(hue: 2.0 / 3, saturation: 1)), grey)
        #expect(blue[2] > blue[0])
    }

    @Test func clarityLeavesStrongEdgesAlone() {
        let rect = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let edge = Fixtures.color(0.6, 0.6, 0.6).cropped(to: CGRect(x: 600, y: 0, width: 600, height: 800))
            .composited(over: Fixtures.color(0.05, 0.05, 0.05)).cropped(to: rect)
        let result = RenderGraph.adjust(edge, .init(clarity: 100))
        for x in [0.3, 0.47, 0.49, 0.51, 0.53, 0.7] {
            let expected: Float = x < 0.5 ? 0.05 : 0.6
            #expect(abs(result.pixel(x, 0.5)[1] / expected - 1) < 0.12, "halo at \(x)")
        }
    }

    @Test func highlightsAboveWhiteSurviveStrongEdits() {
        let output = RenderGraph.adjust(Fixtures.scene(width: 1500, height: 1000, highlight: 4), .strong)
        #expect(output.pixel(0.8, 0.72)[1] > 1.5)
    }
}

struct OutputTests {
    private let rect = CGRect(x: 0, y: 0, width: 2, height: 2)

    @Test func rollOffLeavesAnUneditedSDRPhotoUntouched() {
        for v in [0.01, 0.18, 0.5, 0.8, 1.0] {
            let out = RenderGraph.output(Fixtures.color(v, v / 2, v / 3).cropped(to: rect), target: 1, peak: .init(highest: 1)).pixels()
            #expect(abs(out[0] - Float(v)) < 0.001 && abs(out[2] - Float(v / 3)) < 0.001)
        }
    }

    @Test(arguments: [(1.0, 4.0), (1.0, 1.4), (2.0, 8.0), (4.0, 4.0)])
    func rollOffKeepsMidtonesAndStaysInRange(_ target: Double, _ peak: Double) {
        var last: Float = 0
        for v in stride(from: 0.02, through: peak * 1.5, by: 0.05) {
            let out = RenderGraph.output(Fixtures.color(v, v, v).cropped(to: rect), target: target, peak: .init(highest: peak)).pixels()[0]
            if v <= target / 2 { #expect(abs(out - Float(v)) < 0.001) }
            #expect(out >= last - 0.0005 && out <= Float(target))
            last = out
        }
    }

    @Test func badPixelsNeverReachTheOutput() {
        let bad = Fixtures.color(0.2, 0.2, 0.2).cropped(to: rect).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -5, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1e30, z: 0, w: 0)])
        let out = RenderGraph.output(bad, target: 1, peak: .init(highest: 2)).pixels()
        #expect(out.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }
}

@Suite(.serialized)
struct PhotoTests {
    private static let made = [Fixtures.jpeg, Fixtures.heif, Fixtures.hdr]
    /// One ordinary photo and one of each RAW kind keeps this quick. All photos open in the next test.
    private static let sample = made + Fixtures.real.prefix(1) + Fixtures.real.filter { !["jpg", "heic"].contains($0.pathExtension.lowercased()) }

    private func state(_ photo: Photo, _ a: LayerAdjustment = .init()) -> EditDocumentState {
        var s = EditDocumentState()
        s.dynamicRange = photo.isHDR ? .hdr : .sdr
        s.globalAdjustments = a
        return s
    }

    @Test(arguments: made + Fixtures.real)
    func opens(_ url: URL) throws {
        let photo = try Photo(url: url)
        #expect(photo.size.width > 100 && photo.size.height > 100)
        let proxy = photo.proxy(for: state(photo))
        #expect(max(proxy.image.extent.width, proxy.image.extent.height) <= Photo.proxyLongEdge)
        #expect(abs(proxy.image.extent.width / proxy.image.extent.height - photo.size.width / photo.size.height) < 0.002)
    }

    @Test(arguments: sample)
    func previewMatchesExport(_ url: URL) throws {
        let photo = try Photo(url: url), s = state(photo, .strong)
        let small = photo.size.width > photo.size.height ? CGSize(width: 240, height: 160) : CGSize(width: 160, height: 240)
        let drawn = Renderer.shared.finished(photo, s, size: .preview, headroom: 1), preview = drawn.pixels(fit: small)
        let export = Renderer.shared.finished(photo, s, size: .full, headroom: 1).shrunk(to: drawn.extent).pixels(fit: small)
        // Compared as the eye sees it, not as linear light.
        let errors = zip(preview, export).map { abs(pow(max($0, 0), 1 / 2.2) - pow(max($1, 0), 1 / 2.2)) }.sorted()
        let mean = errors.reduce(0, +) / Float(errors.count), p99 = errors[errors.count * 99 / 100]
        print("match \(url.lastPathComponent): mean \(mean), 99% \(p99)")
        #expect(mean < 0.005)
        #expect(p99 < 0.025)
    }

    @Test(arguments: sample)
    func outputStaysInRange(_ url: URL) throws {
        let photo = try Photo(url: url)
        var hard = LayerAdjustment.strong
        hard.exposure = 3
        for headroom in [1.0, 2.5] {
            var s = state(photo, hard)
            s.dynamicRange = .hdr
            let values = Renderer.shared.finished(photo, s, size: .preview, headroom: headroom).pixels()
            let inRange = values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= Float(headroom) + 0.002 }
            #expect(inRange)
        }
    }

    @Test func uneditedSDRPhotoIsUnchangedByExport() throws {
        let photo = try Photo(url: Fixtures.jpeg), url = Fixtures.folder.appending(path: "plain.tiff")
        try Renderer.shared.exportTIFF(photo, state(photo), to: url)
        let original = try #require(CIImage(contentsOf: Fixtures.jpeg)).applyingFilter("CIColorClamp"), saved = try #require(CIImage(contentsOf: url))
        #expect(saved.extent.size == photo.size)
        #expect(saved.properties["Depth"] as? Int == 16)
        let a = original.pixels(), b = saved.pixels(), difference = largestDifference(a, b)
        print("value diff", difference)
        #expect(difference < 0.003)
    }

    @Test func hdrPhotoSurvivesARoundTrip() throws {
        let photo = try Photo(url: Fixtures.hdr), url = Fixtures.folder.appending(path: "round.jpg")
        #expect(photo.isHDR)
        try Renderer.shared.exportJPEG(photo, state(photo), to: url)
        let again = try Photo(url: url)
        #expect(again.isHDR)
        let highlight = again.full(for: state(again)).pixel(0.8, 0.72)[1]
        #expect(abs(highlight - 4) < 0.2)
        // The SDR half keeps midtones where the original had them.
        var sdr = state(again)
        sdr.dynamicRange = .sdr
        #expect(abs(again.full(for: sdr).pixel(0.2, 0.2)[1] - 0.18) < 0.01)
    }

    /// Core Image can tone-map HDR sources behind our back while saving, so compare the file itself.
    @Test func savedFilesMatchTheRenderedImage() throws {
        let photo = try Photo(url: Fixtures.hdr), s = state(photo, .strong), size = CGSize(width: 150, height: 100)
        let tiff = Fixtures.folder.appending(path: "graded.tiff"), jpeg = Fixtures.folder.appending(path: "graded.jpg")
        try Renderer.shared.exportTIFF(photo, s, to: tiff)
        try Renderer.shared.exportJPEG(photo, s, to: jpeg)
        let sdr = Renderer.shared.finished(photo, s, size: .full, headroom: 1).pixels(fit: size)
        let hdr = Renderer.shared.finished(photo, s, size: .full, headroom: nil).pixels(fit: size)
        for (name, file, expected) in [("tiff", CIImage(contentsOf: tiff), sdr), ("jpeg", CIImage(contentsOf: jpeg), sdr),
                                       ("hdr jpeg", CIImage(contentsOf: jpeg, options: [.expandToHDR: true]), hdr)] {
            let difference = largestDifference(try #require(file).pixels(fit: size), expected)
            print("value saved \(name) differs by \(difference)")
            #expect(difference < (name == "hdr jpeg" ? 0.15 : 0.02))
        }
    }

    @Test func badFilesGiveClearErrors() throws {
        let text = Fixtures.folder.appending(path: "notes.txt"), junk = Fixtures.folder.appending(path: "junk.jpg")
        try Data("hello".utf8).write(to: text)
        try Data("not a photo".utf8).write(to: junk)
        #expect(throws: PhotoError.unsupported) { try Photo(url: text) }
        #expect(throws: PhotoError.damaged) { try Photo(url: junk) }
    }
}

struct ModelTests {
    @Test func stateSurvivesJSON() throws {
        var s = EditDocumentState(globalAdjustments: .strong)
        s.localEdits = [.init(name: "Brush", mask: .brush(strokes: [.init(points: [.init(x: 0.1, y: 0.2)], size: 0.05, hardness: 0.5, opacity: 1)])),
                        .init(name: "Sky", mask: .linearGradient(start: .zero, end: .init(x: 0, y: 1), feather: 0.3))]
        #expect(try JSONDecoder().decode(EditDocumentState.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func zoomKeepsThePointUnderThePointerStill() {
        let photo = CGSize(width: 4000, height: 3000), canvas = CGSize(width: 2000, height: 1200), anchor = CGPoint(x: 900, y: 500)
        var v = Viewport()
        func under() -> CGPoint {
            let f = v.frame(photo: photo, canvas: canvas, margin: 48)
            return CGPoint(x: (anchor.x - f.minX) / f.width, y: (anchor.y - f.minY) / f.height)
        }
        let before = under()
        v.zoom(to: 2, anchor: anchor, photo: photo, canvas: canvas, margin: 48)
        #expect(abs(under().x - before.x) < 1e-9 && abs(under().y - before.y) < 1e-9)
        v.pan(by: CGSize(width: 1e6, height: 1e6), photo: photo, canvas: canvas)
        #expect(v.frame(photo: photo, canvas: canvas, margin: 48).minX <= 0.001)
        v.zoom(to: 0.01, anchor: anchor, photo: photo, canvas: canvas, margin: 48)
        #expect(v.zoom == nil)
    }
}
