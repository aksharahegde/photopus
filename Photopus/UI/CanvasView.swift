import CoreImage
import MetalKit
import SwiftUI

struct CanvasView: NSViewRepresentable {
    let photo: Photo?
    let state: EditDocumentState

    func makeNSView(context: Context) -> CanvasMetalView { CanvasMetalView() }

    func updateNSView(_ view: CanvasMetalView, context: Context) {
        if view.photo !== photo { view.viewport = Viewport() }
        view.photo = photo
        view.state = state
        view.needsDisplay = true
    }
}

/// Draws only when something changes, so an idle window uses no GPU time.
final class CanvasMetalView: MTKView, MTKViewDelegate {
    var photo: Photo?
    var state = EditDocumentState()
    var viewport = Viewport() { didSet { if viewport != oldValue { needsDisplay = true } } }

    /// The one hard-coded colour in the app: see docs/design.md §4.
    private static let background = CIColor(red: 30 / 255, green: 30 / 255, blue: 30 / 255,
                                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!

    init() {
        super.init(frame: .zero, device: Renderer.shared.device)
        framebufferOnly = false
        colorPixelFormat = .rgba16Float
        colorspace = Renderer.workingSpace
        (layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = true
        isPaused = true
        enableSetNeedsDisplay = true
        delegate = self
        // Brightness changes and moving between screens both change the available headroom.
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: name, object: nil)
        }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func screenChanged() { needsDisplay = true }

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }
    private var margin: CGFloat { Viewport.marginPoints * backing }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { needsDisplay = true }

    func draw(in view: MTKView) {
        let canvas = drawableSize
        guard canvas.width >= 1, let buffer = Renderer.shared.queue.makeCommandBuffer(), let drawable = currentDrawable else { return }
        let headroom = window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1
        let image = Self.compose(photo, state, viewport: viewport, canvas: canvas, margin: margin, headroom: headroom)

        do {
            try Self.encode(image, size: canvas, into: buffer) { drawable.texture }
        } catch {
            assertionFailure("Canvas render failed: \(error)")
        }
        buffer.present(drawable)
        buffer.commit()
    }

    static func encode(_ image: CIImage, size: CGSize, into buffer: any MTLCommandBuffer, texture: @escaping () -> any MTLTexture) throws {
        let destination = CIRenderDestination(width: Int(size.width), height: Int(size.height), pixelFormat: .rgba16Float,
                                              commandBuffer: buffer, mtlTextureProvider: texture)
        destination.colorSpace = Renderer.workingSpace
        destination.isFlipped = true
        try Renderer.shared.preview.startTask(toRender: image, from: CGRect(origin: .zero, size: size), to: destination, at: .zero)
    }

    /// Everything the canvas shows. Core Image renders only the part that lands inside `canvas`.
    static func compose(_ photo: Photo?, _ state: EditDocumentState, viewport: Viewport,
                        canvas: CGSize, margin: CGFloat, headroom: Double) -> CIImage {
        let bounds = CGRect(origin: .zero, size: canvas)
        let backdrop = CIImage(color: background).cropped(to: bounds)
        guard let photo else { return backdrop }

        let frame = viewport.frame(photo: photo.size, canvas: canvas, margin: margin)
        // Past the preview image's own resolution, switch to the full-size source.
        let needsFull = max(frame.width, frame.height) > Photo.proxyLongEdge && max(photo.size.width, photo.size.height) > Photo.proxyLongEdge
        var image = Renderer.shared.finished(photo, state, fullSize: needsFull, headroom: headroom)
        let scale = CGSize(width: frame.width / image.extent.width, height: frame.height / image.extent.height)
        if frame.width / photo.size.width >= 2 { image = image.samplingNearest() }
        return image
            .transformed(by: CGAffineTransform(translationX: frame.minX, y: frame.minY).scaledBy(x: scale.width, y: scale.height))
            .composited(over: backdrop).cropped(to: bounds)
    }

    // MARK: Zoom and pan

    override var acceptsFirstResponder: Bool { true }

    private func anchor(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x * backing, y: p.y * backing)
    }

    override func magnify(with event: NSEvent) {
        guard let photo else { return }
        let current = viewport.scale(photo: photo.size, canvas: drawableSize, margin: margin)
        viewport.zoom(to: current * (1 + event.magnification), anchor: anchor(event), photo: photo.size, canvas: drawableSize, margin: margin)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let photo else { return }
        viewport.pan(by: CGSize(width: event.scrollingDeltaX * backing, height: -event.scrollingDeltaY * backing),
                     photo: photo.size, canvas: drawableSize)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let photo else { return }
        viewport.pan(by: CGSize(width: event.deltaX * backing, height: -event.deltaY * backing), photo: photo.size, canvas: drawableSize)
    }

    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 2, let photo else { return }
        if viewport.zoom == nil {
            viewport.zoom(to: 1, anchor: anchor(event), photo: photo.size, canvas: drawableSize, margin: margin)
        } else {
            viewport = Viewport()
        }
    }
}
