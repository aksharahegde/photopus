import SwiftUI

struct InspectorView: View {
    let editor: Editor

    @AppStorage("section.edits") private var edits = true
    @AppStorage("section.mask") private var maskOptions = true
    @AppStorage("section.light") private var light = true
    @AppStorage("section.color") private var color = true
    @AppStorage("section.grading") private var grading = false
    @AppStorage("section.detail") private var detail = false

    var body: some View {
        let selected = editor.selectedID
        Form {
            Section(isExpanded: $edits) {
                EditList(editor: editor)
            } header: {
                HStack {
                    Text("Edits")
                    Spacer()
                    Menu("Add Edit", systemImage: "plus") { AddEditItems(editor: editor) }
                        .labelStyle(.iconOnly)
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Add Edit")
                }
            }
            if let selected, let mask = editor.selectedEdit?.mask, mask.isBrush || !mask.handles.isEmpty {
                Section("Mask", isExpanded: $maskOptions) {
                    VStack(spacing: 10) {
                        if mask.isBrush {
                            BrushOptions(brush: editor.brush)
                        } else {
                            AdjustmentSlider(name: "Feather", value: \.[edit: selected].featherPercent, range: 0...100, standard: 50, showsMask: true, editor: editor)
                        }
                        if case .radialGradient = mask {
                            Toggle("Invert", isOn: .init(get: { editor.state[edit: selected].isInverted }, set: { new in
                                editor.change("Invert") { $0[edit: selected].isInverted = new }
                            }))
                            .font(.callout)
                            .controlSize(.small)
                        }
                    }
                }
            }
            section("Light", $light, [\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks]) {
                AdjustmentSlider(name: "Exposure", value: \.[adjustments: selected].exposure, range: -5...5, decimals: 2, unit: "stops", editor: editor)
                slider("Contrast", \.contrast)
                slider("Highlights", \.highlights)
                slider("Shadows", \.shadows)
                slider("Whites", \.whites)
                slider("Blacks", \.blacks)
                if editor.canBeHDR, selected == nil { DynamicRangePicker(editor: editor) }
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
        let edit: WritableKeyPath<EditDocumentState, LayerAdjustment> = \.[adjustments: editor.selectedID]
        return AdjustmentSlider(name: name, value: edit.appending(path: value), range: range, editor: editor)
    }

    private func wheels(_ diameter: CGFloat) -> some View {
        let selected = editor.selectedID
        return HStack(spacing: 14) {
            WheelColumn(name: "Shadows", grade: \.[adjustments: selected].shadowGrade, diameter: diameter, editor: editor)
            WheelColumn(name: "Midtones", grade: \.[adjustments: selected].midtoneGrade, diameter: diameter, editor: editor)
            WheelColumn(name: "Highlights", grade: \.[adjustments: selected].highlightGrade, diameter: diameter, editor: editor)
        }
    }

    /// `parts` are the settings the section owns, so its reset button knows what to look at and what to clear.
    private func section(_ title: String, _ isOpen: Binding<Bool>, _ parts: [PartialKeyPath<LayerAdjustment>],
                         @ViewBuilder content: () -> some View) -> some View {
        let selected = editor.selectedID, isChanged = editor.state[adjustments: selected].differs(in: parts)
        return Section(isExpanded: isOpen) {
            VStack(spacing: 10, content: content)
        } header: {
            HStack {
                Text(title)
                Spacer()
                if isChanged {
                    Button("Reset \(title)", systemImage: "arrow.uturn.backward") {
                        editor.change("Reset \(title)") { $0[adjustments: selected].reset(parts) }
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
