import CoreImage
import MetalKit
import SwiftUI

struct CanvasView: NSViewRepresentable {
    let editor: Editor

    func makeNSView(context: Context) -> CanvasMetalView {
        let view = CanvasMetalView()
        view.editor = editor
        editor.canvas = view
        return view
    }

    func updateNSView(_ view: CanvasMetalView, context: Context) {
        if view.photo !== editor.photo {
            view.window?.makeFirstResponder(view)
        }
        view.photo = editor.photo
        view.state = editor.visibleState
        view.isDragging = editor.isDragging
        view.selected = editor.selectedID
        view.showsMask = (editor.showsMask || editor.isAdjustingMask) && !editor.showsOriginal
        _ = (editor.viewport, editor.subject) // drawing depends on these too
        view.previewsSDR = editor.previewsSDR
        view.showsHDROverlay = editor.showsHDROverlay && editor.isHDR
        view.needsDisplay = true
    }
}

/// Draws only when something changes, so an idle window uses no GPU time.
final class CanvasMetalView: MTKView, MTKViewDelegate {
    var photo: Photo?
    var state = EditDocumentState()
    var previewsSDR = false
    var isDragging = false
    var showsHDROverlay = false
    var selected: UUID?
    var showsMask = false
    weak var editor: Editor?
    private var keyMonitor: Any?
    private var zoomAnimation: Task<Void, Never>?
    var viewport: Viewport {
        get { editor?.viewport ?? Viewport() }
        set { if newValue != viewport { editor?.viewport = newValue; needsDisplay = true } }
    }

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

