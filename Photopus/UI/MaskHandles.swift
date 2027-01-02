import SwiftUI

/// What dragging a gradient's handles does. Kept apart from the drawing so it can be tested.
extension Mask {
    enum Handle: Hashable { case center, rotation, softStart, softEnd, right, left, top, bottom }

    /// The handle's position in the view.
    func position(_ handle: Handle, _ map: CanvasMap) -> CGPoint? {
        switch self {
        case .linearGradient(let start, let end, let feather):
            let a = map.view(start), b = map.view(end), mid = (a + b) * 0.5, axis = (b - a).unit
            let soft = hypot(b.x - a.x, b.y - a.y) * max(feather, 0.0001) / 2
            switch handle {
            case .center: return mid
            case .rotation: return mid + CGPoint(x: -axis.y, y: axis.x) * 80
            case .softStart: return mid - axis * soft
            case .softEnd: return mid + axis * soft
            default: return nil
            }
        case .radialGradient(let center, let radii, let rotation, _, _):
            let c = map.view(center), angle = (rotation + map.turn) * .pi / 180
            // The view's y points down, so anticlockwise is negative.
            let x = CGPoint(x: cos(angle), y: -sin(angle)), y = CGPoint(x: -sin(angle), y: -cos(angle))
            switch handle {
            case .center: return c
            case .right: return c + x * (radii.width * map.longEdge)
            case .left: return c - x * (radii.width * map.longEdge)
            case .top: return c + y * (radii.height * map.longEdge)
            case .bottom: return c - y * (radii.height * map.longEdge)
            case .rotation: return c + x * (radii.width * map.longEdge + 28)
            default: return nil
            }
        default: return nil
        }
    }

    var handles: [Handle] {
        switch self {
        case .linearGradient: [.center, .rotation, .softStart, .softEnd]
        case .radialGradient: [.center, .rotation, .right, .left, .top, .bottom]
        default: []
        }
    }

    mutating func drag(_ handle: Handle, to p: CGPoint, _ map: CanvasMap) {
        switch self {
        case .linearGradient(let start, let end, let feather):
            var a = map.view(start), b = map.view(end)
            let mid = (a + b) * 0.5, half = (b - a) * 0.5
            switch handle {
            case .center: (a, b) = (p - half, p + half)
            case .rotation:
                // The handle sits a quarter turn from the gradient's direction.
                let d = (p - mid).unit, axis = CGPoint(x: d.y, y: -d.x) * hypot(half.x, half.y)
                (a, b) = (mid - axis, mid + axis)
            case .softStart, .softEnd:
                let along = abs((p - mid).dot(half.unit)) / max(feather, 0.05)
                let axis = half.unit * max(along, 4)
                (a, b) = (mid - axis, mid + axis)
            default: return
            }
            self = .linearGradient(start: map.source(a), end: map.source(b), feather: feather)
        case .radialGradient(var center, var radii, var rotation, let feather, let inverted):
            let c = map.view(center), d = p - c, angle = (rotation + map.turn) * .pi / 180
            let x = CGPoint(x: cos(angle), y: -sin(angle)), y = CGPoint(x: -sin(angle), y: -cos(angle))
            switch handle {
            case .center: center = map.source(p)
            case .right, .left: radii.width = max(abs(d.dot(x)), 8) / map.longEdge
            case .top, .bottom: radii.height = max(abs(d.dot(y)), 8) / map.longEdge
            case .rotation: rotation = atan2(-d.y, d.x) * 180 / .pi - map.turn
            default: return
            }
            self = .radialGradient(center: center, radii: radii, rotation: rotation, feather: feather, inverted: inverted)
        default: return
        }
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    func dot(_ b: CGPoint) -> CGFloat { x * b.x + y * b.y }
    var unit: CGPoint {
        let length = hypot(x, y)
        return length > 0 ? self * (1 / length) : CGPoint(x: 1, y: 0)
    }
}

/// Lines and points for the selected gradient, drawn over the photo. Content, so never glass.
struct MaskHandles: View {
    let editor: Editor
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geometry in
            if let map = editor.map(view: geometry.size, backing: displayScale), !(editor.showsOriginal || editor.previewedStep != nil) || editor.showsWholePhoto {
                Group {
                    if editor.showsWholePhoto {
                        CropFrame(editor: editor, map: map)
                    } else if editor.tab == .effects {
                        let blur = editor.state.lensBlur
                        if editor.showsVignettePoint {
                            VignettePoint(editor: editor, map: map)
                        } else if blur.enabled, blur.mode != .auto {
                            shape(\.blurShape, inner: 1 - blur.falloff / 100, map)
                        } else if editor.canFocus {
                            FocusFrame(editor: editor, map: map)
                        }
                    } else if editor.tab == .adjust, let id = editor.selectedID, editor.selectedMask?.handles.isEmpty == false {
                        shape(\.[edit: id].mask, inner: nil, map)
                    }
                }
                .disabled(!editor.canEdit)
            }
        }
        .coordinateSpace(.named("canvas"))
        .clipped()
    }

    @ViewBuilder private func shape(_ path: WritableKeyPath<EditDocumentState, Mask>, inner: Double?, _ map: CanvasMap) -> some View {
        let mask = editor.state[keyPath: path]
        if !mask.handles.isEmpty {
            ZStack {
                HandleLines(mask: mask, map: map, inner: inner)
                ForEach(mask.handles, id: \.self) { handle in
                    if let position = mask.position(handle, map) {
                        HandlePoint(editor: editor, path: path, isBlur: inner != nil, handle: handle, position: position, map: map)
                    }
                }
            }
        }
    }
}

