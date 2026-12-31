import CoreImage
import Foundation
import Testing
@testable import Photopus

private func largestDifference(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

/// One edit of each mask type, all pushed hard.
let fourEdits: [LocalEdit] = [
    LocalEdit(name: "Subject", mask: .subject, adjustments: .strong),
    LocalEdit(name: "Background", opacity: 0.7, mask: .background, adjustments: .init(exposure: -1, saturation: -40, clarity: 30)),
    LocalEdit(name: "Sky", mask: .linearGradient(start: CGPoint(x: 0.5, y: 1), end: CGPoint(x: 0.4, y: 0.4), feather: 0.8), adjustments: .strong),
    LocalEdit(name: "Spot", mask: .radialGradient(center: CGPoint(x: 0.3, y: 0.4), radii: CGSize(width: 0.25, height: 0.1), rotation: 30, feather: 0.5, inverted: false),
              adjustments: .init(exposure: 1, temperature: -40, sharpening: 80)),
]

struct LocalEditTests {
    private let rect = CGRect(x: 0, y: 0, width: 600, height: 400)
    private let left = Mask.linearGradient(start: CGPoint(x: 0.4, y: 0.5), end: CGPoint(x: 0.6, y: 0.5), feather: 1)

    private func render(_ state: EditDocumentState, _ source: CIImage) -> CIImage {
        RenderGraph.output(RenderGraph.build(state, source: source), target: 1, peak: RenderGraph.peak(state, source: 1, extent: source.extent))
    }

    @Test func nothingChangesOutsideTheMask() {
        let source = Fixtures.scene(width: 600, height: 400, highlight: 0.95)
        var s = EditDocumentState()
        for exposure in [2.0, -2] {
            s.localEdits = [LocalEdit(name: "a", mask: left, adjustments: .init(exposure: exposure, saturation: 50, clarity: 50))]
            let before = render(.init(), source), after = render(s, source)
            let outside = CGRect(x: 362, y: 0, width: 238, height: 400)
            #expect(largestDifference(before.cropped(to: outside).pixels(), after.cropped(to: outside).pixels()) < 0.0005)
            #expect(abs(before.pixel(0.15, 0.2)[1] - after.pixel(0.15, 0.2)[1]) > 0.05)
            // And nothing is clipped flat where it got brighter.
            #expect(after.pixels().allSatisfy { $0 >= 0 && $0 <= 1 })
        }
    }

    @Test func offZeroOpacityAndNeutralAreTheSameAsDeleted() {
        let source = Fixtures.scene(width: 600, height: 400)
        var s = EditDocumentState(), edit = LocalEdit(name: "a", mask: left, adjustments: .strong)
        let plain = RenderGraph.build(s, source: source)
        edit.isEnabled = false
        s.localEdits = [edit]
        #expect(RenderGraph.build(s, source: source) === plain)
        edit.isEnabled = true
        edit.opacity = 0
        s.localEdits = [edit]
        #expect(RenderGraph.build(s, source: source) === plain && RenderGraph.peak(s, source: 1, extent: rect).map == nil)
        s.localEdits = [LocalEdit(name: "a", mask: left)]
        #expect(RenderGraph.build(s, source: source) === plain)
        // No subject to act on.
        s.localEdits = [LocalEdit(name: "a", mask: .subject, adjustments: .strong)]
        #expect(RenderGraph.build(s, source: source) === plain && RenderGraph.peak(s, source: 1, extent: rect).map == nil)
    }

    @Test func orderMattersOnlyWhereMasksOverlap() {
        let source = Fixtures.scene(width: 600, height: 400)
        let a = LocalEdit(name: "a", mask: .linearGradient(start: CGPoint(x: 0.6, y: 0.5), end: CGPoint(x: 0.7, y: 0.5), feather: 1), adjustments: .init(exposure: 1.5))
        let b = LocalEdit(name: "b", mask: .linearGradient(start: CGPoint(x: 0.4, y: 0.5), end: CGPoint(x: 0.3, y: 0.5), feather: 1), adjustments: .init(contrast: 100))
        var one = EditDocumentState(), two = EditDocumentState()
        one.localEdits = [a, b]
        two.localEdits = [b, a]
        let x = RenderGraph.build(one, source: source), y = RenderGraph.build(two, source: source)
        func difference(_ from: CGFloat, _ to: CGFloat) -> Float {
            let part = CGRect(x: from * 600, y: 0, width: (to - from) * 600, height: 400)
            return largestDifference(x.cropped(to: part).pixels(), y.cropped(to: part).pixels())
        }
        #expect(difference(0, 0.29) < 0.001 && difference(0.71, 1) < 0.001 && difference(0.45, 0.55) > 0.02)
    }

    @Test func blendKeepsExtremeValues() {
        let small = CGRect(x: 0, y: 0, width: 4, height: 4)
        let a = Fixtures.color(6, -0.4, 0.5).cropped(to: small), b = Fixtures.color(8, -0.2, 0.5).cropped(to: small)
        let mixed = Kernels.blendEdit(a, b, Fixtures.color(0.5, 0, 0).cropped(to: small), Float(1)).pixels()
        #expect(abs(mixed[0] - 7) < 0.02 && abs(mixed[1] + 0.3) < 0.01)
    }

    @Test func gradientsHaveTheRightShapeAtAnySize() throws {
        for scale in [1.0, 4] {
            let extent = CGRect(x: 0, y: 0, width: 600 * scale, height: 400 * scale)
            let linear = try #require(left.gradient(in: extent))
            #expect(linear.pixel(0.1, 0.5)[0] > 0.999 && abs(linear.pixel(0.5, 0.5)[0] - 0.5) < 0.02 && linear.pixel(0.9, 0.5)[0] < 0.001)
            #expect(abs(linear.pixel(0.45, 0.1)[0] - 0.844) < 0.02)

            // Long side 180 px of a 600 px long edge, standing upright although the photo is wide.
            let ellipse = try #require(Mask.radialGradient(center: CGPoint(x: 0.5, y: 0.5), radii: CGSize(width: 0.3, height: 0.1), rotation: 90, feather: 0.2, inverted: false).gradient(in: extent))
            func at(_ dx: Double, _ dy: Double) -> Float { ellipse.pixel(0.5 + dx / 600, 0.5 + dy / 400)[0] }
            #expect(at(0, 0) > 0.99 && at(0, 140) > 0.99 && at(0, 185) < 0.01)
            #expect(at(45, 0) > 0.9 && at(65, 0) < 0.01)
        }
        let turned = try #require(Mask.radialGradient(center: CGPoint(x: 0.5, y: 0.5), radii: CGSize(width: 0.3, height: 0.05), rotation: 45, feather: 0.1, inverted: true).gradient(in: rect))
        // Anticlockwise: inside towards the upper right, outside towards the upper left.
        #expect(turned.pixel(0.5 + 100.0 / 600, 0.75)[0] < 0.01 && turned.pixel(0.5 - 100.0 / 600, 0.75)[0] > 0.99)
    }

    @Test func peakMapMatchesItsCPUCopy() throws {
        var s = EditDocumentState()
        s.localEdits = [LocalEdit(name: "a", mask: left, adjustments: .strong)]
        let peak = RenderGraph.peak(s, source: 1, extent: rect), map = try #require(peak.map)
        #expect(abs(Double(map.pixel(0.1, 0.5)[0]) / peak.highest - 1) < 0.01 && abs(map.pixel(0.9, 0.5)[0] - 1) < 0.001)
    }
}

/// These need a photo Vision finds a subject in, so they use real photos.
@Suite(.serialized)
struct SubjectTests {
    @Test func aPhotoWithoutASubjectIsLeftAlone() async throws {
        let url = Fixtures.folder.appending(path: "plain-\(UUID()).jpg")
        try Renderer.shared.export.writeJPEGRepresentation(of: Fixtures.color(0.3, 0.3, 0.3).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600)), to: url, colorSpace: Renderer.displayP3)
        let photo = try Photo(url: url)
        #expect(await photo.subject.find(in: photo) == false)
        var s = EditDocumentState()
        s.localEdits = [LocalEdit(name: "s", mask: .subject, adjustments: .strong), LocalEdit(name: "b", mask: .background, adjustments: .strong)]
        let same = Renderer.shared.graded(photo, s, size: .preview) === photo.proxy(for: s).image
        #expect(same)
    }

    @Test func subjectMasks() async throws {
        var found = 0
        for url in Fixtures.real {
            let photo = try Photo(url: url), t = ContinuousClock.now
            let hasSubject = await photo.subject.find(in: photo)
            let time = (ContinuousClock.now - t) / .milliseconds(1)
            guard hasSubject else { print("value subject \(url.lastPathComponent): none, \(Int(time)) ms"); continue }
            found += 1
            let extent = CGRect(origin: .zero, size: photo.size), size = photo.size.width > photo.size.height ? CGSize(width: 240, height: 180) : CGSize(width: 180, height: 240)
            let preview = photo.proxy(for: .init()).image.extent
            let subject = try #require(photo.mask(.subject, in: preview)), background = try #require(photo.mask(.background, in: preview))
            let a = subject.pixels(fit: size), b = background.pixels(fit: size)
            let whole = zip(a, b).enumerated().filter { $0.offset % 4 == 0 }.allSatisfy { abs($0.element.0 + $0.element.1 - 1) < 0.002 }
            #expect(whole)
            let full = try #require(photo.mask(.subject, in: extent)).pixels(fit: size)
            let errors = zip(a, full).map { abs($0 - $1) }, mean = errors.reduce(0, +) / Float(errors.count)
            print("value subject \(url.lastPathComponent): \(Int(time)) ms, preview against full mean \(mean) max \(errors.max()!)")
            #expect(mean < 0.005)
        }
        if !Fixtures.real.isEmpty { #expect(found >= 5) }
    }

    @Test(arguments: [Fixtures.jpeg, Fixtures.hdr] + Fixtures.real.prefix(3) + Fixtures.real.filter { $0.pathExtension == "nef" })
    func fourEditsMatchTheExportAndStayInRange(_ url: URL) async throws {
        let photo = try Photo(url: url)
        _ = await photo.subject.find(in: photo)
        var s = EditDocumentState(globalAdjustments: .init(contrast: 20, clarity: 20), localEdits: fourEdits)
        s.dynamicRange = photo.isHDR ? .hdr : .sdr
        let size = photo.size.width > photo.size.height ? CGSize(width: 240, height: 160) : CGSize(width: 160, height: 240)
        let preview = Renderer.shared.finished(photo, s, size: .preview, headroom: 1)
        let whole = preview.pixels()
        let inRange = whole.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1.002 }
        #expect(inRange)
        func compare(_ other: CIImage, _ name: String, mean: Float, p99: Float) {
            let errors = zip(preview.pixels(fit: size), other.pixels(fit: size)).map { abs(pow(max($0, 0), 1 / 2.2) - pow(max($1, 0), 1 / 2.2)) }.sorted()
            let m = errors.reduce(0, +) / Float(errors.count), p = errors[errors.count * 99 / 100]
            print("value \(name) \(url.lastPathComponent): mean \(m), 99% \(p)")
            #expect(m < mean && p < p99)
        }
        compare(Renderer.shared.finished(photo, s, size: .full, headroom: 1).shrunk(to: preview.extent), "four edits, export", mean: 0.005, p99: 0.025)
        compare(Renderer.shared.finished(photo, s, size: .draft, headroom: 1), "four edits, draft", mean: 0.02, p99: 0.08)
        // The cache must follow every change below the edit being dragged.
        for change in 0..<4 {
            switch change {
            case 1: s.globalAdjustments.exposure = 0.5
            case 2: s.localEdits[0].opacity = 0.5
            case 3: s.localEdits.swapAt(0, 2)
            default: break
            }
            let id = s.localEdits[3].id
            let cached = Renderer.shared.finished(photo, s, size: .preview, headroom: 1, cacheBefore: id).pixels(fit: size)
            let fresh = Renderer.shared.finished(photo, s, size: .preview, headroom: 1).pixels(fit: size)
            let difference = largestDifference(cached, fresh)
            #expect(difference < 0.004)
        }
    }
}
