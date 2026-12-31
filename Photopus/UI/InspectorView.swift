import SwiftUI

struct InspectorView: View {
    let editor: Editor

    @AppStorage("section.light") private var light = true
    @AppStorage("section.color") private var color = true
    @AppStorage("section.grading") private var grading = false
    @AppStorage("section.detail") private var detail = false

    var body: some View {
        Form {
            section("Light", $light, [\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks]) {
                AdjustmentSlider(name: "Exposure", value: \.globalAdjustments.exposure, range: -5...5, decimals: 2, unit: "stops", editor: editor)
                slider("Contrast", \.contrast)
                slider("Highlights", \.highlights)
                slider("Shadows", \.shadows)
                slider("Whites", \.whites)
                slider("Blacks", \.blacks)
                if editor.canBeHDR { DynamicRangePicker(editor: editor) }
            }
            section("Color", $color, [\.temperature, \.tint, \.saturation, \.vibrance]) {
                slider("Temperature", \.temperature)
                slider("Tint", \.tint)
                slider("Saturation", \.saturation)
                slider("Vibrance", \.vibrance)
            }
            section("Color Grading", $grading, [\.shadowGrade, \.midtoneGrade, \.highlightGrade]) {
                ViewThatFits(in: .horizontal) {
                    wheels(68)
                    wheels(58)
                }
                .frame(maxWidth: .infinity)
            }
            section("Detail", $detail, [\.clarity, \.sharpening]) {
                slider("Clarity", \.clarity)
                slider("Sharpening", \.sharpening, 0...100)
            }
        }
        .formStyle(.grouped)
        .disabled(!editor.canEdit)
    }

    private func slider(_ name: String, _ value: WritableKeyPath<LayerAdjustment, Double>, _ range: ClosedRange<Double> = -100...100) -> some View {
        let global: WritableKeyPath<EditDocumentState, LayerAdjustment> = \.globalAdjustments
        return AdjustmentSlider(name: name, value: global.appending(path: value), range: range, editor: editor)
    }

    private func wheels(_ diameter: CGFloat) -> some View {
        HStack(spacing: 14) {
            WheelColumn(name: "Shadows", grade: \.globalAdjustments.shadowGrade, diameter: diameter, editor: editor)
            WheelColumn(name: "Midtones", grade: \.globalAdjustments.midtoneGrade, diameter: diameter, editor: editor)
            WheelColumn(name: "Highlights", grade: \.globalAdjustments.highlightGrade, diameter: diameter, editor: editor)
        }
    }

    /// `parts` are the settings the section owns, so its reset button knows what to look at and what to clear.
    private func section(_ title: String, _ isOpen: Binding<Bool>, _ parts: [PartialKeyPath<LayerAdjustment>],
                         @ViewBuilder content: () -> some View) -> some View {
        let isChanged = editor.state.globalAdjustments.differs(in: parts)
        return Section(isExpanded: isOpen) {
            VStack(spacing: 10, content: content)
        } header: {
            HStack {
                Text(title)
                Spacer()
                if isChanged {
                    Button("Reset \(title)", systemImage: "arrow.uturn.backward") {
                        editor.change("Reset \(title)") { $0.globalAdjustments.reset(parts) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Reset \(title)")
                }
            }
        }
    }
}

private struct DynamicRangePicker: View {
    let editor: Editor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Dynamic Range", selection: .init(get: { editor.state.dynamicRange }, set: { new in
                editor.change("Dynamic Range") { $0.dynamicRange = new }
            })) {
                Text("HDR").tag(DynamicRange.hdr)
                Text("Standard").tag(DynamicRange.sdr)
            }
            .font(.callout)
            .controlSize(.small)
            if editor.isHDR, !editor.screenShowsHDR {
                Text("This display can’t show HDR. You’re seeing the standard version.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension LayerAdjustment {
    func differs(in parts: [PartialKeyPath<LayerAdjustment>]) -> Bool {
        var cleared = self
        cleared.reset(parts)
        return cleared != self
    }

    mutating func reset(_ parts: [PartialKeyPath<LayerAdjustment>]) {
        for part in parts {
            if let path = part as? WritableKeyPath<LayerAdjustment, Double> { self[keyPath: path] = 0 }
            if let path = part as? WritableKeyPath<LayerAdjustment, ToneGrade> { self[keyPath: path] = ToneGrade() }
        }
    }
}