private struct HandleLines: View {
    let mask: Mask
    let map: CanvasMap
    /// Lens blur's sharp part, 0...1 of the shape. Its falloff is a slider, not part of the shape.
    let inner: Double?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            outline(solid).stroke(.white, lineWidth: width)
            outline(dashed).stroke(.white, style: StrokeStyle(lineWidth: width, dash: [6, 5]))
        }
        .shadow(color: .black.opacity(0.6), radius: 1.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var width: CGFloat { contrast == .increased ? 2.5 : 1.5 }

    private func outline(_ draw: @escaping (inout Path) -> Void) -> Path { Path { draw(&$0) } }

    private func solid(_ path: inout Path) {
        guard let c = mask.position(.center, map) else { return }
        switch mask {
        case .linearGradient:
            // Lens blur is a band, sharp on both sides of the middle.
            if let inner { [Mask.Handle.softStart, .softEnd].compactMap { mask.position($0, map) }.forEach { line(&path, through: c + ($0 - c) * inner) } } else { line(&path, through: c) }
        case .radialGradient(_, let radii, _, _, _): ellipse(&path, c, radii, 1)
        default: break
        }
    }

    private func dashed(_ path: inout Path) {
        switch mask {
        case .linearGradient: [.softStart, .softEnd].compactMap { mask.position($0, map) }.forEach { line(&path, through: $0) }
        case .radialGradient(_, let radii, _, let feather, _):
            let scale = inner ?? 1 - feather
            if let c = mask.position(.center, map), scale > 0.01 { ellipse(&path, c, radii, scale) }
        default: break
        }
    }

    /// Across the whole canvas, at right angles to the gradient.
    private func line(_ path: inout Path, through p: CGPoint) {
        guard let c = mask.position(.center, map), let r = mask.position(.rotation, map) else { return }
        let d = (r - c).unit * 10_000
        path.move(to: p - d)
        path.addLine(to: p + d)
    }

    private func ellipse(_ path: inout Path, _ c: CGPoint, _ radii: CGSize, _ scale: CGFloat) {
        guard case .radialGradient(_, _, let rotation, _, _) = mask else { return }
        let w = radii.width * map.longEdge * scale, h = radii.height * map.longEdge * scale
        path.addEllipse(in: CGRect(x: -w, y: -h, width: 2 * w, height: 2 * h),
                        transform: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -(rotation + map.turn) * .pi / 180))
    }
}

