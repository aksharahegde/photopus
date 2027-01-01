import SwiftUI

/// The Effects tab. Each effect works on the whole photo and shows its controls only while it is on.
struct EffectsView: View {
    @Bindable var editor: Editor

    var body: some View {
        let blur = editor.state.lensBlur
        Form {
            Section { PresetsCard(editor: editor) }
                .controlSize(.small)
                .font(.callout)
            Section {
                Toggle("Lens Blur", isOn: .init(get: { blur.enabled }, set: { editor.turnBlur(on: $0) }))
                if blur.enabled {
                    HStack {
                        Text("Focus").accessibilityHidden(true) // the picker says it
                        Spacer(minLength: 0)
                        Picker("Focus", selection: .init(get: { blur.mode }, set: { editor.setBlurMode($0) })) {
                            Text("Auto").tag(LensBlur.Mode.auto)
                            Text("Radial").tag(LensBlur.Mode.radial)
                            Text("Linear").tag(LensBlur.Mode.linear)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    if blur.mode == .auto, editor.depth == .missing {
                        Label("Auto isn’t available. Choose Radial or Linear instead.", systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                        AdjustmentSlider(name: "Strength", value: \.lensBlur.intensity, range: 0...100, standard: 50, editor: editor)
                        AdjustmentSlider(name: "Falloff", value: \.lensBlur.falloff, range: 0...100, standard: 50, editor: editor)
                        AdjustmentSlider(name: "Highlight Boost", value: \.lensBlur.highlightBoost, range: 0...100, editor: editor)
                    }
                    .disabled(blur.mode == .auto && editor.depth != .found)
                    if blur.mode == .auto {
                        Toggle(isOn: $editor.showsDepth) {
                            HStack {
                                Text("Show Depth")
                                if editor.depth == .finding {
                                    ProgressView().controlSize(.mini).accessibilityLabel("Working out the depth")
                                }
                            }
                        }
                        .disabled(editor.depth != .found)
                    }
                }
            }
            .controlSize(.small)
            .font(.callout)
            Section { monochrome }
                .controlSize(.small)
                .font(.callout)
            Section { vignette }
                .controlSize(.small)
                .font(.callout)
        }
        .formStyle(.grouped)
        .disabled(!editor.canEdit)
    }
}

private extension EffectsView {
    @ViewBuilder var monochrome: some View {
        let mono = editor.state.monochrome, style = mono.style
        Toggle("Black & White", isOn: .init(get: { mono.enabled }, set: { editor.turnMonochrome(on: $0) }))
        if mono.enabled {
            Picker("Style", selection: .init(get: { mono.shown }, set: { editor.chooseStyle($0) })) {
                Text("Clean").tag(Monochrome.Preset.clean)
                Text("Noir").tag(Monochrome.Preset.noir)
                Text("Tonal").tag(Monochrome.Preset.tonal)
                Text("Silver").tag(Monochrome.Preset.silver)
                Text("Sepia").tag(Monochrome.Preset.sepia)
                if mono.shown == .custom {
                    Divider()
                    Text("Custom").tag(Monochrome.Preset.custom)
                }
            }
            VStack(spacing: 10) {
                AdjustmentSlider(name: "Red", value: \.monochrome.redPercent, range: -100...200, standard: style.redPercent, editor: editor)
                AdjustmentSlider(name: "Green", value: \.monochrome.greenPercent, range: -100...200, standard: style.greenPercent, editor: editor)
                AdjustmentSlider(name: "Blue", value: \.monochrome.bluePercent, range: -100...200, standard: style.bluePercent, editor: editor)
                AdjustmentSlider(name: "Contrast", value: \.monochrome.contrast, standard: style.contrast, editor: editor)
            }
            VStack(spacing: 10) {
                AdjustmentSlider(name: "Tint", value: \.monochrome.tintIntensity, range: 0...100, standard: style.tintIntensity, editor: editor)
                AdjustmentSlider(name: "Tint Hue", value: \.monochrome.hueDegrees, range: 0...360, unit: "degrees", standard: style.hueDegrees, symbol: "°", editor: editor)
                    .disabled(mono.tintIntensity == 0)
            }
        }
    }

    @ViewBuilder var vignette: some View {
        let isOn = editor.state.vignette.enabled
        Toggle("Vignette", isOn: .init(get: { isOn }, set: { editor.turnVignette(on: $0) }))
        if isOn {
            VStack(spacing: 10) {
                AdjustmentSlider(name: "Strength", value: \.vignette.intensity, editor: editor)
                AdjustmentSlider(name: "Radius", value: \.vignette.radius, range: 0...100, standard: 50, editor: editor)
                AdjustmentSlider(name: "Softness", value: \.vignette.falloff, range: 0...100, standard: 50, editor: editor)
            }
        }
    }
}

/// Where Auto is focused. Clicking the photo moves it; so do the arrow keys and VoiceOver.
struct FocusFrame: View {
    let editor: Editor
    let map: CanvasMap
    @FocusState private var isFocused: Bool
    @State private var isPulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .strokeBorder(isFocused ? Color.accentColor : .white, lineWidth: 1.5)
            .shadow(color: .black.opacity(0.6), radius: 1.5)
            .frame(width: 44, height: 44)
            .scaleEffect(isPulsing ? 1.3 : 1)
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
            .accessibilityElement()
            .accessibilityLabel("Focus Point")
            .accessibilityAction(named: "Move Left") { nudge(-20, 0) }
            .accessibilityAction(named: "Move Right") { nudge(20, 0) }
            .accessibilityAction(named: "Move Up") { nudge(0, -20) }
            .accessibilityAction(named: "Move Down") { nudge(0, 20) }
            .allowsHitTesting(false) // clicks belong to the photo below
            .position(map.view(editor.state.lensBlur.focusPoint))
            .onChange(of: editor.focusPulse) {
                guard !reduceMotion else { return }
                isPulsing = true
                withAnimation(.easeOut(duration: 0.25)) { isPulsing = false }
            }
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        editor.setFocus(map.source(map.view(editor.state.lensBlur.focusPoint) + CGPoint(x: dx, y: dy)))
    }
}