    @objc private func screenChanged() {
        editor?.screenShowsHDR = (window?.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        screenChanged()
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.holdsOriginal(event) == true ? nil : event
        }
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(lostKeyboard), name: NSWindow.didResignKeyNotification, object: window)
    }

    private var isHoldingOriginal = false

    /// Otherwise a key released in another app would leave the original showing.
    @objc private func lostKeyboard() {
        if isHoldingOriginal { isHoldingOriginal = false; editor?.showsOriginal = false }
    }

    /// Holding M shows the original from anywhere in the window. Space does too, unless a control needs it.
    private func holdsOriginal(_ event: NSEvent) -> Bool {
        guard event.window === window, let editor, editor.photo != nil else { return false }
        let isSpace = event.keyCode == 49, isM = event.charactersIgnoringModifiers?.lowercased() == "m"
        guard isM || isSpace else { return false }
        if event.type == .keyUp {
            guard isHoldingOriginal else { return false }
            lostKeyboard()
            return true
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]), !(window?.firstResponder is NSText),
              isM || window?.firstResponder === self || window?.firstResponder === window else { return false }
        if !event.isARepeat, !editor.showsOriginal { isHoldingOriginal = true; editor.showsOriginal = true }
        return true
    }

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }
    private var margin: CGFloat { Viewport.marginPoints * backing }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { needsDisplay = true }

    func draw(in view: MTKView) {
        let canvas = drawableSize
        guard canvas.width >= 1, let buffer = Renderer.shared.queue.makeCommandBuffer(), let drawable = currentDrawable else { return }
        let headroom = window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1
        let stripes = showsHDROverlay ? 6 * backing : nil
        let image = Self.compose(photo, state, viewport: viewport, canvas: canvas, margin: margin,
                                 headroom: previewsSDR ? 1 : headroom, stripes: stripes,
                                 selected: selected, showsMask: showsMask, isDragging: isDragging)
        if let photo, !Self.needsFull(photo, viewport.frame(photo: photo.size, canvas: canvas, margin: margin)) { photo.releaseFull() }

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

    /// Everything the canvas shows. `stripes` is the HDR overlay's spacing in pixels, or nil for no overlay.
    /// `selected` is the edit being worked on, or nil for Global. Core Image renders only the part that lands inside `canvas`.
    static func compose(_ photo: Photo?, _ state: EditDocumentState, viewport: Viewport,
                        canvas: CGSize, margin: CGFloat, headroom: Double,
                        stripes: CGFloat? = nil, selected: UUID? = nil, showsMask: Bool = false, isDragging: Bool = false) -> CIImage {
        let bounds = CGRect(origin: .zero, size: canvas)
        let backdrop = CIImage(color: background).cropped(to: bounds)
        guard let photo else { return backdrop }

        let frame = viewport.frame(photo: photo.size, canvas: canvas, margin: margin)
        let size = renderSize(photo, state, frame, selected: selected, isDragging: isDragging), cacheBefore = isDragging ? selected : nil
        func place(_ image: CIImage) -> CIImage {
            let sampled = frame.width / photo.size.width >= 2 ? image.samplingNearest() : image
            return sampled.transformed(by: CGAffineTransform(translationX: frame.minX, y: frame.minY)
                .scaledBy(x: frame.width / image.extent.width, y: frame.height / image.extent.height))
        }
        var image = place(Renderer.shared.finished(photo, state, size: size, headroom: headroom, cacheBefore: cacheBefore))
        if let stripes {
            let graded = place(Renderer.shared.graded(photo, state, size: size, cacheBefore: cacheBefore))
            image = Kernels.hdrStripes(graded, stripeColor, Float(stripes)).composited(over: image)
        }
        if showsMask, let selected, let mask = photo.mask(state[edit: selected].mask, in: CGRect(origin: .zero, size: photo.size)) {
            image = Kernels.maskOverlay(place(mask), maskColor).composited(over: image)
        }
        return image.composited(over: backdrop).cropped(to: bounds)
    }

    /// The largest size that keeps a drag smooth. Everything is redrawn in full when the drag ends.
    static func renderSize(_ photo: Photo, _ state: EditDocumentState, _ frame: CGRect, selected: UUID?, isDragging: Bool) -> Photo.RenderSize {
        let needsFull = needsFull(photo, frame)
        guard isDragging else { return needsFull ? .full : .preview }
        // Clarity and sharpening take about 3.5 ms each at preview size, and everything else very little.
        func slow(_ a: LayerAdjustment) -> Int { (a.clarity != 0 ? 1 : 0) + (a.sharpening != 0 ? 1 : 0) }
        func slow(_ edits: some Sequence<LocalEdit>) -> Int { edits.reduce(0) { $0 + ($1.isEnabled && $1.opacity > 0 ? slow($1.adjustments) : 0) } }
        let all = slow(state.globalAdjustments) + slow(state.localEdits)
        // Some RAW sliders also decode the file again, which is too slow at full size.
        if needsFull, all <= 2, photo.hasFull(for: state) { return .full }
        // What is below the edit being dragged is kept in memory.
        let index = state.localEdits.firstIndex { $0.id == selected }
        return index.map { slow(state.localEdits[$0...]) } ?? all > 3 ? .draft : .preview
    }

    /// Past the preview image's own resolution, the full-size photo is needed.
    private static func needsFull(_ photo: Photo, _ frame: CGRect) -> Bool {
        max(frame.width, frame.height) > Photo.proxyLongEdge && max(photo.size.width, photo.size.height) > Photo.proxyLongEdge
    }

    private static let stripeColor = overlayColor(.systemYellow, opacity: 1)
    private static let maskColor = overlayColor(.systemRed, opacity: 0.5)

    /// Premultiplied, as Core Image expects.
    private static func overlayColor(_ color: NSColor, opacity: CGFloat) -> CIVector {
        let c = color.usingColorSpace(NSColorSpace(cgColorSpace: Renderer.workingSpace)!)!
        return CIVector(x: c.redComponent * opacity, y: c.greenComponent * opacity, z: c.blueComponent * opacity, w: opacity)
    }

    // MARK: Zoom and pan

    override var acceptsFirstResponder: Bool { true }

    private func anchor(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x * backing, y: p.y * backing)
    }

    override func magnify(with event: NSEvent) {
        guard let photo else { return }
        zoomAnimation?.cancel()
        let current = viewport.scale(photo: photo.size, canvas: drawableSize, margin: margin)
        viewport.zoom(to: current * (1 + event.magnification), anchor: anchor(event), photo: photo.size, canvas: drawableSize, margin: margin)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let photo else { return }
        zoomAnimation?.cancel()
        viewport.pan(by: CGSize(width: event.scrollingDeltaX * backing, height: -event.scrollingDeltaY * backing),
                     photo: photo.size, canvas: drawableSize)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let photo else { return }
        zoomAnimation?.cancel()
        viewport.pan(by: CGSize(width: event.deltaX * backing, height: -event.deltaY * backing), photo: photo.size, canvas: drawableSize)
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 2 { toggleFit(at: anchor(event)) }
    }

    func toggleFit(at point: CGPoint? = nil) {
        viewport.zoom == nil ? animateZoom(to: 1, at: point) : zoomToFit()
    }

    func zoomToFit() { animateZoom(to: 0) }

    func zoom(by factor: CGFloat) {
        guard let photo else { return }
        animateZoom(to: viewport.scale(photo: photo.size, canvas: drawableSize, margin: margin) * factor)
    }

    /// Eases over 0.2 seconds. Anything below the fit size ends at Fit.
    func animateZoom(to target: CGFloat, at point: CGPoint? = nil) {
        guard let photo else { return }
        zoomAnimation?.cancel()
        let canvas = drawableSize, margin = margin, start = viewport
        var end = start
        end.zoom(to: target, anchor: point ?? CGPoint(x: canvas.width / 2, y: canvas.height / 2), photo: photo.size, canvas: canvas, margin: margin)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { viewport = end; return }
        let from = start.scale(photo: photo.size, canvas: canvas, margin: margin), to = end.scale(photo: photo.size, canvas: canvas, margin: margin)
        let began = ContinuousClock.now
        zoomAnimation = Task { [weak self] in
            while !Task.isCancelled {
                let t = min((ContinuousClock.now - began) / .seconds(0.2), 1), k = t * t * (3 - 2 * t)
                guard t < 1 else { self?.viewport = end; return }
                self?.viewport = Viewport(zoom: from * pow(to / from, k), center: CGPoint(
                    x: start.center.x + (end.center.x - start.center.x) * k, y: start.center.y + (end.center.y - start.center.y) * k))
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }
}