/// Something on the canvas that can be dragged, and moved with the arrow keys and VoiceOver.
struct CanvasHandle<Content: View>: View {
    let label: String
    var size = CGSize(width: 24, height: 24)
    let position: CGPoint
    /// False where the outline would be in the way after a drag. The keyboard can still reach it.
    var focusesOnDrag = true
    let drag: (DragGesture.Value) -> Void
    /// In points with y down. A finished change.
    let nudge: (CGFloat, CGFloat) -> Void
    let end: () -> Void
    @ViewBuilder let content: (_ isActive: Bool) -> Content
    @FocusState private var isFocused: Bool
    @State private var isDragging = false

    var body: some View {
        content(isFocused || isDragging)
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let k: CGFloat = press.modifiers.contains(.shift) ? 10 : 1
                switch press.key {
                case .leftArrow: nudge(-k, 0)
                case .rightArrow: nudge(k, 0)
                case .upArrow: nudge(0, -k)
                default: nudge(0, k)
                }
                return .handled
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas")).onChanged { value in
                isDragging = true
                if focusesOnDrag { isFocused = true }
                // A plain click must not move anything.
                if value.translation != .zero { drag(value) }
            }.onEnded { _ in
                isDragging = false
                end()
            })
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAction(named: "Move Left") { nudge(-10, 0) }
            .accessibilityAction(named: "Move Right") { nudge(10, 0) }
            .accessibilityAction(named: "Move Up") { nudge(0, -10) }
            .accessibilityAction(named: "Move Down") { nudge(0, 10) }
            .position(position)
    }
}

/// The round point on gradients and the vignette.
struct HandleDot: View {
    let isActive: Bool
    var symbol: String?

    var body: some View {
        Circle()
            .fill(.white)
            .overlay { if isActive { Circle().fill(Color.accentColor).padding(3) } }
            .overlay { if let symbol { Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(.black) } }
            .frame(width: 12, height: 12)
            .shadow(color: .black.opacity(0.6), radius: 1.5)
    }
}

private struct HandlePoint: View {
    let editor: Editor
    let path: WritableKeyPath<EditDocumentState, Mask>
    let isBlur: Bool
    let handle: Mask.Handle
    let position: CGPoint
    let map: CanvasMap

    var body: some View {
        CanvasHandle(label: label, position: position, drag: { move(to: $0.location) }, nudge: nudge, end: { editor.commit(name) }) {
            HandleDot(isActive: $0, symbol: handle == .rotation ? "arrow.clockwise" : nil)
        }
    }

    private func move(to p: CGPoint) {
        if !isBlur { editor.showMaskWhileDragging() }
        editor.update { $0[keyPath: path].drag(handle, to: p, map) }
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        move(to: position + CGPoint(x: dx, y: dy))
        editor.commit(name)
    }

    private var name: String {
        switch handle {
        case .center: isBlur ? "Move Focus" : "Move Gradient"
        case .rotation: isBlur ? "Rotate Focus" : "Rotate Gradient"
        default: isBlur ? "Resize Focus" : "Resize Gradient"
        }
    }

    private var label: String {
        let kind = isBlur ? "Focus" : "Gradient"
        return switch handle {
        case .center: "\(kind) Centre"
        case .rotation: "\(kind) Rotation"
        case .softStart: "\(kind) Start"
        case .softEnd: "\(kind) End"
        case .right: "Right Edge"
        case .left: "Left Edge"
        case .top: "Top Edge"
        case .bottom: "Bottom Edge"
        }
    }
}

private struct VignettePoint: View {
    let editor: Editor
    let map: CanvasMap

    var body: some View {
        let position = editor.vignetteCenter(map)
        CanvasHandle(label: "Vignette Centre", position: position, drag: { editor.moveVignette(to: $0.location, map) },
                     nudge: { editor.moveVignette(to: position + CGPoint(x: $0, y: $1), map); end() }, end: end) { HandleDot(isActive: $0) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { editor.resetAfterDoubleClick("Move Vignette") { $0.vignette.centerOffset = .zero } })
    }

    private func end() { editor.commit("Move Vignette") }
}
