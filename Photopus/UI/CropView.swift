import SwiftUI

/// The crop frame over the whole photo. Drag its sides and corners to resize, inside to move, outside to turn.
struct CropFrame: View {
    let editor: Editor
    let map: CanvasMap
    /// The crop when the drag began, and where the frame was then.
    @State private var start: (crop: Crop, frame: CGRect)?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let frame = Self.frame(editor.state.crop, map), isReady = editor.tab == .crop && editor.cropProgress == 1
        ZStack {
            Canvas { context, size in draw(context, size, frame) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .opacity(editor.cropProgress)
            if isReady {
                Color.clear.contentShape(Rectangle()).gesture(turn(frame))
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: frame.width, height: frame.height)
                    .pointerStyle(.grabIdle)
                    .gesture(resize(.move))
                    .position(x: frame.midX, y: frame.midY)
                ForEach(Crop.Handle.all, id: \.self) { handle in
                    let isCorner = handle.x != 0 && handle.y != 0
                    CanvasHandle(label: Self.label(handle), size: CGSize(width: isCorner || handle.y == 0 ? 24 : max(frame.width - 24, 8), height: isCorner || handle.x == 0 ? 24 : max(frame.height - 24, 8)),
                                 position: CGPoint(x: frame.midX + CGFloat(handle.x) * frame.width / 2, y: frame.midY - CGFloat(handle.y) * frame.height / 2),
                                 focusesOnDrag: false, drag: { drag(handle, $0.translation) }, nudge: { dx, dy in drag(handle, CGSize(width: dx, height: dy)); end() }, end: end) { isActive in
                        // Always something, because SwiftUI leaves out an empty view, and its gesture with it.
                        RoundedRectangle(cornerRadius: 3).strokeBorder(isActive && !isDragging ? Color.accentColor : .clear, lineWidth: 2)
                    }
                    .pointerStyle(.frameResize(position: Self.pointer(handle)))
                }
            }
        }
    }

    private var isDragging: Bool { start != nil }

    /// The crop in the view, in points with y down.
    static func frame(_ crop: Crop, _ map: CanvasMap) -> CGRect {
        let r = crop.normalizedRect, f = map.frame
        return CGRect(x: f.minX + r.minX * f.width, y: f.minY + (1 - r.maxY) * f.height, width: r.width * f.width, height: r.height * f.height)
    }

    // MARK: Dragging

    private func drag(_ handle: Crop.Handle, _ offset: CGSize) {
        if start == nil { start = (editor.state.crop, .zero) }
        guard let start else { return }
        editor.dragCrop(handle, from: start.crop, by: CGSize(width: offset.width / map.frame.width * map.photo.width, height: -offset.height / map.frame.height * map.photo.height),
                        keepsShape: NSEvent.modifierFlags.contains(.shift))
    }

    private func end() {
        start = nil
        editor.commit("Crop")
    }

    private func resize(_ handle: Crop.Handle) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { drag(handle, $0.translation) }.onEnded { _ in end() }
    }

    private func turn(_ frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { drag in
            if start == nil { start = (editor.state.crop, frame) }
            guard let start else { return }
            editor.turnCrop(to: start.crop.rotationDegrees + Self.angle(from: drag.startLocation, to: drag.location, around: CGPoint(x: start.frame.midX, y: start.frame.midY)))
        }.onEnded { _ in
            start = nil
            editor.commit("Straighten")
        }
    }

    /// In degrees anticlockwise, although y points down here.
    static func angle(from a: CGPoint, to b: CGPoint, around c: CGPoint) -> Double {
        let d = (atan2(a.y - c.y, a.x - c.x) - atan2(b.y - c.y, b.x - c.x)) * 180 / .pi
        return d > 180 ? d - 360 : d < -180 ? d + 360 : d
    }

    // MARK: Drawing

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ frame: CGRect) {
        var outside = Path(CGRect(origin: .zero, size: size))
        outside.addRect(frame)
        context.fill(outside, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
        if editor.isDragging {
            let n = editor.isTurning ? 9 : 3
            var grid = Path()
            for i in 1..<n {
                let t = CGFloat(i) / CGFloat(n), x = frame.minX + frame.width * t, y = frame.minY + frame.height * t
                grid.move(to: CGPoint(x: x, y: frame.minY)); grid.addLine(to: CGPoint(x: x, y: frame.maxY))
                grid.move(to: CGPoint(x: frame.minX, y: y)); grid.addLine(to: CGPoint(x: frame.maxX, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(contrast == .increased ? 0.9 : 0.5)), lineWidth: contrast == .increased ? 1 : 0.5)
        }
        context.stroke(Path(frame), with: .color(.white), lineWidth: contrast == .increased ? 2 : 1)
        // Brackets just outside the frame, so they never cover the picture.
        var brackets = Path()
        let r = frame.insetBy(dx: -1.5, dy: -1.5), length = min(18, frame.width / 3, frame.height / 3)
        for (x, sx) in [(r.minX, 1.0), (r.maxX, -1)] {
            for (y, sy) in [(r.minY, 1.0), (r.maxY, -1)] {
                brackets.move(to: CGPoint(x: x, y: y + sy * length))
                brackets.addLine(to: CGPoint(x: x, y: y))
                brackets.addLine(to: CGPoint(x: x + sx * length, y: y))
            }
        }
        context.stroke(brackets, with: .color(.white), lineWidth: 3)
    }

    private static func label(_ handle: Crop.Handle) -> String {
        let y = handle.y > 0 ? "Top" : handle.y < 0 ? "Bottom" : "", x = handle.x < 0 ? "Left" : handle.x > 0 ? "Right" : ""
        return x.isEmpty || y.isEmpty ? "Crop \(x)\(y) Edge" : "Crop \(y) \(x) Corner"
    }

    private static func pointer(_ handle: Crop.Handle) -> FrameResizePosition {
        switch (handle.x, handle.y) {
        case (-1, 1): .topLeading
        case (0, 1): .top
        case (1, 1): .topTrailing
        case (1, 0): .trailing
        case (1, -1): .bottomTrailing
        case (0, -1): .bottom
        case (-1, -1): .bottomLeading
        default: .leading
        }
    }
}

/// Cancel and Done over the photo in the Crop tab. Return and Esc do the same, through the canvas. See docs/phases/phase-34.md.
struct CropBar: View {
    let editor: Editor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 8) {
            Button("Cancel") { editor.cancelCrop() }
                .help("Put the crop back as it was (Esc)")
            Button("Done") { editor.finishCrop() }
                .buttonStyle(.borderedProminent)
                .help("Keep the crop (Return)")
        }
        .controlSize(.large)
        .padding(6)
        .glassEffect(.regular, in: .capsule)
        .overlay { if contrast == .increased { Capsule().strokeBorder(.primary, lineWidth: 1) } }
        .padding(.bottom, 12)
        .opacity(editor.cropProgress)
        .allowsHitTesting(editor.cropProgress == 1)
        .disabled(!editor.canEdit)
    }
}

