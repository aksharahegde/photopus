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
    let editor: Editor

    private var current: Double { editor.state[keyPath: value] }
    private var step: Double { decimals == 0 ? 1 : 0.05 }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(name).onTapGesture(count: 2, perform: doubleClicked)
                Spacer()
                NumberField(value: current, range: range, decimals: decimals, standard: standard) { new in
                    editor.change(name) { $0[keyPath: value] = new }
                }
            }
            .font(.callout)
            Slider(value: .init(get: { current }, set: { set($0) }), in: range, neutralValue: range.contains(0) ? 0 : range.lowerBound) {
                Text(name)
            } onEditingChanged: { dragging in
                if !dragging { editor.commit(name) }
            }
            .labelsHidden()
            .controlSize(.small)
            .simultaneousGesture(TapGesture(count: 2).onEnded(doubleClicked))
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let up = press.key == .rightArrow || press.key == .upArrow
                let amount = step * (press.modifiers.contains(.shift) ? 10 : 1) * (up ? 1 : -1)
                editor.change(name) { $0[keyPath: value] = NumberField.rounded(current + amount, decimals, range) }
                return .handled
            }
            .accessibilityLabel(name)
            .accessibilityValue(spoken)
        }
        .contextMenu {
            Button("Reset \(name)") { editor.change("Reset \(name)") { $0[keyPath: value] = standard } }.disabled(current == standard)
        }
    }

    private func set(_ new: Double) {
        if showsMask { editor.showMaskWhileDragging() }
        editor.update { $0[keyPath: value] = NumberField.rounded(new, decimals, range) }
    }

    private func doubleClicked() {
        editor.resetAfterDoubleClick(name) { $0[keyPath: value] = standard }
    }

    private var spoken: String {
        let number = abs(current).formatted(.number.precision(.fractionLength(0...decimals)))
        let sign = current < 0 ? "minus " : current > 0 && range.lowerBound < 0 ? "plus " : ""
        return sign + number + (unit.isEmpty ? "" : " " + unit)
    }
}

/// A number that turns into a text field when clicked. Return applies and Esc cancels.
struct NumberField: View {
    let value: Double
    let range: ClosedRange<Double>
    var decimals = 0
    var standard = 0.0
    let apply: (Double) -> Void

    @State private var text: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        if text != nil {
            TextField("", text: .init(get: { text ?? "" }, set: { text = $0 }))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 56)
                .focused($isFocused)
                .onAppear { isFocused = true }
                .onSubmit(finish)
                .onExitCommand { text = nil }
                .onChange(of: isFocused) { if !isFocused { finish() } }
        } else {
            Button(Self.format(value, decimals, signed: range.lowerBound < 0)) { text = Self.format(value, decimals, signed: false) }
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
            .replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: ",", with: ".")
        guard let number = Double(plain), number.isFinite else { return nil }
        return rounded(number, decimals, range)
    }

    static func format(_ value: Double, _ decimals: Int, signed: Bool) -> String {
        (signed && value > 0 ? "+" : "") + String(format: "%.\(decimals)f", value)
    }
}
