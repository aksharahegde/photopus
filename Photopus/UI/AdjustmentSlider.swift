import SwiftUI

/// The slider used for every adjustment: live number, neutral point, reset, keyboard and VoiceOver.
struct AdjustmentSlider: View {
    let name: String
    let value: WritableKeyPath<EditDocumentState, Double>
    var range = -100.0...100.0
    var decimals = 0
    var unit = ""
    /// What a reset returns to.
    var standard = 0.0
    /// Feather shows the mask while it changes.
    var showsMask = false
    /// Whites and Blacks show the clipping while they change.
    var showsClipping = false
    /// Shown after the number.
    var symbol = ""
    /// For a value that other values depend on.
    var write: ((inout EditDocumentState, Double) -> Void)?
    /// The undo step's name, when it is not `name`.
    var step: String?
    let editor: Editor

    var body: some View { AdjustmentRow(current: editor.state[keyPath: value], slider: self).equatable() }
}

/// Drawn again only when its own number changes, not whenever any slider moves.
private struct AdjustmentRow: View, @MainActor Equatable {
    let current: Double
    let slider: AdjustmentSlider

    static func == (a: Self, b: Self) -> Bool {
        a.current == b.current && a.slider.value == b.slider.value && a.slider.name == b.slider.name && a.slider.range == b.slider.range
            && a.slider.standard == b.slider.standard && a.slider.editor === b.slider.editor
    }

    private var name: String { slider.name }
    private var value: WritableKeyPath<EditDocumentState, Double> { slider.value }
    private var range: ClosedRange<Double> { slider.range }
    private var decimals: Int { slider.decimals }
    private var standard: Double { slider.standard }
    private var editor: Editor { slider.editor }
    private var stepName: String { slider.step ?? name }
    private var stepSize: Double { [1, 0.1, 0.05][min(decimals, 2)] }

    private func put(_ new: Double, _ state: inout EditDocumentState) {
        if let write = slider.write { write(&state, new) } else { state[keyPath: value] = new }
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(name).onTapGesture(count: 2, perform: doubleClicked)
                Spacer()
                NumberField(value: current, range: range, decimals: decimals, standard: standard, symbol: slider.symbol) { new in
                    editor.change(stepName) { put(new, &$0) }
                }
            }
            .font(.callout)
            Slider(value: .init(get: { current }, set: { set($0) }), in: range, neutralValue: range.contains(0) ? 0 : range.lowerBound) {
                Text(name)
            } onEditingChanged: { dragging in
                if !dragging { editor.commit(stepName) }
            }
            .labelsHidden()
            .controlSize(.small)
            .simultaneousGesture(TapGesture(count: 2).onEnded(doubleClicked))
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let up = press.key == .rightArrow || press.key == .upArrow
                let amount = stepSize * (press.modifiers.contains(.shift) ? 10 : 1) * (up ? 1 : -1)
                editor.change(stepName) { put(NumberField.rounded(editor.state[keyPath: value] + amount, decimals, range), &$0) }
                return .handled
            }
            .accessibilityLabel(name)
            .accessibilityValue(spoken)
        }
        .contextMenu {
            Button("Reset \(name)") { editor.change("Reset \(name)") { put(standard, &$0) } }.disabled(current == standard)
        }
    }

    private func set(_ new: Double) {
        if slider.showsMask { editor.showMaskWhileDragging() }
        if slider.showsClipping { editor.showClippingWhileDragging() }
        editor.update { put(NumberField.rounded(new, decimals, range), &$0) }
    }

    private func doubleClicked() {
        editor.resetAfterDoubleClick(stepName) { put(standard, &$0) }
    }

    private var spoken: String {
        let number = abs(current).formatted(.number.precision(.fractionLength(0...decimals)))
        let sign = current < 0 ? "minus " : current > 0 && range.lowerBound < 0 ? "plus " : ""
        return sign + number + (slider.unit.isEmpty ? "" : " " + slider.unit)
    }
}

/// A number that turns into a text field when clicked. Return applies and Esc cancels.
struct NumberField: View {
    let value: Double
    let range: ClosedRange<Double>
    var decimals = 0
    var standard = 0.0
    var symbol = ""
    let apply: (Double) -> Void

    @State private var text: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        if text != nil {
            TextField("", text: .init(get: { text ?? "" }, set: { text = $0 }))
                .textFieldStyle(.plain)
                .accessibilityLabel("Value")
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 56)
                .focused($isFocused)
                .onAppear { isFocused = true }
                .onSubmit(finish)
                .onExitCommand { text = nil }
                .onChange(of: isFocused) { if !isFocused { finish() } }
        } else {
            Button(Self.format(value, decimals, signed: range.lowerBound < 0) + symbol) { text = Self.format(value, decimals, signed: false) }
                .buttonStyle(.plain)
                .monospacedDigit()
                .foregroundStyle(value == standard ? .secondary : .primary)
                .accessibilityHidden(true)
        }
    }

    private func finish() {
        if let typed = text.flatMap({ Self.parse($0, decimals, range) }), typed != value { apply(typed) }
        text = nil
    }

    static func rounded(_ value: Double, _ decimals: Int, _ range: ClosedRange<Double>) -> Double {
        let scale = pow(10, Double(decimals))
        let r = (min(max(value, range.lowerBound), range.upperBound) * scale).rounded() / scale
        return r == 0 ? 0 : r // no minus zero
    }

    static func parse(_ text: String, _ decimals: Int, _ range: ClosedRange<Double>) -> Double? {
        let plain = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "°", with: "")
        guard let number = Double(plain), number.isFinite else { return nil }
        return rounded(number, decimals, range)
    }

    static func format(_ value: Double, _ decimals: Int, signed: Bool) -> String {
        (signed && value > 0 ? "+" : "") + String(format: "%.\(decimals)f", value)
    }
}
