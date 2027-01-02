import AppKit

/// Edit ▸ Copy Edits and Paste Edits: the look, without this photo's crop or file. See docs/phases/phase-41.md.
struct CopiedEdits: Codable, Equatable {
    static let type = NSPasteboard.PasteboardType("com.photopus.edits")

    var globalAdjustments: LayerAdjustment
    var localEdits: [LocalEdit]
    var lensBlur: LensBlur
    var monochrome: Monochrome
    var vignette: Vignette

    init(_ state: EditDocumentState) {
        (globalAdjustments, localEdits, lensBlur, monochrome, vignette) = (state.globalAdjustments, state.localEdits, state.lensBlur, state.monochrome, state.vignette)
    }

    /// Onto `state`, whose crop, source and dynamic range stay. Checked like a file, because the pasteboard is anyone's.
    func pasted(onto state: EditDocumentState) -> EditDocumentState {
        var s = state
        s.globalAdjustments = globalAdjustments
        // New ids, so two windows never share one. Auto must not replace what was pasted.
        s.localEdits = localEdits.prefix(EditDocumentState.mostEdits).map { var e = $0; e.id = UUID(); e.isAuto = nil; return e }
        (s.lensBlur, s.monochrome, s.vignette) = (lensBlur, monochrome, vignette)
        return s.checked
    }

    func write(to pasteboard: NSPasteboard = .general) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: Self.type)
    }

    static func read(from pasteboard: NSPasteboard = .general) -> CopiedEdits? {
        pasteboard.data(forType: type).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
}

extension Editor {
    static let pasteName = "Paste Edits"

    func copyEdits(to pasteboard: NSPasteboard = .general) {
        guard photo != nil else { return }
        CopiedEdits(state).write(to: pasteboard)
    }

    func pasteEdits(from pasteboard: NSPasteboard = .general) {
        guard canEdit, painting == nil else { return }
        guard let copied = CopiedEdits.read(from: pasteboard) else { return showNote("No edits to paste") }
        change(Self.pasteName) { $0 = copied.pasted(onto: $0) }
    }
}
