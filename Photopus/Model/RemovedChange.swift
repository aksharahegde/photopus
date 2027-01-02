import Foundation

/// Remove This Change: takes one change out of the middle of the history. See docs/phases/phase-44.md.
/// What was changed again later stays, because then the change being removed no longer shows there.
extension EditDocumentState {
    /// These edits without what was done between `before` and `after`.
    func removing(from before: EditDocumentState, to after: EditDocumentState) -> EditDocumentState {
        guard self != after else { return before }
        var s = self
        s.dynamicRange = pick(dynamicRange, before.dynamicRange, after.dynamicRange)
        s.globalAdjustments = globalAdjustments.removing(from: before.globalAdjustments, to: after.globalAdjustments)
        s.localEdits = Self.removing(localEdits, before.localEdits, after.localEdits)
        // A crop's values only make sense together.
        s.crop = pick(crop, before.crop, after.crop)

        func undo<T: Equatable>(_ part: WritableKeyPath<EditDocumentState, T>) { s[keyPath: part] = pick(self[keyPath: part], before[keyPath: part], after[keyPath: part]) }
        undo(\.lensBlur.enabled); undo(\.lensBlur.intensity); undo(\.lensBlur.focusPoint); undo(\.lensBlur.falloff); undo(\.lensBlur.highlightBoost)
        // A radial shape must not end up with the linear mode.
        if lensBlur.mode == after.lensBlur.mode, lensBlur.manualGeometry == after.lensBlur.manualGeometry {
            (s.lensBlur.mode, s.lensBlur.manualGeometry) = (before.lensBlur.mode, before.lensBlur.manualGeometry)
        }
        undo(\.vignette.enabled); undo(\.vignette.intensity); undo(\.vignette.radius); undo(\.vignette.falloff); undo(\.vignette.centerOffset)
        // A black & white style is all its values together.
        func style(_ m: Monochrome) -> Monochrome { var m = m; m.enabled = false; return m }
        s.monochrome = pick(style(monochrome), style(before.monochrome), style(after.monochrome))
        s.monochrome.enabled = pick(monochrome.enabled, before.monochrome.enabled, after.monochrome.enabled)
        return s
    }

    private static func removing(_ now: [LocalEdit], _ before: [LocalEdit], _ after: [LocalEdit]) -> [LocalEdit] {
        guard now != after else { return before }
        let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) }), new = Dictionary(uniqueKeysWithValues: after.map { ($0.id, $0) })
        var edits = now.compactMap { edit -> LocalEdit? in
            guard let after = new[edit.id] else { return edit } // added later
            guard let before = old[edit.id] else { return edit == after ? nil : edit } // added by this change
            return edit.removing(from: before, to: after)
        }
        // What this change deleted comes back, after the edit it used to follow.
        for (i, edit) in before.enumerated() where new[edit.id] == nil && !edits.contains(where: { $0.id == edit.id }) {
            let earlier = Set(before[..<i].map(\.id))
            edits.insert(edit, at: edits.lastIndex { earlier.contains($0.id) }.map { $0 + 1 } ?? 0)
        }
        // The order, if this change moved one and nothing has moved since.
        if now.map(\.id) == after.map(\.id), Set(old.keys) == Set(new.keys) { edits = before.compactMap { b in edits.first { $0.id == b.id } } }
        return edits
    }
}

/// Undoes one value, unless it has been changed since.
private func pick<T: Equatable>(_ now: T, _ before: T, _ after: T) -> T { now == after ? before : now }

private extension LayerAdjustment {
    func removing(from before: Self, to after: Self) -> Self {
        var a = self
        for slider in Self.sliders { a[keyPath: slider] = pick(self[keyPath: slider], before[keyPath: slider], after[keyPath: slider]) }
        for wheel in [\Self.shadowGrade, \.midtoneGrade, \.highlightGrade] { a[keyPath: wheel] = pick(self[keyPath: wheel], before[keyPath: wheel], after[keyPath: wheel]) }
        return a
    }
}

private extension LocalEdit {
    func removing(from before: Self, to after: Self) -> Self {
        var e = self
        e.name = pick(name, before.name, after.name)
        e.isEnabled = pick(isEnabled, before.isEnabled, after.isEnabled)
        e.opacity = pick(opacity, before.opacity, after.opacity)
        e.adjustments = adjustments.removing(from: before.adjustments, to: after.adjustments)
        e.mask = mask.removing(from: before.mask, to: after.mask)
        e.isAuto = pick(isAuto, before.isAuto, after.isAuto) // after the mask, which clears it
        return e
    }
}

private extension Mask {
    func removing(from before: Self, to after: Self) -> Self {
        guard self != after else { return before }
        // Strokes painted by this change go, and the later ones stay.
        guard case .brush(var strokes) = self, case .brush(let old) = before, case .brush(let new) = after, new.starts(with: old) else { return self }
        for stroke in new.dropFirst(old.count) { if let i = strokes.firstIndex(of: stroke) { strokes.remove(at: i) } }
        return .brush(strokes: strokes)
    }
}
