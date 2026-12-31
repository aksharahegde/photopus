import CoreImage
import Foundation
import Testing
@testable import Photopus

/// Whole canvas frames while painting, with four local edits. Prints times, and fails only when far too slow.
@MainActor @Suite(.serialized)
struct BrushSpeedTests {
    private func path(_ points: Int, _ size: Double, _ i: Int = 0) -> BrushStroke {
        BrushStroke(points: (0..<points).map { n in
            let t = Double(n) * 0.05 + Double(i)
            return CGPoint(x: 0.5 + 0.35 * sin(t), y: 0.5 + 0.35 * sin(t * 1.3 + Double(i)))
        }, size: size, hardness: 0, opacity: 0.8)
    }

    /// An ordinary photo, and the same one enlarged to 50 MP.
    @Test(arguments: [1.0, 2]) func painting(_ scale: Double) async throws {
        guard var url = Fixtures.real.first else { return }
        if scale > 1 {
            let large = Fixtures.folder.appending(path: "large.jpg"), image = try #require(CIImage(contentsOf: url, options: [.applyOrientationProperty: true]))
            try Renderer.shared.export.writeJPEGRepresentation(of: image.transformed(by: .init(scaleX: scale, y: scale)).settingProperties([:]), to: large, colorSpace: Renderer.displayP3)
            url = large
        }
        defer { if scale > 1 { try? FileManager.default.removeItem(at: url) } }
        let photo = try Photo(url: url), canvas = CGSize(width: 2560, height: 1600), queue = Renderer.shared.queue
        _ = await photo.subject.find(in: photo)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 2560, height: 1600, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderWrite, .shaderRead]
        descriptor.storageMode = .private
        let target = try #require(Renderer.shared.device.makeTexture(descriptor: descriptor)), started = ContinuousClock.now
        for (name, look) in [("light and colour", LayerAdjustment(exposure: 0.5, contrast: 20, temperature: 20, saturation: 20)), ("everything", .strong)] {
            for (place, viewport) in [("Fit", Viewport()), ("100%", Viewport(zoom: 1))] {
                guard ContinuousClock.now - started < .seconds(25) else { print("value stopped early"); return }
                var s = EditDocumentState(globalAdjustments: look, localEdits: fourEdits)
                for i in 0..<4 { s.localEdits[i].adjustments = look }
                s.localEdits[3].mask = .brush(strokes: (0..<20).map { path(100, 0.05, $0) })
                let id = s.localEdits[3].id, done = s
                func frame(_ dragging: Bool) throws -> Double {
                    let t = ContinuousClock.now, buffer = try #require(queue.makeCommandBuffer())
                    let image = CanvasMetalView.compose(photo, s, viewport: viewport, canvas: canvas, margin: 48, headroom: 1, selected: id, maskOpacity: dragging ? 1 : 0, isDragging: dragging)
                    photo.brush.releaseUnused()
                    try CanvasMetalView.encode(image, size: canvas, into: buffer) { target }
                    buffer.commit()
                    buffer.waitUntilCompleted()
                    return (ContinuousClock.now - t) / .milliseconds(1)
                }
                _ = try frame(false)
                // The width of a 400 pt brush on screen.
                let long = max(photo.size.width, photo.size.height), size = place == "Fit" ? 800 / 2512 : 800 / long, whole = path(300, size)
                var times: [Double] = []
                for n in stride(from: 10, through: 300, by: 10) {
                    s = done
                    var part = whole
                    part.points = Array(whole.points.prefix(n))
                    s.localEdits[3].mask.add(part)
                    times.append(try frame(true))
                }
                let sorted = times.dropFirst().sorted()
                print("time paint \(Int(photo.size.width * photo.size.height / 1e6)) MP, \(name), \(place): first \(Int(times[0])) median \(sorted[sorted.count / 2]) worst \(sorted.last!) still \(Int(try frame(false))) ms")
                #expect(sorted[sorted.count / 2] < 40)
            }
        }
        photo.releaseFull()
    }

    @Test func threeHundredStrokes() throws {
        let strokes = (0..<300).map { path(200, 0.04, $0) }
        for size in [CGSize(width: 2560, height: 1920), CGSize(width: 8160, height: 6120)] {
            let t = ContinuousClock.now
            _ = BrushMasks().image(strokes, size: size)
            print("time 300 strokes at \(Int(size.width)): \((ContinuousClock.now - t) / .milliseconds(1)) ms")
        }
        var s = EditDocumentState(localEdits: [LocalEdit(name: "b", mask: .brush(strokes: strokes.map { stroke in
            var stroke = stroke
            stroke.points = stroke.points.map { CGPoint(x: ($0.x * 1e5).rounded() / 1e5, y: ($0.y * 1e5).rounded() / 1e5) }
            return stroke
        }))])
        s.source = SourceInfo(fingerprint: "x", width: 1, height: 1)
        let photo = Fixtures.folder.appending(path: "many.jpg"), sidecar = Sidecar(photo: photo, fingerprint: "x", fallbackFolder: Fixtures.folder)
        try Data().write(to: photo) // edits go beside a photo only while it is there
        sidecar.save(s)
        var t = ContinuousClock.now
        Sidecar.waitForSaves()
        let saving = (ContinuousClock.now - t) / .milliseconds(1), bytes = try Data(contentsOf: sidecar.beside).count
        t = .now
        #expect(sidecar.load() == .edits(s))
        print("time 300 strokes saved: \(bytes / 1024) KB, write \(saving) ms, read \((ContinuousClock.now - t) / .milliseconds(1)) ms")
    }
}
