import CoreImage
import Metal
import SwiftUI
import Testing
@testable import Photopus

@Suite(.serialized)
struct CanvasTests {
    /// Draws like the real canvas and returns the texture. `ms` covers building, encoding and GPU work.
    @MainActor private func draw(_ photo: Photo, _ state: EditDocumentState, _ viewport: Viewport, _ size: CGSize) throws -> (texture: any MTLTexture, ms: Double) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: Int(size.width), height: Int(size.height), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite, .renderTarget]
        let texture = try #require(Renderer.shared.device.makeTexture(descriptor: d))
        let buffer = try #require(Renderer.shared.queue.makeCommandBuffer())
        let image = CanvasMetalView.compose(photo, state, viewport: viewport, canvas: size, margin: 48, headroom: 1)
        let start = ContinuousClock.now
        try CanvasMetalView.encode(image, size: size, into: buffer) { texture }
        buffer.commit()
        buffer.waitUntilCompleted()
        let t = (ContinuousClock.now - start).components
        return (texture, Double(t.seconds) * 1000 + Double(t.attoseconds) / 1e15)
    }

    private func read(_ texture: any MTLTexture, _ x: Int, _ y: Int) -> [Float] {
        var half = [Float16](repeating: 0, count: 4)
        texture.getBytes(&half, bytesPerRow: 8, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return half.map(Float.init)
    }

    /// Phase 40: Before & After shows the original left of the divider and the edits right of it, lined up.
    @Test @MainActor func splitShowsBeforeLeftAndAfterRight() throws {
        let size = CGSize(width: 1500, height: 1000), photo = try Photo(url: Fixtures.jpeg)
        var edited = EditDocumentState()
        edited.globalAdjustments.exposure = 2
        let after = CanvasMetalView.compose(photo, edited, viewport: .init(), canvas: size, margin: 48, headroom: 1)
        let before = CanvasMetalView.compose(photo, .init(), viewport: .init(), canvas: size, margin: 48, headroom: 1)
        let split = CanvasMetalView.splitting(after, before, at: 750)
        let context = CIContext()
        func pixel(_ image: CIImage, _ x: Int) -> [UInt8] {
            var p = [UInt8](repeating: 0, count: 4)
            context.render(image, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: 500, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return p
        }
        #expect(pixel(split, 700) == pixel(before, 700) && pixel(split, 800) == pixel(after, 800))
        #expect(pixel(before, 700) != pixel(after, 700), "the edit shows")
    }

    /// The scene's red patch is low and its white patch is high. Row zero is the top of the screen.
    @Test @MainActor func photoIsUprightAndFramed() throws {
        let size = CGSize(width: 1500, height: 1000), photo = try Photo(url: Fixtures.jpeg)
        let t = try draw(photo, .init(), .init(), size).texture
        let f = Viewport().frame(photo: photo.size, canvas: size, margin: 48)
        func at(_ x: Double, _ y: Double) -> [Float] { read(t, Int(f.minX + f.width * x), Int(size.height - (f.minY + f.height * y))) }
        let red = at(0.55, 0.25), white = at(0.8, 0.72), border = read(t, 5, 5)
        #expect(red[0] > 0.4 && red[1] < 0.1)
        #expect(white[1] > 0.95)
        #expect(abs(border[0] - 0.01298) < 0.002 && abs(border[0] - border[2]) < 0.001)
    }

    /// Metal textures stop at 16384 pixels, and panoramas do not.
    @Test @MainActor func aVeryWidePhotoDrawsAtFullSize() throws {
        let url = Fixtures.folder.appending(path: "wide.jpg")
        try Renderer.shared.export.writeJPEGRepresentation(of: Fixtures.color(0.5, 0.05, 0.05).cropped(to: CGRect(x: 0, y: 0, width: 17000, height: 400)),
                                                           to: url, colorSpace: Renderer.displayP3)
        let t = try draw(Photo(url: url), .init(), Viewport(zoom: 1), CGSize(width: 800, height: 600)).texture
        #expect(read(t, 400, 300)[0] > 0.4)
    }

    @Test(arguments: [Fixtures.hdr] + Fixtures.real.prefix(1) + Fixtures.real.filter { $0.pathExtension == "nef" })
    @MainActor func speed(_ url: URL) throws {
        let photo = try Photo(url: url), size = CGSize(width: 2560, height: 1600)
        var s = EditDocumentState(globalAdjustments: .strong)
        s.dynamicRange = photo.isHDR ? .hdr : .sdr
        for (name, viewport) in [("fit", Viewport()), ("100%", Viewport(zoom: 1))] {
            var times: [Double] = []
            for i in 0..<16 {
                s.globalAdjustments.contrast = Double(i)
                let ms = try draw(photo, s, viewport, size).ms
                if i > 3 { times.append(ms) }
            }
            print("time \(url.lastPathComponent) \(name): \(times.sorted()[times.count / 2]) ms")
        }
    }
}

@MainActor @Suite(.serialized) struct MinimisedCanvasTests {
    @Test func aMinimisedWindowFreesTheFullSizePhoto() async throws {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        let photo = try #require(editor.photo), size = CGSize(width: 600, height: 440)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CanvasView(editor: editor).frame(width: size.width, height: size.height))
        window.orderFront(nil)
        defer { window.close() }
        func wait(_ isDone: () -> Bool) async throws { for _ in 0..<100 where !isDone() { try await Task.sleep(for: .milliseconds(50)) } }
        try await wait { editor.canvas != nil }
        editor.viewport = Viewport(zoom: 1)
        try await wait { photo.hasFull(for: editor.state) }
        #expect(photo.hasFull(for: editor.state))
        window.miniaturize(nil)
        try await wait { window.isMiniaturized && !photo.hasFull(for: editor.state) }
        #expect(window.isMiniaturized && !photo.hasFull(for: editor.state))
        window.deminiaturize(nil)
        try await wait { photo.hasFull(for: editor.state) }
        #expect(photo.hasFull(for: editor.state), "it is sharp again")
    }
}
