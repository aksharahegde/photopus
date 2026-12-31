import CoreImage
import Foundation
import Testing
@testable import Photopus

private func largestDifference(_ a: [Float], _ b: [Float]) -> Float { a.count == b.count ? zip(a, b).map { abs($0 - $1) }.max() ?? 0 : .infinity }

@Suite(.serialized)
struct BlurTests {
    private let rect = CGRect(x: 0, y: 0, width: 1280, height: 860)
    private func grey(_ v: Double, _ r: CGRect? = nil) -> CIImage { Fixtures.color(v, v, v).cropped(to: r ?? rect) }
    /// 1 inside `r` and 0 elsewhere.
    private func box(_ r: CGRect) -> CIImage { grey(1, r).composited(over: grey(0)) }
    private func blur(_ image: CIImage, _ amounts: BlurAmounts, strength: Double = 50, boost: Double = 0) -> CIImage {
        let blur = LensBlur(enabled: true, intensity: strength, highlightBoost: boost)
        return RenderGraph.compose(image, blur, amounts, RenderGraph.blurLayers(image, blur, amounts, samples: 192))
    }
    /// 50 is 2% of the long edge.
    private let radius = 25.6

    @Test func offOrZeroChangesNothing() throws {
        let photo = try Photo(url: Fixtures.jpeg)
        var s = EditDocumentState(lensBlur: LensBlur(mode: .radial, intensity: 50, manualGeometry: .newRadial))
        let source = photo.proxy(for: s).image
        func isSame() -> Bool { Renderer.shared.graded(photo, s, size: .preview) === source }
        #expect(isSame())
        s.lensBlur.enabled = true
        #expect(!isSame())
        s.lensBlur.intensity = 0
        #expect(isSame())
        s.lensBlur = LensBlur(enabled: true, intensity: 50) // Auto, before depth is known
        #expect(isSame())
    }

    @Test func theFocusedAreaIsUntouched() {
        let source = Fixtures.scene(width: 1280, height: 860, highlight: 3)
        let left = CGRect(x: 0, y: 0, width: 640, height: 860)
        let out = blur(source, BlurAmounts(far: box(CGRect(x: 640, y: 0, width: 640, height: 860))), boost: 100)
        let sharp = left.insetBy(dx: 4, dy: 0)
        #expect(largestDifference(source.cropped(to: sharp).pixels(), out.cropped(to: sharp).pixels()) == 0)
        #expect(largestDifference(source.pixels(), out.pixels()) > 0.1)
    }

