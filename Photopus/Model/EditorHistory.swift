import SwiftUI

/// What the badge says after Undo and Redo, and history that lasts until you quit. See docs/phases/phase-44.md.
extension Editor {
    /// A photo's steps, and the edits they belong to.
    struct History {
        var state: EditDocumentState, undo, redo: [Step]
    }

    static func undid(_ step: Step) -> String { told("Undid", step, step.after, step.before) }
    static func redid(_ step: Step) -> String { told("Redid", step, step.before, step.after) }

    /// "Undid Exposure · Subject, +0.85 → +0.40". The place and numbers only when the step changed just one of them.
    private static func told(_ verb: String, _ step: Step, _ from: EditDocumentState, _ to: EditDocumentState) -> String {
        let (place, numbers) = step.told(from, to)
        return "\(verb) \(step.name)" + (place.map { " · \($0)" } ?? "") + (numbers.map { ", \($0)" } ?? "")
    }
}

/// The History list.
extension Editor {
    /// One line of the list: a change, or several of the same in a row.
    struct HistoryRow: Identifiable, Equatable {
        /// The change's own name, without how often.
        var name: String
        var count = 1
        var detail: String?
        /// The steps done before this row's first.
        var start = 0
        /// How many steps are done once this one is. 0 is how the photo was when opened.
        var end: Int
        /// Whether anything it did is still there to take out.
        var canRemove = false
        var id: Int { end }
        var title: String { count > 1 ? "\(name) ×\(count)" : name }
    }

    /// Where the list hangs: from its button, or from the canvas if the button isn't in the toolbar.
    enum HistoryPlace { case toolbar, canvas }

    var hasHistory: Bool { canEdit && !(undoSteps.isEmpty && redoSteps.isEmpty) }

    func showsHistory(in place: HistoryPlace) -> Binding<Bool> {
        Binding(get: { self.historyPlace == place }, set: { if !$0, self.historyPlace == place { self.historyPlace = nil } })
    }

    /// Edit ▸ History…
    func toggleHistory() {
        guard historyPlace == nil else { return historyPlace = nil }
        guard hasHistory else { return }
        let toolbar = canvas?.window?.toolbar
        let hasButton = toolbar?.isVisible == true && toolbar?.visibleItems?.contains { $0.itemIdentifier.rawValue == "history" } == true
        historyPlace = hasButton ? .toolbar : .canvas
    }

    /// Every step, the oldest first. The undone ones come after the first `undoSteps.count`.
    private var allSteps: [Step] { undoSteps + redoSteps.reversed() }

    /// The step that led there. Nil for when the photo was opened.
    func name(ofStep end: Int) -> String? {
        let steps = allSteps
        return steps.indices.contains(end - 1) ? steps[end - 1].name : nil
    }

    /// How the edits were after that many steps.
    func state(afterStep end: Int) -> EditDocumentState? {
        let done = undoSteps.count
        if end == done { return state }
        if end < done { return end < 0 ? nil : undoSteps[end].before }
        return end <= done + redoSteps.count ? redoSteps[redoSteps.count - (end - done)].after : nil
    }

    /// The newest first. Done and undone steps are never in one row, so there is always a row for now.
    var historyRows: [HistoryRow] {
        let steps = allSteps, done = undoSteps.count
        var groups: [Range<Int>] = []
        for i in steps.indices {
            if i != done, let last = groups.last, steps[i].continues(steps[last.upperBound - 1]) {
                groups[groups.count - 1] = last.lowerBound..<(i + 1)
            } else {
                groups.append(i..<(i + 1))
            }
        }
        return groups.reversed().map { group in
            var row = Self.row(steps[group], end: group.upperBound)
            row.start = group.lowerBound
            row.canRemove = stateWithout(row).map { $0 != state } ?? false
            return row
        } + [HistoryRow(name: "When Opened", end: 0)]
    }

    private static func row(_ steps: ArraySlice<Step>, end: Int) -> HistoryRow {
        let first = steps.first!, last = steps.last!
        // An Amount belongs to the Auto or preset before it.
        let named = steps.last { $0.amount == nil } ?? last
        if let amount = last.amount, named.amount == nil { return HistoryRow(name: named.name, detail: "Amount \(Int((amount * 100).rounded()))%", end: end) }
        let isSame = steps.allSatisfy { $0.name == last.name }
        let whole = Step(name: named.name, before: first.before, after: last.after)
        let (place, numbers) = whole.told(whole.before, whole.after)
        return HistoryRow(name: named.name, count: isSame ? steps.count : 1,
                          detail: place == nil && numbers == nil ? nil : [place, numbers].compactMap(\.self).joined(separator: ", "), end: end)
    }

    /// Back or forward to just after that many steps. Not a step itself: the others stay in the list until the next change.
    func go(toStep end: Int) {
        guard canEdit, beforeChange == nil, painting == nil, end != undoSteps.count, let new = state(afterStep: end) else { return }
        move(toStep: end, new)
    }

