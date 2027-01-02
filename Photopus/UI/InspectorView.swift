import SwiftUI

/// The parts of the Adjust tab, in order. Each one has a button in the bar above them.
enum AdjustSection: String, CaseIterable {
    case edits = "Edits", mask = "Mask", light = "Light", color = "Color", grading = "Color Grading", detail = "Detail"

    /// Short enough for six buttons side by side.
    var label: String { self == .grading ? "Grading" : rawValue }

    var symbol: String {
        switch self {
        case .edits: "square.3.layers.3d"
        case .mask: "circle.dashed"
        case .light: "sun.max"
        case .color: "drop.halffull"
        case .grading: "circle.hexagongrid"
        case .detail: "triangle"
        }
    }

    /// The settings the section owns, so its reset button knows what to look at and what to clear.
    var parts: [PartialKeyPath<LayerAdjustment>] {
        switch self {
        case .edits, .mask: []
        case .light: [\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks]
        case .color: [\.temperature, \.tint, \.saturation, \.vibrance]
        case .grading: [\.shadowGrade, \.midtoneGrade, \.highlightGrade]
        case .detail: [\.clarity, \.dehaze, \.sharpening, \.noiseReduction]
        }
    }
}

struct InspectorView: View {
    let editor: Editor

    @AppStorage("section.edits") private var edits = true
    @AppStorage("section.mask") private var maskOptions = true
    @AppStorage("section.light") private var light = true
    @AppStorage("section.color") private var color = true
    @AppStorage("section.grading") private var grading = false
    @AppStorage("section.detail") private var detail = false
    @AppStorage(HistogramView.key) private var showsHistogram = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasMaskOptions: Bool {
        guard let mask = editor.selectedMask else { return false }
        return mask.isBrush || !mask.handles.isEmpty
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if showsHistogram {
                    HistogramView(editor: editor)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                }
                HStack(spacing: 0) {
                    ForEach(AdjustSection.allCases.filter { $0 != .mask || hasMaskOptions }, id: \.self) { section in
                        SectionButton(section: section, isChanged: isChanged(section)) { show(section, proxy) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                Divider()
                EditingRow(editor: editor)
                Divider()
                form
            }
        }
        .disabled(!editor.canEdit)
    }

    private func isOpen(_ section: AdjustSection) -> Binding<Bool> {
        switch section {
        case .edits: $edits
        case .mask: $maskOptions
        case .light: $light
        case .color: $color
        case .grading: $grading
        case .detail: $detail
        }
    }

    private func isChanged(_ section: AdjustSection) -> Bool { editor.outline.changed(editor.selectedID).contains(section) }

    private func show(_ section: AdjustSection, _ proxy: ScrollViewProxy) {
        isOpen(section).wrappedValue = true
        // On the next turn, when an opened section has its full height.
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { proxy.scrollTo(section, anchor: .top) }
        }
    }

