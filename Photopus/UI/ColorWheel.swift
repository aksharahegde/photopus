import SwiftUI

extension ToneGrade {
    /// Where the knob sits, from -1 to 1 on each axis with y pointing down. Red is on the right, and hue runs anticlockwise.
    var knob: CGPoint {
        CGPoint(x: cos(hue * 2 * .pi) * saturation, y: -sin(hue * 2 * .pi) * saturation)
    }

    mutating func move(to p: CGPoint, keepingHue: Bool = false) {
        saturation = min(hypot(p.x, p.y), 1)
        if !keepingHue, saturation > 0 {
            let turn = atan2(-p.y, p.x) / (2 * .pi)
            hue = turn < 0 ? turn + 1 : turn
        }
    }
}

/// One wheel with its name above and its luminance slider below.
struct WheelColumn: View {
    let name: String
    let grade: WritableKeyPath<EditDocumentState, ToneGrade>
    let diameter: CGFloat
    let editor: Editor
    @State private var showsLarge = false

    var body: some View {
        VStack(spacing: 4) {
            Button(name) { showsLarge = true }
                .buttonStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .help("Show a larger wheel")
                .popover(isPresented: $showsLarge, arrowEdge: .leading) { large }
            ColorWheel(name: name, grade: grade, editor: editor).frame(width: diameter, height: diameter)
            LuminanceSlider(name: name, grade: grade, editor: editor).controlSize(.mini).frame(width: diameter)
        }
    }

    private var large: some View {
        VStack(spacing: 10) {
            Text(name).font(.headline)
            ColorWheel(name: name, grade: grade, editor: editor).frame(width: 160, height: 160)
            LuminanceSlider(name: name, grade: grade, editor: editor).controlSize(.small)
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 4) {
                row("Hue", scale: 360, 0...360, \.hue)
                row("Saturation", scale: 100, 0...100, \.saturation)
                row("Luminance", scale: 1, -100...100, \.luminance)
            }
            .font(.callout)
        }
        .padding(14)
        .frame(width: 200)
    }

    private func row(_ label: String, scale: Double, _ range: ClosedRange<Double>, _ part: WritableKeyPath<ToneGrade, Double>) -> some View {
        GridRow {
            Text(label).gridColumnAlignment(.leading)
            NumberField(value: editor.state[keyPath: grade.appending(path: part)] * scale, range: range) { new in
                editor.change("\(name) \(label)") { $0[keyPath: grade.appending(path: part)] = new / scale }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

private struct LuminanceSlider: View {
    let name: String
    let grade: WritableKeyPath<EditDocumentState, ToneGrade>
    let editor: Editor

    var body: some View { LuminanceTrack(name: name, grade: grade, current: editor.state[keyPath: grade].luminance, editor: editor).equatable() }
}

/// Drawn again only when its own value changes.
private struct LuminanceTrack: View, @MainActor Equatable {
    let name: String
    let grade: WritableKeyPath<EditDocumentState, ToneGrade>
    let current: Double
    let editor: Editor

    static func == (a: Self, b: Self) -> Bool { a.current == b.current && a.grade == b.grade && a.name == b.name && a.editor === b.editor }

    var body: some View {
        let value = grade.appending(path: \ToneGrade.luminance)
        Slider(value: .init(get: { current }, set: { new in editor.update { $0[keyPath: value] = new.rounded() } }),
               in: -100...100, neutralValue: 0) { Text("Luminance") } onEditingChanged: { if !$0 { editor.commit("\(name) Luminance") } }
            .labelsHidden()
            .help("Luminance")
            .simultaneousGesture(TapGesture(count: 2).onEnded { editor.resetAfterDoubleClick("\(name) Luminance") { $0[keyPath: value] = 0 } })
            .accessibilityLabel("\(name) Luminance")
    }
}

private struct ColorWheel: View {
    let name: String
    let grade: WritableKeyPath<EditDocumentState, ToneGrade>
    let editor: Editor

    var body: some View { WheelFace(name: name, grade: grade, value: editor.state[keyPath: grade], editor: editor).equatable() }
}

/// Drawn again only when its own colour changes.
private struct WheelFace: View, @MainActor Equatable {
    let name: String
    let grade: WritableKeyPath<EditDocumentState, ToneGrade>
    let value: ToneGrade
    let editor: Editor
    @FocusState private var isFocused: Bool

    static func == (a: Self, b: Self) -> Bool { a.value == b.value && a.grade == b.grade && a.name == b.name && a.editor === b.editor }

    private static let rim = AngularGradient(colors: (0...12).map { Color(hue: 1 - Double($0) / 12, saturation: 0.85, brightness: 0.9) }, center: .center)

    var body: some View {
        GeometryReader { geometry in
            let radius = geometry.size.width / 2
            ZStack {
                Circle().fill(Self.rim)
                Circle().fill(RadialGradient(colors: [Color(white: 0.5), Color(white: 0.5).opacity(0)], center: .center, startRadius: 0, endRadius: radius))
                Circle().strokeBorder(.white.opacity(0.15))
                Circle().fill(.white).frame(width: 10, height: 10).shadow(radius: 1)
                    .offset(x: value.knob.x * (radius - 5), y: value.knob.y * (radius - 5))
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let p = CGPoint(x: (drag.location.x - radius) / (radius - 5), y: (drag.location.y - radius) / (radius - 5))
                editor.update { $0[keyPath: grade].move(to: p, keepingHue: NSEvent.modifierFlags.contains(.shift)) }
            }.onEnded { _ in editor.commit("\(name) Color") })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                editor.resetAfterDoubleClick("\(name) Color") { $0[keyPath: grade] = ToneGrade() }
            })
        }
        .focusable()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let k = press.modifiers.contains(.shift) ? 10.0 : 1
            editor.change("\(name) Color") {
                switch press.key {
                case .leftArrow: Self.turn(&$0[keyPath: grade], by: k)
                case .rightArrow: Self.turn(&$0[keyPath: grade], by: -k)
                case .upArrow: Self.saturate(&$0[keyPath: grade], by: k)
                default: Self.saturate(&$0[keyPath: grade], by: -k)
                }
            }
            return .handled
        }
        .contextMenu { Button("Reset \(name)") { editor.change("Reset \(name)") { $0[keyPath: grade] = ToneGrade() } }.disabled(value == ToneGrade()) }
        .accessibilityRepresentation {
            VStack {
                spoken("Hue", \.hue, 360)
                spoken("Saturation", \.saturation, 100)
            }
        }
    }

    private func spoken(_ label: String, _ part: WritableKeyPath<ToneGrade, Double>, _ scale: Double) -> some View {
        let path = grade.appending(path: part)
        return Slider(value: .init(get: { value[keyPath: part] * scale }, set: { new in editor.change("\(name) \(label)") { $0[keyPath: path] = new / scale } }),
                      in: 0...scale, step: scale / 100) { Text("\(name) \(label)") }
    }

    /// One degree at a time.
    private static func turn(_ g: inout ToneGrade, by degrees: Double) {
        g.hue = (g.hue + degrees / 360 + 1).truncatingRemainder(dividingBy: 1)
    }

    private static func saturate(_ g: inout ToneGrade, by percent: Double) {
        g.saturation = min(max(g.saturation + percent / 100, 0), 1)
    }
}