    /// The edits as they are now, without that row's changes. Nil for a row that isn't done.
    func stateWithout(_ row: HistoryRow) -> EditDocumentState? {
        guard row.end > row.start, row.end <= undoSteps.count, let before = state(afterStep: row.start), let after = state(afterStep: row.end) else { return nil }
        return state.removing(from: before, to: after)
    }

    /// Takes one change out and keeps the later ones, as a new step.
    func remove(_ row: HistoryRow) {
        guard canEdit, beforeChange == nil, painting == nil, let new = stateWithout(row), new != state else { return }
        let steps = undoSteps[row.start..<row.end]
        let removed: Step.Removed? = steps.contains { $0.learningFrom != nil || $0.removed == .auto } ? .auto : steps.contains { $0.preset != nil || $0.removed == .preset } ? .preset : nil
        // Taking out a Remove brings the change back.
        let isBack = row.name.hasPrefix("Remove "), name = isBack ? String(row.name.dropFirst(7)) : row.name
        update { $0 = new }
        commit((isBack ? "Restore " : "Remove ") + name, removed: removed)
        showNote((isBack ? "Restored " : "Removed ") + name, for: 2)
    }
}

@MainActor extension Editor.Step {
    /// Where it changed something, unless its name says so, and the numbers of the one slider it moved.
    fileprivate func told(_ from: EditDocumentState, _ to: EditDocumentState) -> (place: String?, numbers: String?) {
        (place.flatMap { name.contains($0) ? nil : $0 }, slider.map { "\($0.text(from)) → \($0.text(to))" })
    }

    /// Whether the list shows it in one row with the step before: the same change again, an Amount, or another preset.
    fileprivate func continues(_ last: Editor.Step) -> Bool {
        if preset != nil || last.preset != nil { return preset != nil && last.preset != nil }
        if name == Editor.autoAmountName { return last.name == Editor.autoName || last.name == name }
        return name == last.name && editID == last.editID && place == last.place
    }

    /// The local edit or effect it changed. Nil for the whole photo, or more than one.
    var place: String? {
        if let id = editID { return (after.localEdits + before.localEdits).first { $0.id == id }?.name }
        func isAll<T>(_ part: WritableKeyPath<EditDocumentState, T>) -> Bool {
            var state = before
            state[keyPath: part] = after[keyPath: part]
            return before != after && state == after
        }
        return isAll(\.lensBlur) ? "Lens Blur" : isAll(\.monochrome) ? "Black & White" : isAll(\.vignette) ? "Vignette" : nil
    }

    /// The one local edit it changed, added or deleted, if it changed nothing else.
    fileprivate var editID: UUID? {
        var state = before
        state.localEdits = after.localEdits
        guard state == after else { return nil }
        let old = Dictionary(uniqueKeysWithValues: before.localEdits.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: after.localEdits.map { ($0.id, $0) })
        let changed = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
        return changed.count == 1 ? changed.first : nil
    }

    /// The one slider it moved, if it changed nothing else.
    fileprivate var slider: Slider? {
        // Turning the photo also fits the crop.
        if name == "Straighten" { return Slider(path: \.crop.rotationDegrees, decimals: 1, symbol: "°") }
        let id = editID
        var all = LayerAdjustment.sliders.map { slider in
            let layer: WritableKeyPath<EditDocumentState, LayerAdjustment> = \.[adjustments: id]
            return Slider(path: layer.appending(path: slider), decimals: slider == \.exposure ? 2 : 0,
                          isSigned: slider != \.sharpening && slider != \.noiseReduction)
        }
        if let id {
            all += [Slider(path: \.[edit: id].opacityPercent, isSigned: false), Slider(path: \.[edit: id].featherPercent, isSigned: false)]
        } else {
            all += Slider.effects
        }
        return all.first { slider in
            guard before[keyPath: slider.path] != after[keyPath: slider.path] else { return false }
            // Both are set, because a percentage may not come back as exactly the same fraction.
            var (old, new) = (before, after)
            old[keyPath: slider.path] = after[keyPath: slider.path]
            new[keyPath: slider.path] = after[keyPath: slider.path]
            return old == new
        }
    }
}

/// How a slider's number is written, the same as in the inspector.
@MainActor private struct Slider {
    let path: WritableKeyPath<EditDocumentState, Double>
    var decimals = 0
    var isSigned = true
    var symbol = ""

    func text(_ state: EditDocumentState) -> String { NumberField.format(state[keyPath: path], decimals, signed: isSigned) + symbol }

    static var effects: [Slider] {
        [Slider(path: \.lensBlur.intensity, isSigned: false), Slider(path: \.lensBlur.falloff, isSigned: false), Slider(path: \.lensBlur.highlightBoost, isSigned: false),
         Slider(path: \.monochrome.redPercent), Slider(path: \.monochrome.greenPercent), Slider(path: \.monochrome.bluePercent), Slider(path: \.monochrome.contrast),
         Slider(path: \.monochrome.tintIntensity, isSigned: false), Slider(path: \.monochrome.hueDegrees, isSigned: false, symbol: "°"),
         Slider(path: \.vignette.intensity), Slider(path: \.vignette.radius, isSigned: false), Slider(path: \.vignette.falloff, isSigned: false)]
    }
}
