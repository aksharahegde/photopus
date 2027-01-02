import AppKit

extension Editor {
    /// The size after cropping, in pixels.
    var visibleSize: CGSize { photo.map { outline.crop.pixels(in: $0.size).size } ?? .zero }

    /// Screen pixels per photo pixel, as the canvas draws it outside the Crop tab.
    var zoomScale: CGFloat {
        viewport.scale(photo: visibleSize, canvas: canvasSize, margin: Viewport.marginPoints * canvasBacking)
    }

    /// Points kept free at the bottom of the Crop tab for its Cancel and Done bar.
    static let cropBarRoom: CGFloat = 56

    /// The Crop tab's picture is on screen, or still easing in or out. It shows the whole photo.
    var showsWholePhoto: Bool { cropProgress > 0 }

    /// Where things are on screen. In the Crop tab, `crop.normalizedRect` is the whole photo.
    func map(view: CGSize, backing: CGFloat) -> CanvasMap? {
        guard let photo, view.width > 0 else { return nil }
        let crop = outline.crop, normal = CanvasMap(photo: photo.size, viewport: viewport, view: view, backing: backing, crop: crop)
        guard showsWholePhoto else { return normal }
        // From where the photo is now to the whole turned photo.
        let r = crop.normalizedRect, a = crop.rotationDegrees * .pi / 180, from = normal.frame, size = CGSize(width: from.width / r.width, height: from.height / r.height)
        let start = CGRect(x: from.minX - r.minX * size.width, y: from.minY - (1 - r.maxY) * size.height, width: size.width, height: size.height)
        let bounds = CGSize(width: photo.size.width * cos(a) + photo.size.height * abs(sin(a)), height: photo.size.width * abs(sin(a)) + photo.size.height * cos(a))
        // Above Cancel and Done, so the bar never covers the bottom handles.
        let room = CGSize(width: view.width, height: max(view.height - Self.cropBarRoom, 1))
        let scale = Viewport.fitScale(photo: bounds, canvas: room, margin: Viewport.marginPoints), w = photo.size.width * scale, h = photo.size.height * scale
        let end = CGRect(x: (view.width - w) / 2, y: (room.height - h) / 2, width: w, height: h), t = cropProgress
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return CanvasMap(photo: photo.size, frame: CGRect(x: mix(start.minX, end.minX), y: mix(start.minY, end.minY), width: mix(start.width, end.width), height: mix(start.height, end.height)),
                         crop: Crop(rotationDegrees: crop.rotationDegrees))
    }

    // MARK: The tab

    func tabChanged(from old: Tab) {
        guard old != tab else { return }
        if tab == .crop {
            (cropWhenOpened, tabBeforeCrop) = (state.crop, old)
            animateCrop(to: 1)
        } else if old == .crop {
            commit("Crop") // a drag may still be going on
            if state.crop != cropWhenOpened { viewport = Viewport() }
            animateCrop(to: 0)
        }
    }

    private func animateCrop(to end: Double) {
        cropAnimation?.cancel()
        guard canvas?.window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { cropProgress = end; return }
        let start = cropProgress, began = ContinuousClock.now
        cropAnimation = Task { [weak self] in
            while !Task.isCancelled {
                let t = min((ContinuousClock.now - began) / .seconds(0.25), 1), k = t * t * (3 - 2 * t)
                self?.cropProgress = t < 1 ? start + (end - start) * k : end
                guard t < 1 else { return }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    func finishCrop() { if tab == .crop { tab = tabBeforeCrop } }

    /// Back to how it was when the tab was opened. This can be undone too.
    func cancelCrop() {
        guard tab == .crop else { return }
        change("Cancel Crop") { $0.crop = cropWhenOpened }
        finishCrop()
    }

    // MARK: Changing

    /// The crop you last placed by hand. Angles and ratios are worked out from it, so trying several of them,
    /// or turning back to zero, does not make the photo smaller each time.
    private func placedCrop(_ photo: CGSize) -> Crop {
        let now = state.crop
        if let placed = cropPlaced, placed.adapted(to: now.rotationDegrees, now.aspectRatioPreset, in: photo).isSame(as: now) { return placed }
        cropPlaced = now
        return now
    }

    func turnedCrop(to degrees: Double) -> Crop {
        guard let photo else { return state.crop }
        isTurning = true
        return placedCrop(photo.size).adapted(to: min(max(degrees, -45), 45), state.crop.aspectRatioPreset, in: photo.size)
    }

    /// Follow with `commit("Straighten")`.
    func turnCrop(to degrees: Double) { update { $0.crop = turnedCrop(to: degrees) } }

    func setAspect(_ preset: String?) {
        guard let photo, preset != state.crop.aspectRatioPreset else { return }
        var new = state.crop
        if preset == nil { new.aspectRatioPreset = nil } else { new = placedCrop(photo.size).adapted(to: new.rotationDegrees, preset, in: photo.size) }
        change("Aspect Ratio") { $0.crop = new }
    }

    /// From a row in the list. It keeps the orientation, except for Original, and for 16:9 and 9:16, which are each other's.
    func chooseAspect(_ row: String?) {
        guard let row, row != "original", row != "1:1", row != "16:9", row != "9:16" else { return setAspect(row) }
        let size = visibleSize, ratio = Crop.ratio(row, photo?.size ?? size) ?? 1
        setAspect((size.width >= size.height) == (ratio >= 1) ? row : Crop.flipped(row))
    }

    /// Which row has the checkmark.
    func isAspect(_ row: String?) -> Bool {
        let now = state.crop.aspectRatioPreset
        return now == row || row != nil && row != "16:9" && row != "9:16" && now == Crop.flipped(row)
    }

    var canFlipAspect: Bool { state.crop.aspectRatioPreset != nil && state.crop.aspectRatioPreset != "1:1" }

    /// Follow with `commit("Crop")`. `start` is the crop when the drag began.
    func dragCrop(_ handle: Crop.Handle, from start: Crop, by offset: CGSize, keepsShape: Bool = false) {
        guard let photo, canEdit else { return }
        let r = start.rect(in: photo.size), ratio = Crop.ratio(start.aspectRatioPreset, photo.size) ?? (keepsShape ? r.width / r.height : nil)
        isTurning = false
        update { $0.crop = start.dragged(handle, by: offset, ratio: ratio, in: photo.size) }
    }

    func resetCrop() { change("Reset Crop") { $0.crop = Crop() } }
}