    private var form: some View {
        let selected = editor.selectedID
        return Form {
            if let amount = editor.autoAmount {
                Section("Auto") {
                    AmountSlider(amount: amount, name: "Auto Amount", help: "How much of Auto's edit applies", current: { editor.autoAmount }, set: editor.setAutoAmount)
                }
            }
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
                .id(AdjustSection.edits)
            }
            if let selected, let mask = editor.selectedMask, hasMaskOptions {
                Section(isExpanded: $maskOptions) {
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
                } header: {
                    Text("Mask").id(AdjustSection.mask)
                }
            }
            section(.light) {
                AdjustmentSlider(name: "Exposure", value: \.[adjustments: selected].exposure, range: -5...5, decimals: 2, unit: "stops", editor: editor)
                slider("Contrast", \.contrast)
                slider("Highlights", \.highlights)
                slider("Shadows", \.shadows)
                slider("Whites", \.whites, showsClipping: true)
                slider("Blacks", \.blacks, showsClipping: true)
                if editor.canBeHDR, selected == nil { DynamicRangePicker(editor: editor) }
            }
            section(.color) {
                slider("Temperature", \.temperature)
                slider("Tint", \.tint)
                slider("Saturation", \.saturation)
                slider("Vibrance", \.vibrance)
            }
            section(.grading) {
                ViewThatFits(in: .horizontal) {
                    wheels(68)
                    wheels(58)
                }
                .frame(maxWidth: .infinity)
            }
            section(.detail) {
                slider("Clarity", \.clarity)
                slider("Dehaze", \.dehaze)
                slider("Sharpening", \.sharpening, 0...100)
                slider("Noise Reduction", \.noiseReduction, 0...100)
            }
        }
        .formStyle(.grouped)
    }

    private func slider(_ name: String, _ value: WritableKeyPath<LayerAdjustment, Double>, _ range: ClosedRange<Double> = -100...100, showsClipping: Bool = false) -> some View {
        let edit: WritableKeyPath<EditDocumentState, LayerAdjustment> = \.[adjustments: editor.selectedID]
        return AdjustmentSlider(name: name, value: edit.appending(path: value), range: range, showsClipping: showsClipping, editor: editor)
    }

    private func wheels(_ diameter: CGFloat) -> some View {
        let selected = editor.selectedID
        return HStack(spacing: 14) {
            WheelColumn(name: "Shadows", grade: \.[adjustments: selected].shadowGrade, diameter: diameter, editor: editor)
            WheelColumn(name: "Midtones", grade: \.[adjustments: selected].midtoneGrade, diameter: diameter, editor: editor)
            WheelColumn(name: "Highlights", grade: \.[adjustments: selected].highlightGrade, diameter: diameter, editor: editor)
        }
    }

    private func section(_ section: AdjustSection, @ViewBuilder content: () -> some View) -> some View {
        let selected = editor.selectedID, title = section.rawValue
        return Section(isExpanded: isOpen(section)) {
            VStack(spacing: 10, content: content)
        } header: {
            HStack {
                Text(title)
                Spacer()
                if isChanged(section) {
                    Button("Reset \(title)", systemImage: "arrow.uturn.backward") {
                        editor.change("Reset \(title)") { $0[adjustments: selected].reset(section.parts) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Reset \(title)")
                }
            }
            .id(section)
        }
    }
}

/// What the sliders change: the whole photo or one edit. It stays put while the form scrolls. See docs/phases/phase-37.md.
private struct EditingRow: View {
    let editor: Editor

    var body: some View {
        let edit = editor.outline.edits.first { $0.id == editor.selectedID }
        HStack(spacing: 6) {
            Menu {
                Button("Whole Photo", systemImage: "photo") { editor.selectedID = nil }
                if !editor.outline.edits.isEmpty { Divider() }
                ForEach(editor.outline.edits) { e in
                    Button(e.name, systemImage: e.mask.symbol) { editor.selectedID = e.id }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: edit?.mask.symbol ?? "photo")
                        .foregroundStyle(edit == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                    Text(edit?.name ?? "Whole Photo").fontWeight(edit == nil ? .regular : .semibold).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose what the sliders change")
            .accessibilityLabel("Editing")
            .accessibilityValue(edit?.name ?? "Whole Photo")
            Spacer(minLength: 0)
            if edit != nil {
                Button("Whole Photo") { editor.selectedID = nil }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Go back to changing the whole photo")
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .frame(height: 30)
    }
}

/// Opens a section and scrolls to it. A dot means something in there has changed.
private struct SectionButton: View {
    let section: AdjustSection
    let isChanged: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: section.symbol)
                    .font(.system(size: 15))
                    .frame(height: 20)
                    .overlay(alignment: .topTrailing) {
                        if isChanged { Circle().frame(width: 5, height: 5).offset(x: 6) }
                    }
                Text(section.label).font(.caption).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background { if isHovered { RoundedRectangle(cornerRadius: 6).fill(.quaternary) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Go to \(section.rawValue)")
        .accessibilityLabel(section.rawValue)
        .accessibilityValue(isChanged ? "Changed" : "")
    }
}

private struct DynamicRangePicker: View {
    let editor: Editor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Dynamic Range", selection: .init(get: { editor.isHDR ? DynamicRange.hdr : .sdr }, set: { new in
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

/// How much of the latest Auto or preset applies. Only there until something else changes.
struct AmountSlider: View {
    let amount: Double
    /// For VoiceOver.
    let name: String
    let help: String
    /// The live amount, when a drag ends.
    let current: () -> Double?
    /// `isDone` makes it an undo step.
    let set: (Double, Bool) -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text("Amount")
                Spacer()
                Text(amount, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.callout)
            Slider(value: .init(get: { amount }, set: { set($0, false) }), in: 0...1) {
                Text(name)
            } onEditingChanged: { dragging in
                if !dragging { set(current() ?? amount, true) }
            }
            .labelsHidden()
            .controlSize(.small)
            // Arrow keys end no drag, so each press is its own step.
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let up = press.key == .rightArrow || press.key == .upArrow
                set(((amount + (press.modifiers.contains(.shift) ? 0.1 : 0.01) * (up ? 1 : -1)) * 100).rounded() / 100, true)
                return .handled
            }
            .accessibilityValue(Text(amount, format: .percent.precision(.fractionLength(0))))
            // Each step its own undo step, as no drag ends it.
            .accessibilityAdjustableAction { direction in
                set(amount + (direction == .increment ? 0.1 : -0.1), true)
            }
        }
        .help(help)
    }
}
