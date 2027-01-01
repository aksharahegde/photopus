import AppKit

extension EditDocumentState {
    /// The Radial or Linear shape, for the handles.
    var blurShape: Mask {
        get { lensBlur.manualGeometry ?? LensBlur.shape(lensBlur.mode, at: lensBlur.focusPoint) }
        set { lensBlur.manualGeometry = newValue }
    }
}

extension LensBlur {
    static func shape(_ mode: Mode, at p: CGPoint) -> Mask {
        mode == .linear ? .linearGradient(start: CGPoint(x: p.x, y: p.y + 0.2), end: CGPoint(x: p.x, y: p.y - 0.2), feather: 1)
            : .radialGradient(center: p, radii: CGSize(width: 0.2, height: 0.2), rotation: 0, feather: 1, inverted: false)
    }
}

extension Editor {
    /// Settings survive turning it off. The first time starts at a middle strength, focused on the subject.
    func turnBlur(on: Bool) {
        let focus = photo?.subject.focus
        change(on ? "Turn On Lens Blur" : "Turn Off Lens Blur") {
            $0.lensBlur.enabled = on
            if on, $0.lensBlur.intensity == 0 {
                $0.lensBlur.intensity = 50
                if let focus, $0.lensBlur.focusPoint == LensBlur().focusPoint { $0.lensBlur.focusPoint = focus }
            }
        }
        if on, state.lensBlur.mode == .auto { showFocusHint() }
    }

    func setBlurMode(_ mode: LensBlur.Mode) {
        guard mode != state.lensBlur.mode else { return }
        change("Focus") {
            // A new shape starts where the last one was.
            let blur = $0.lensBlur
            let middle: CGPoint = switch blur.manualGeometry {
            case .radialGradient(let center, _, _, _, _)?: center
            case .linearGradient(let start, let end, _)?: (start + end) * 0.5
            default: blur.focusPoint
            }
            $0.lensBlur.mode = mode
            $0.lensBlur.manualGeometry = mode == .auto ? nil : LensBlur.shape(mode, at: middle)
        }
        if mode == .auto { showFocusHint() }
    }

    /// A click on the photo picks what is sharp.
    var canFocus: Bool { canEdit && !showsOriginal && tab == .effects && state.lensBlur.enabled && state.lensBlur.mode == .auto && depth == .found }

    func setFocus(_ p: CGPoint) {
        guard canFocus, (0...1).contains(p.x), (0...1).contains(p.y) else { return }
        change(Self.focusStep) { $0.lensBlur.focusPoint = p }
        focusPulse += 1
        showsFocusHint = false
    }

    static let focusStep = "Move Focus"

    /// Depth is only worked out when it may be needed: when Effects opens, or a photo already uses it.
    func findDepth() {
        guard depth == .unknown, let photo, tab == .effects || state.lensBlur.enabled && state.lensBlur.mode == .auto || state.addsHaze else { return }
        depth = .finding
        Task { depth = await photo.depth.find(in: photo) ? .found : .missing }
    }

    private func showFocusHint() {
        hintTask?.cancel()
        (showsFocusHint, showsNothingToDo) = (true, false)
        hintTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showsFocusHint = false }
        }
    }
}