struct CropInspector: View {
    let editor: Editor

    private static let rows: [(String, String?)] = [("Freeform", nil), ("Original", "original"), ("Square", "1:1"), ("4:5", "4:5"), ("3:2", "3:2"), ("4:3", "4:3"), ("16:9", "16:9"), ("9:16", "9:16")]

    var body: some View {
        Form {
            Section("Straighten") {
                AdjustmentSlider(name: "Angle", value: \.crop.rotationDegrees, range: -45...45, decimals: 1, unit: "degrees", symbol: "°", write: { $0.crop = editor.turnedCrop(to: $1) }, step: "Straighten", editor: editor)
            }
            Section("Aspect") {
                Picker(selection: .init(get: { editor.visibleSize.height > editor.visibleSize.width }, set: { new in
                    if new != (editor.visibleSize.height > editor.visibleSize.width) { editor.setAspect(Crop.flipped(editor.state.crop.aspectRatioPreset)) }
                })) {
                    Image(systemName: "rectangle").accessibilityLabel("Landscape").tag(false)
                    Image(systemName: "rectangle.portrait").accessibilityLabel("Portrait").tag(true)
                } label: { Text("Orientation") }
                .pickerStyle(.segmented)
                .disabled(!editor.canFlipAspect)
                ForEach(Self.rows, id: \.0) { name, preset in
                    let isOn = editor.isAspect(preset)
                    Button { editor.chooseAspect(preset) } label: {
                        HStack {
                            Text(name)
                            Spacer()
                            if isOn { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor).accessibilityHidden(true) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .font(.callout)
            Section {
                Button { editor.autoCrop() } label: {
                    // The label keeps its width while the spinner shows.
                    Label("Auto", systemImage: "wand.and.stars").opacity(editor.isFindingAuto ? 0 : 1)
                        .overlay { if editor.isFindingAuto { ProgressView().controlSize(.mini) } }
                        .frame(maxWidth: .infinity)
                }
                .help("Straighten and crop the photo automatically")
                .accessibilityLabel("Auto Crop")
                .accessibilityValue(editor.isFindingAuto ? "Working" : "")
                .disabled(!editor.canAutoCrop)
                Button { editor.resetCrop() } label: { Text("Reset Crop").frame(maxWidth: .infinity) }
                    .disabled(editor.state.crop == Crop())
            }
        }
        .formStyle(.grouped)
        .controlSize(.small)
        .disabled(!editor.canEdit)
    }
}
