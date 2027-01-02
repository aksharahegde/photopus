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
        // Previous or Next Photo gives the window a new editor.
        if view.editor !== editor {
            view.editor = editor
            editor.canvas = view
            view.noteSize()
        }
        if view.photo !== editor.photo {
            view.window?.makeFirstResponder(view)
        }
        view.photo = editor.photo
        view.state = editor.visibleState
        view.isDragging = editor.isDragging
        // For the other tabs, everything before lens blur is kept while dragging.
        let selected = editor.tab == .adjust ? editor.selectedID : LensBlur.step
        if view.selected != selected { view.endFade() }
        view.selected = selected
        view.showsDepth = editor.showsDepthMap
        view.isPainting = editor.painting != nil
        view.showsMask = (editor.showsMask || editor.isAdjustingMask) && !editor.showsOriginal && editor.previewedStep == nil
        view.showsClipping = editor.showsClipping || editor.isShowingClipping
        view.isWhole = editor.showsWholePhoto
        _ = (editor.viewport, editor.subject, editor.areas, editor.parts, editor.depth, editor.cropProgress, editor.state.crop) // drawing depends on these too
        view.split = editor.drawnSplit
        view.original = editor.originalState
        view.previewsSDR = editor.previewsSDR
        view.showsHDROverlay = editor.showsHDROverlay && editor.isHDR
        view.updateBrush()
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
    /// Before & After: the divider as a fraction of the width, and what the left side shows.
    var split: Double?
    var original = EditDocumentState()
    var showsMask = false
    var showsClipping = false
    var showsDepth = false
    /// The Crop tab: the whole photo, turned.
    var isWhole = false
    /// The mask shows while painting, then fades.
    var isPainting = false { didSet { if oldValue, !isPainting { fadeMask() } } }
    private var fade = 0.0
    private var fadeAnimation: Task<Void, Never>?
    private let ring = BrushRing()
    private var isHovering = false
    /// False once the mouse has moved far enough to be a drag.
    private var isClick = false
    private var pressed = CGPoint.zero
    /// Space is held to move the photo while a brush is selected.
    private var isPanning = false { didSet { if isPanning != oldValue { updateBrush() } } }
    weak var editor: Editor?
    private var keyMonitor: Any?
    private var zoomAnimation: Task<Void, Never>?
    private var keeping: (key: Photo.FinishedKey, isFull: Bool, task: Task<Void, Never>)?
    /// What was last drawn during a drag. It stays exactly like that until the final picture is ready.
    private var dragged: (state: EditDocumentState, selected: UUID?)?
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
        clipsToBounds = true
        addSubview(ring)
        // Brightness changes and moving between screens both change the available headroom.
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: name, object: nil)
        }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func screenChanged() {
        editor?.screenShowsHDR = (window?.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1
        noteSize()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        screenChanged()
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            self?.handlesKey(event) == true ? nil : event
        }
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(lostKeyboard), name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(releaseHidden), name: NSWindow.didMiniaturizeNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didDeminiaturizeNotification, object: window)
    }

    /// In the Dock nothing is drawn, so nothing else would free the full-size images of a zoomed photo: 900 MB at 50 MP.
    @objc private func releaseHidden() {
        let last = keeping?.task
        last?.cancel()
        keeping = nil
        Task { [weak self] in
            await last?.value // it may still be decoding the photo
            if let self, window?.isMiniaturized == true { photo?.releaseFull() }
        }
    }

    private var isHoldingOriginal = false

    /// Otherwise a key released in another app would leave the original showing.
    @objc private func lostKeyboard() {
        if isHoldingOriginal { isHoldingOriginal = false; editor?.showsOriginal = false }
        isPanning = false
        finishStroke()
    }

    private func handlesKey(_ event: NSEvent) -> Bool {
        if event.type == .flagsChanged {
            updateBrush() // Option erases
            return false
        }
        if event.type == .keyDown, event.window === window, let editor, editor.tab == .crop, !(window?.firstResponder is NSText), event.modifierFlags.isDisjoint(with: [.command, .option, .control]) {
            switch event.keyCode {
            case 36, 76: editor.finishCrop(); return true // Return, Enter
            case 53: editor.cancelCrop(); return true // Esc
            default: break
            }
        }
        if event.type == .keyDown, event.window === window, let editor, editor.isBrushSelected, !(window?.firstResponder is NSText),
           event.modifierFlags.isDisjoint(with: [.command, .option, .control]), let key = event.charactersIgnoringModifiers, key == "[" || key == "]" {
            editor.brush.resize(up: key == "]")
            return true
        }
        return holdsOriginal(event)
    }

    /// Holding M shows the original from anywhere in the window. Space does too, unless a control needs it
    /// or a brush is selected: then it moves the photo.
    private func holdsOriginal(_ event: NSEvent) -> Bool {
        guard event.window === window, let editor, editor.photo != nil else { return false }
        let isSpace = event.keyCode == 49, isM = event.charactersIgnoringModifiers?.lowercased() == "m"
        guard isM || isSpace else { return false }
        if event.type == .keyUp {
            if isSpace, isPanning { isPanning = false; return true }
            guard isHoldingOriginal else { return false }
            isHoldingOriginal = false
            editor.showsOriginal = false
            return true
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]), !(window?.firstResponder is NSText),
              isM || window?.firstResponder === self || window?.firstResponder === window else { return false }
        if isSpace, editor.isBrushSelected { isPanning = true; return true }
        if !event.isARepeat, !editor.showsOriginal { isHoldingOriginal = true; editor.showsOriginal = true }
        return true
    }

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }
    private var margin: CGFloat { Viewport.marginPoints * backing }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        noteSize(size)
        needsDisplay = true
    }

    /// For the zoom indicator. Only when it changes, as the editor is observed.
    func noteSize(_ size: CGSize? = nil) {
        guard let editor else { return }
        let size = size ?? drawableSize
        if editor.canvasSize != size { editor.canvasSize = size }
        if editor.canvasBacking != backing { editor.canvasBacking = backing }
    }

    func draw(in view: MTKView) {
        // Drawing would decode the full-size photo again.
        if window?.isMiniaturized == true { return releaseHidden() }
        let canvas = drawableSize
        guard canvas.width >= 1, let buffer = Renderer.shared.queue.makeCommandBuffer(), let drawable = currentDrawable else { return }
        let headroom = window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1
        let stripes = showsHDROverlay ? 6 * backing : nil, isMoving = isDragging || isPainting || fade > 0
        if isDragging || isPainting { dragged = (state, selected) }
        var image = Self.compose(photo, state, viewport: viewport, canvas: canvas, margin: margin,
                                 headroom: previewsSDR ? 1 : headroom, stripes: stripes,
                                 selected: selected, maskOpacity: showsMask || isPainting ? 1 : fade,
                                 isDragging: isMoving || stripes == nil && dragged?.state == state && dragged?.selected == selected, isQuick: stripes == nil, showsDepth: showsDepth, whole: isWhole ? map : nil, clipping: showsClipping)
        if let split, !showsDepth {
            // A quick picture: it has no adjustments, and must not take the edits' kept one away.
            let before = Self.compose(photo, original, viewport: viewport, canvas: canvas, margin: margin, headroom: previewsSDR ? 1 : headroom, isDragging: true)
            image = Self.splitting(image, before, at: canvas.width * split)
        }
        photo?.brush.releaseUnused()
        keepFinished(headroom: previewsSDR ? 1 : headroom, canvas)

        do {
            try Self.encode(image, size: canvas, into: buffer) { drawable.texture }
        } catch {
            assertionFailure("Canvas render failed: \(error)")
        }
        buffer.present(drawable)
        buffer.commit()
    }

    /// The window never waits for the final quality. It draws a quick picture, and the finished one is made here,
    /// in the background, one at a time. It also makes moving around smooth however many edits there are.
    private func keepFinished(headroom: Double, _ canvas: CGSize) {
        guard let photo else { return }
        let state = state, key = photo.finishedKey(state, headroom), isZoomed = !isWhole && Self.needsFull(photo, viewport.scale(photo: shown, canvas: canvas, margin: margin))
        let isWanted = !showsDepth && !isDragging && !isPainting && (isZoomed || !Self.isFinalWhenQuick(photo, state))
        // Still being made for this same picture: moving the photo must not start it again.
        if isWanted, let keeping, keeping.key == key, keeping.isFull == isZoomed { return }
        let previous = keeping?.task
        previous?.cancel()
        keeping = nil
        if !isZoomed { photo.releaseFull() } else if photo.keptFinished(state, headroom: headroom) == nil { photo.releaseFinished() }
        guard isWanted, photo.keptFinished(state, headroom: headroom, isFull: isZoomed) == nil else { return }
        keeping = (key, isZoomed, Task.detached(priority: .userInitiated) { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            photo.keepFinished(state, headroom: headroom, isFull: isZoomed)
            // Shows it. If it came too late, this frees what it used.
            await MainActor.run { self?.needsDisplay = true }
        })
    }

    static func encode(_ image: CIImage, size: CGSize, into buffer: any MTLCommandBuffer, texture: @escaping () -> any MTLTexture) throws {
        let destination = CIRenderDestination(width: Int(size.width), height: Int(size.height), pixelFormat: .rgba16Float,
                                              commandBuffer: buffer, mtlTextureProvider: texture)
        destination.colorSpace = Renderer.workingSpace
        destination.isFlipped = true
        try Renderer.shared.preview.startTask(toRender: image, from: CGRect(origin: .zero, size: size), to: destination, at: .zero)
    }

    /// Everything the canvas shows. `stripes` is the HDR overlay's spacing in pixels, or nil for no overlay.
    /// `isQuick` allows the quality of a drag until `Photo.keepFinished` is done.
    /// `selected` is the edit being worked on, nil for Global, or `LensBlur.step`. Core Image renders only the part that lands inside `canvas`.
    static func compose(_ photo: Photo?, _ state: EditDocumentState, viewport: Viewport,
                        canvas: CGSize, margin: CGFloat, headroom: Double,
                        stripes: CGFloat? = nil, selected: UUID? = nil, maskOpacity: Double = 0, isDragging: Bool = false, isQuick: Bool = false, showsDepth: Bool = false, whole: CanvasMap? = nil,
                        clipping: Bool = false) -> CIImage {
        let bounds = CGRect(origin: .zero, size: canvas)
        let backdrop = CIImage(color: background).cropped(to: bounds)
        guard let photo else { return backdrop }

        let shown = state.crop.pixels(in: photo.size).size
        var frame = viewport.frame(photo: shown, canvas: canvas, margin: margin), turn = 0.0
        if let whole {
            // In points with y down. Canvas pixels have y up.
            let k = margin / Viewport.marginPoints
            frame = CGRect(x: whole.frame.minX * k, y: canvas.height - whole.frame.maxY * k, width: whole.frame.width * k, height: whole.frame.height * k)
            turn = whole.turn * .pi / 180
        }
        let scale = frame.width / shown.width
        let cacheBefore = isDragging ? selected : nil, isDragging = isDragging || isQuick
        let size = renderSize(photo, state, scale, selected: cacheBefore, isDragging: isDragging)
        func place(_ image: CIImage) -> CIImage {
            let sampled = scale >= 2 ? image.samplingNearest() : image
            var placed = CGAffineTransform(translationX: frame.minX, y: frame.minY).scaledBy(x: frame.width / image.extent.width, y: frame.height / image.extent.height)
            if turn != 0 { placed = placed.concatenating(.init(translationX: -frame.midX, y: -frame.midY)).concatenating(.init(rotationAngle: turn)).concatenating(.init(translationX: frame.midX, y: frame.midY)) }
            return sampled.transformed(by: placed)
        }
        if showsDepth, let depth = photo.depth.view { return place(Cut(state.crop, photo: photo.size, extent: depth.extent)(depth)).composited(over: backdrop).cropped(to: bounds) }
        // Enlarged, the smaller one still looks better than a quick picture.
        let kept = (needsFull(photo, scale) ? photo.keptFinished(state, headroom: headroom) : nil) ?? (isQuick ? photo.keptFinished(state, headroom: headroom, isFull: false) : nil)
        var image = place(kept ?? Renderer.shared.finished(photo, state, size: size, headroom: headroom, cacheBefore: cacheBefore, isDragging: isDragging))
        if let stripes {
            let graded = place(Renderer.shared.graded(photo, state, size: size, cacheBefore: cacheBefore, isDragging: isDragging))
            image = Kernels.hdrStripes(graded, stripeColor, Float(stripes)).composited(over: image)
        }
        // Show Clipping: judged on the SDR picture, as a file would hold it.
        if clipping {
            // An SDR photo's picture is the same at any headroom.
            let sdr = headroom == 1 || state.dynamicRange != .hdr ? image : place(Renderer.shared.finished(photo, state, size: size, headroom: 1, cacheBefore: cacheBefore, isDragging: isDragging))
            image = Kernels.clipping(sdr, clippedHigh, clippedLow).composited(over: image)
        }
        // At the size being drawn, because a full-size mask is slow to make.
        let area = CGRect(origin: .zero, size: size == .full ? photo.size : photo.proxy(for: state).image.extent.size)
        if maskOpacity > 0, let edit = state.localEdits.first(where: { $0.id == selected }), let mask = photo.mask(edit.mask, in: area, isLive: isDragging) {
            image = Kernels.maskOverlay(place(Cut(state.crop, photo: photo.size, extent: area)(mask)), overlayColor(.systemRed, opacity: 0.5 * maskOpacity)).composited(over: image)
        }
        return image.composited(over: backdrop).cropped(to: bounds)
    }

    /// Before & After: `before` left of `x`, in canvas pixels, and `after` right of it.
    static func splitting(_ after: CIImage, _ before: CIImage, at x: CGFloat) -> CIImage {
        let left = CGRect(x: after.extent.minX, y: after.extent.minY, width: max(x.rounded() - after.extent.minX, 0), height: after.extent.height)
        return before.cropped(to: left).composited(over: after)
    }

    /// The largest size that keeps a drag smooth. Everything is redrawn in full when the drag ends.
    static func renderSize(_ photo: Photo, _ state: EditDocumentState, _ scale: CGFloat, selected: UUID?, isDragging: Bool) -> Photo.RenderSize {
        let needsFull = needsFull(photo, scale)
        guard isDragging else { return needsFull ? .full : .preview }
        // Clarity, sharpening and dehaze take about 3.5 ms each at preview size, and everything else very little.
        func slow(_ a: LayerAdjustment) -> Int { (a.clarity != 0 ? 1 : 0) + (a.sharpening != 0 ? 1 : 0) + (a.noiseReduction != 0 ? 1 : 0) + (a.dehaze != 0 ? 1 : 0) }
        func slow(_ edits: some Sequence<LocalEdit>) -> Int { edits.reduce(0) { $0 + ($1.isEnabled && $1.opacity > 0 ? slow($1.adjustments) : 0) } }
        let blur = state.lensBlur.isActive ? 2 : 0
        let all = slow(state.globalAdjustments) + slow(state.localEdits) + blur
        // Some RAW sliders also decode the file again, which is too slow at full size.
        if needsFull, all <= 2, photo.hasFull(for: state) { return .full }
        // What is below the edit being dragged is kept in memory.
        let index = state.localEdits.firstIndex { $0.id == selected }
        return selected == LensBlur.step ? .preview : index.map { slow(state.localEdits[$0...]) + blur } ?? all > 3 ? .draft : .preview
    }

    /// Cheap edits at Fit: nothing would look better in the final picture.
    private static func isFinalWhenQuick(_ photo: Photo, _ state: EditDocumentState) -> Bool {
        !state.lensBlur.isActive && renderSize(photo, state, 0, selected: nil, isDragging: true) == .preview
    }

    /// Past the preview image's own resolution, the full-size photo is needed.
    /// `scale` is screen pixels per photo pixel.
    private static func needsFull(_ photo: Photo, _ scale: CGFloat) -> Bool {
        let long = max(photo.size.width, photo.size.height)
        return long * scale > Photo.proxyLongEdge + 0.5 && long > Photo.proxyLongEdge
    }

    private static let stripeColor = overlayColor(.systemYellow, opacity: 1)
    private static let clippedHigh = overlayColor(.systemRed, opacity: 1), clippedLow = overlayColor(.systemBlue, opacity: 1)

    /// Premultiplied, as Core Image expects.
    private static func overlayColor(_ color: NSColor, opacity: CGFloat) -> CIVector {
        let c = color.usingColorSpace(NSColorSpace(cgColorSpace: Renderer.workingSpace)!)!
        return CIVector(x: c.redComponent * opacity, y: c.greenComponent * opacity, z: c.blueComponent * opacity, w: opacity)
    }

    // MARK: Zoom and pan

    /// The size of what is visible, after cropping.
    private var shown: CGSize { photo.map { state.crop.pixels(in: $0.size).size } ?? .zero }
    /// The Crop tab always fits.
    private var canZoom: Bool { photo != nil && !isWhole }

    override var acceptsFirstResponder: Bool { true }

    private func anchor(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x * backing, y: p.y * backing)
    }

    override func magnify(with event: NSEvent) {
        guard canZoom else { return }
        zoomAnimation?.cancel()
        let current = viewport.scale(photo: shown, canvas: drawableSize, margin: margin)
        viewport.zoom(to: current * (1 + event.magnification), anchor: anchor(event), photo: shown, canvas: drawableSize, margin: margin)
    }

    override func scrollWheel(with event: NSEvent) {
        guard canZoom else { return }
        zoomAnimation?.cancel()
        viewport.pan(by: CGSize(width: event.scrollingDeltaX * backing, height: -event.scrollingDeltaY * backing),
                     photo: shown, canvas: drawableSize)
    }

    override func mouseDragged(with event: NSEvent) {
        guard canZoom else { return }
        movePointer(event)
        if editor?.painting != nil {
            map.map { editor?.extendStroke(to: point(event), $0) }
            return
        }
        // A hand is never perfectly still during a click.
        if isClick, editor?.canFocus == true, hypot(event.locationInWindow.x - pressed.x, event.locationInWindow.y - pressed.y) < 3 { return }
        isClick = false
        zoomAnimation?.cancel()
        viewport.pan(by: CGSize(width: event.deltaX * backing, height: -event.deltaY * backing), photo: shown, canvas: drawableSize)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        movePointer(event)
        (isClick, pressed) = (true, event.locationInWindow)
        guard let editor, editor.canPaint, !isPanning, let map else { return }
        // Every position the mouse reports, so fast curves stay round.
        NSEvent.isMouseCoalescingEnabled = false
        editor.beginStroke(at: point(event), erases: event.modifierFlags.contains(.option), map)
    }

    private func finishStroke() {
        guard editor?.painting != nil else { return }
        NSEvent.isMouseCoalescingEnabled = true
        editor?.endStroke()
    }

    override func mouseUp(with event: NSEvent) {
        if editor?.painting != nil { finishStroke(); return }
        if isClick, event.clickCount == 1, let map, editor?.canFocus == true { editor?.setFocus(map.source(point(event))) }
        if event.clickCount == 2, editor?.isBrushSelected != true {
            if editor?.canFocus == true { editor?.takeBack(Editor.focusStep) } // the first click moved it
            toggleFit(at: anchor(event))
        }
    }

    func toggleFit(at point: CGPoint? = nil) {
        viewport.zoom == nil ? animateZoom(to: 1, at: point) : zoomToFit()
    }

    func zoomToFit() { animateZoom(to: 0) }

    func zoom(by factor: CGFloat) {
        guard canZoom else { return }
        animateZoom(to: viewport.scale(photo: shown, canvas: drawableSize, margin: margin) * factor)
    }

    /// Eases over 0.2 seconds. Anything below the fit size ends at Fit.
    func animateZoom(to target: CGFloat, at point: CGPoint? = nil) {
        guard canZoom else { return }
        zoomAnimation?.cancel()
        let canvas = drawableSize, margin = margin, start = viewport
        var end = start
        end.zoom(to: target, anchor: point ?? CGPoint(x: canvas.width / 2, y: canvas.height / 2), photo: shown, canvas: canvas, margin: margin)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { viewport = end; return }
        let from = start.scale(photo: shown, canvas: canvas, margin: margin), to = end.scale(photo: shown, canvas: canvas, margin: margin)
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

    // MARK: Brush

    private var map: CanvasMap? { editor?.map(view: bounds.size, backing: backing) }

    /// In points with y down, as `CanvasMap` expects.
    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    private func movePointer(_ event: NSEvent) {
        ring.center = convert(event.locationInWindow, from: nil)
        updateBrush()
    }

    /// Shows the ring, and picks the pointer to go with it.
    func updateBrush() {
        guard let editor else { return }
        let brush = editor.brush, shows = editor.canPaint && !isPanning
        let erases = editor.painting.map { $0.stroke.mode == .erase } ?? (brush.erases || NSEvent.modifierFlags.contains(.option))
        ring.brush = (brush.size, brush.hardness, erases)
        ring.isHidden = !shows || !(isHovering || editor.painting != nil)
        let new = isPanning ? NSCursor.openHand : !shows ? nil : brush.size < BrushRing.smallest ? .crosshair : Self.noCursor
        if new !== pointer {
            pointer = new
            window?.invalidateCursorRects(for: self)
        }
    }

    private var pointer: NSCursor?
    private static let noCursor = NSCursor(image: NSImage(size: CGSize(width: 16, height: 16), flipped: false) { _ in true }, hotSpot: .zero)

    override func resetCursorRects() {
        // Not under the toolbar, where the normal pointer belongs.
        if let pointer { addCursorRect(safeAreaRect, cursor: pointer) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true; movePointer(event) }
    override func mouseMoved(with event: NSEvent) { isHovering = true; movePointer(event) }
    override func mouseExited(with event: NSEvent) { isHovering = false; updateBrush() }

    func endFade() {
        fadeAnimation?.cancel()
        fade = 0
    }

    private func fadeMask() {
        fadeAnimation?.cancel()
        guard !showsMask, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let began = ContinuousClock.now
        fade = 1
        fadeAnimation = Task { [weak self] in
            while !Task.isCancelled, let self, fade > 0 {
                fade = max(0, 1 - (ContinuousClock.now - began) / .seconds(0.6))
                needsDisplay = true // the last one draws in full quality
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}
