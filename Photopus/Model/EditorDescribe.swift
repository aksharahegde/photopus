import SwiftUI

/// Image ▸ Describe an Edit. See docs/phases/phase-31.md.
extension Editor {
    /// Not in Crop, as Auto, so a crop in progress is never left half done.
    var canDescribe: Bool { canEdit && !isDescribing && tab != .crop }

    func describe(_ request: String) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canDescribe, let photo else { return }
        guard !request.isEmpty else { return showNote(Self.nothingToDo) }
        isDescribing = true
        Task {
            defer { isDescribing = false }
            let moves: [DescribedEdit.Move]
            do { moves = try await DescribedEdit.ask(request) } catch { return showNote("Apple Intelligence couldn't do that.") }
            // Which parts the photo has is only known once they have been looked for, and only the named ones are.
            let named = moves.compactMap(\.part.mask)
            let hasSubject = named.contains(where: \.needsSubject) ? await photo.subject.find(in: photo) : false
            let hasAreas = named.contains(where: \.needsAreas) ? await photo.areas.find(in: photo) : false
            let hasParts = named.contains(where: \.needsParts) ? await photo.areas.findParts(in: photo) : false
            while self.photo === photo, isDragging || painting != nil { try? await Task.sleep(for: .milliseconds(50)) }
            guard self.photo === photo else { return }
            applyDescribed(moves) { mask in
                mask.needsSubject ? hasSubject : (mask.needsParts ? hasParts : hasAreas) && photo.areas.share(mask) > 0
            }
        }
    }

    /// On the edits as they are now, as one step.
    func applyDescribed(_ moves: [DescribedEdit.Move], has: (Mask) -> Bool) {
        guard canEdit else { return }
        let result = DescribedEdit.apply(moves, to: state, has: has)
        guard result.state != state else { return showNote(result.note.isEmpty ? Self.nothingToDo : result.note) }
        tab = .adjust
        change(Self.describeName) { $0 = result.state }
        selection = result.selection
        showNote(result.note)
    }

    static let describeName = "Describe Edit"

    /// A short line over the photo that fades, like "Nothing to change".
    func showNote(_ text: String) {
        noteTask?.cancel()
        note = text
        AccessibilityNotification.Announcement(text).post()
        noteTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { note = nil }
        }
    }
}
