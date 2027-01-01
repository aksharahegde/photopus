import Foundation

/// Presets, from docs/phases/phase-25.md. Like Auto Amount: tracked only while the last step is the preset's own.
extension Editor {
    static let presetAmountName = "Preset Amount", removePresetName = "Remove Preset"

    /// The step that chose the applied preset, while nothing else has changed since. Its `after` is the whole preset.
    private var presetStep: Step? {
        guard undoSteps.last?.preset != nil, let step = undoSteps.last(where: { $0.name != Self.presetAmountName }),
              step.preset != nil, step.name != Self.removePresetName else { return nil }
        return step
    }

    /// Shown as selected. Nil once anything else changes.
    var appliedPreset: Preset? { Preset.named(presetStep?.preset) }

    /// How much of the applied preset shows, 0...1. Nil for none, and for Mono presets.
    var presetAmount: Double? {
        guard appliedPreset?.hasAmount == true else { return nil }
        return draggingAmount ?? undoSteps.last?.amount ?? 1
    }

    /// The edits underneath the applied preset: what every preset starts from, so presets replace each other.
    /// The first of the latest preset steps in a row started from it, as each one after it starts from there too.
    var presetBase: EditDocumentState {
        guard presetStep != nil, let first = undoSteps.reversed().prefix(while: { $0.preset != nil }).last else { return state }
        return first.before
    }

    /// Choosing the applied one again removes it.
    func choosePreset(_ preset: Preset) {
        guard canEdit, painting == nil, beforeChange == nil else { return }
        if appliedPreset == preset { return removePreset() }
        let base = presetBase
        update { $0 = preset.apply(to: base) }
        // Also when it changes nothing (Noir on a photo already in Noir), so it shows as chosen.
        commit("Preset \(preset.name)", preset: preset.id, keepsUnchanged: true)
    }

    func removePreset() {
        guard canEdit, painting == nil, beforeChange == nil, let step = presetStep else { return }
        let base = presetBase
        update { $0 = base }
        // At 0% the edits are already as before, but the preset must still stop being the chosen one.
        commit(Self.removePresetName, preset: step.preset, keepsUnchanged: true)
    }

    /// Live while dragging; `isDone` makes it one undo step, so Undo goes back to the whole preset.
    func setPresetAmount(_ amount: Double, isDone: Bool) {
        // Not over another drag or stroke, whose live change the blend would throw away.
        guard canEdit, painting == nil, beforeChange == nil || draggingAmount != nil, let step = presetStep, appliedPreset?.hasAmount == true else { return }
        let amount = amount.isNaN ? 1 : min(max(amount, 0), 1), base = presetBase
        update { $0 = AutoEdit.blend(base, step.after, amount: amount) }
        guard isDone else { draggingAmount = amount; return }
        commit(Self.presetAmountName, preset: step.preset, amount: amount)
    }
}