    /// The failure that ruled out Apple's own filter in Phase 1.
    @Test func aSharpSubjectDoesNotGlow() {
        let subject = box(CGRect(x: 500, y: 0, width: 280, height: 860))
        let out = blur(subject, BlurAmounts(far: grey(1), subject: subject))
        for x in [470.0, 490, 497, 783, 800] { #expect(out.pixel(x / 1280, 0.5)[0] < 0.01, "\(x)") }
        for x in [503.0, 640, 776] { #expect(out.pixel(x / 1280, 0.5)[0] > 0.99, "\(x)") }
    }

    @Test func aNearObjectSpreadsOverTheBackground() {
        let object = box(CGRect(x: 0, y: 0, width: 640, height: 860))
        let out = blur(object, BlurAmounts(near: object, far: grey(0)))
        func at(_ dx: Double) -> Float { out.pixel((640 + dx) / 1280, 0.5)[0] }
        #expect(at(-radius - 6) > 0.98 && at(radius + 6) < 0.02)
        // Half way at the edge, falling smoothly on both sides.
        #expect(abs(at(0) - 0.5) < 0.12 && at(-12) > at(0) + 0.1 && at(12) < at(0) - 0.1 && at(12) > 0.05, "\(at(-12)) \(at(0)) \(at(12))")
    }

    @Test func aLightBecomesAnEvenDisc() {
        let light = grey(50, CGRect(x: 638, y: 428, width: 4, height: 4)).composited(over: grey(0.01))
        let out = blur(light, BlurAmounts(far: grey(1)), boost: 50)
        let inside = [(0.0, 0.0), (15, 0), (-15, 0), (0, 15), (0, -15), (12, 12), (-10, 6)].map { out.pixel((640 + $0.0) / 1280, (430 + $0.1) / 860)[0] }
        let outside = out.pixel((640 + radius + 5) / 1280, 0.5)[0]
        #expect(inside.min()! > outside * 5 && inside.max()! / inside.min()! < 1.6, "\(inside) \(outside)")
    }

    @Test func flatGreyStaysFlat() {
        let half = box(CGRect(x: 300, y: 200, width: 500, height: 400))
        let out = blur(grey(0.4), BlurAmounts(near: half, far: Kernels.invertMask(half)), strength: 100, boost: 100).pixels()
        #expect(out.enumerated().allSatisfy { $0.offset % 4 == 3 || abs($0.element - 0.4) < 0.004 })
    }

    @Test func brightnessStaysInRange() throws {
        // A bright local edit next to an area that is not brightened, all blurred.
        var s = EditDocumentState(localEdits: [LocalEdit(name: "a", mask: .radialGradient(center: CGPoint(x: 0.8, y: 0.72), radii: CGSize(width: 0.1, height: 0.1), rotation: 0, feather: 0, inverted: false),
                                                         adjustments: .init(exposure: 3))])
        s.lensBlur = LensBlur(enabled: true, mode: .radial, intensity: 100, manualGeometry: .radialGradient(center: CGPoint(x: 0.1, y: 0.1), radii: CGSize(width: 0.05, height: 0.05), rotation: 0, feather: 0, inverted: false), highlightBoost: 100)
        let source = Fixtures.scene(width: 1280, height: 860)
        let amounts = try #require(s.lensBlur.shapeAmounts(in: rect)), sharp = RenderGraph.build(s, source: source)
        let image = RenderGraph.compose(sharp, s.lensBlur, amounts, RenderGraph.blurLayers(sharp, s.lensBlur, amounts, samples: 192)), peak = RenderGraph.spread(RenderGraph.peak(s, source: 1, extent: rect), by: s.lensBlur), map = try #require(peak.map)
        let values = image.pixels(), limits = map.pixels()
        let over = stride(from: 0, to: values.count, by: 4).map { max(values[$0], values[$0 + 1], values[$0 + 2]) / limits[$0] }.max()!
        #expect(over < 1.02, "nothing is brighter than the roll-off expects: \(over)")
        #expect(RenderGraph.output(image, target: 1, peak: peak).pixels().allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1.002 })
    }

    /// Core Image draws large pictures in parts. Each part must look the same on its own.
    @Test func noSeams() async throws {
        guard let url = Fixtures.real.last(where: { $0.pathExtension == "jpg" }) else { return }
        let photo = try Photo(url: url)
        guard await photo.depth.find(in: photo) else { return }
        var s = EditDocumentState(localEdits: Array(fourEdits.suffix(1)))
        s.lensBlur = LensBlur(enabled: true, intensity: 100, focusPoint: CGPoint(x: 0.5, y: 0.96), highlightBoost: 20)
        let image = Renderer.shared.finished(photo, s, size: .preview, headroom: 1), w = Int(image.extent.width), h = Int(image.extent.height), whole = image.pixels()
        for y in [0, h / 3, h / 2, h - 200] {
            let part = image.cropped(to: CGRect(x: 0, y: y, width: w, height: 200)).pixels(), start = (h - y - 200) * w * 4
            #expect(largestDifference(part, Array(whole[start..<start + part.count])) < 0.004, "\(y)")
        }
    }

    @Test func shapes() throws {
        let radial = LensBlur(enabled: true, mode: .radial, intensity: 50, manualGeometry: .radialGradient(center: CGPoint(x: 0.5, y: 0.5), radii: CGSize(width: 0.2, height: 0.1), rotation: 0, feather: 0, inverted: false), falloff: 50)
        let r = try #require(radial.shapeAmounts(in: rect)).far
        #expect(r.pixel(0.5, 0.5)[0] == 0 && r.pixel(0.58, 0.5)[0] == 0 && r.pixel(0.71, 0.5)[0] == 1)
        let linear = LensBlur(enabled: true, mode: .linear, intensity: 50, manualGeometry: .linearGradient(start: CGPoint(x: 0.5, y: 0.7), end: CGPoint(x: 0.5, y: 0.3), feather: 0), falloff: 50)
        let l = try #require(linear.shapeAmounts(in: rect)).far
        #expect(l.pixel(0.1, 0.5)[0] == 0 && l.pixel(0.9, 0.58)[0] == 0 && l.pixel(0.5, 0.71)[0] == 1 && l.pixel(0.5, 0.29)[0] == 1 && abs(l.pixel(0.5, 0.65)[0] - 0.5) < 0.03)
    }

    @Test func aFlatSceneIsNotBlurred() throws {
        let photo = try Photo(url: Fixtures.jpeg)
        photo.depth.set([Float](repeating: 3, count: 518 * 392), 518, 392, guide: photo.proxy(for: .init()).image)
        let amounts = try #require(photo.blurAmounts(LensBlur(enabled: true, intensity: 50), in: rect))
        #expect(amounts.far.pixels().enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 })
    }

    @Test func depthFollowsTheFocus() throws {
        let photo = try Photo(url: Fixtures.jpeg)
        // Near at the bottom, far at the top.
        photo.depth.set((0..<392).flatMap { row in [Float](repeating: Float(row) / 391, count: 518) }, 518, 392, guide: photo.proxy(for: .init()).image)
        #expect(abs(photo.depth.found!.depth(at: CGPoint(x: 0.5, y: 0.25)) - 0.75) < 0.01)
        let amounts = try #require(photo.blurAmounts(LensBlur(enabled: true, intensity: 50, focusPoint: CGPoint(x: 0.5, y: 0.5)), in: rect)), near = try #require(amounts.near)
        #expect(near.pixel(0.5, 0.5)[0] < 0.01 && amounts.far.pixel(0.5, 0.5)[0] < 0.01)
        #expect(near.pixel(0.5, 0.05)[0] > 0.7 && amounts.far.pixel(0.5, 0.05)[0] < 0.01 && amounts.far.pixel(0.5, 0.95)[0] > 0.7 && near.pixel(0.5, 0.95)[0] < 0.01)
    }

    @Test func realPhotos() async throws {
        var bottomIsNearer = 0
        for url in Fixtures.real {
            let photo = try Photo(url: url), t = ContinuousClock.now
            guard await photo.depth.find(in: photo) else { print("value depth: no model"); return }
            let time = Int((ContinuousClock.now - t) / .milliseconds(1)), found = try #require(photo.depth.found)
            func average(_ y: Double) -> Float { stride(from: 0.1, to: 1, by: 0.1).map { found.depth(at: CGPoint(x: $0, y: y)) }.reduce(0, +) }
            if average(0.05) > average(0.95) { bottomIsNearer += 1 }
            print("time depth \(url.lastPathComponent) \(time) ms")
        }
        if !Fixtures.real.isEmpty { #expect(bottomIsNearer * 4 >= Fixtures.real.count * 3, "the ground is nearer than the sky") }
    }

    @Test(arguments: Fixtures.real.prefix(2) + Fixtures.real.filter { $0.pathExtension == "nef" } + [Fixtures.hdr], [LensBlur.Mode.auto, .radial, .linear])
    func theExportMatches(_ url: URL, _ mode: LensBlur.Mode) async throws {
        let photo = try Photo(url: url)
        _ = await photo.subject.find(in: photo)
        guard await photo.depth.find(in: photo) else { return }
        var s = EditDocumentState(globalAdjustments: .init(contrast: 20), localEdits: Array(fourEdits.suffix(2)))
        s.dynamicRange = photo.isHDR ? .hdr : .sdr
        s.lensBlur = LensBlur(enabled: true, mode: mode, intensity: 80, focusPoint: photo.subject.focus ?? CGPoint(x: 0.5, y: 0.5), manualGeometry: mode == .linear ? .newLinear : .newRadial, highlightBoost: 30)
        let size = photo.size.width > photo.size.height ? CGSize(width: 240, height: 160) : CGSize(width: 160, height: 240)
        let preview = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
        #expect(preview.pixels().allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1.002 })
        let export = Renderer.shared.finished(photo, s, size: .full, headroom: 1).shrunk(to: preview.extent)
        let errors = zip(preview.pixels(fit: size), export.pixels(fit: size)).map { abs(pow(max($0, 0), 1 / 2.2) - pow(max($1, 0), 1 / 2.2)) }.sorted()
        let mean = errors.reduce(0, +) / Float(errors.count), p99 = errors[errors.count * 99 / 100]
        print("value blur \(mode) export \(url.lastPathComponent): mean \(mean), 99% \(p99)")
        #expect(mean < 0.005 && p99 < 0.025)
    }
}
