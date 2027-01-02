import SwiftUI

/// The toolbar's History button. Its popover lists every change. See docs/phases/phase-44.md.
struct HistoryButton: View {
    @Bindable var editor: Editor
    /// Clicking the button also closes an open popover, just before the click arrives. It must not open it again.
    @State private var closed = ContinuousClock.now - .seconds(1)

    var body: some View {
        Button("History", systemImage: "clock.arrow.circlepath") {
            if editor.historyPlace != nil { editor.historyPlace = nil } else if .now - closed > .seconds(0.3) { editor.historyPlace = .toolbar }
        }
        .help("History (⌥⌘Z)")
        .disabled(!editor.hasHistory)
        .popover(isPresented: editor.showsHistory(in: .toolbar), arrowEdge: .bottom) { HistoryView(editor: editor) }
        .onChange(of: editor.historyPlace) { old, new in if old != nil, new == nil { closed = .now } }
    }
}

/// Every change, the newest at the top. Pointing at one shows that moment on the big photo, and clicking goes there.
struct HistoryView: View {
    let editor: Editor

    /// Kept, because working out what each step changed is too much to repeat whenever the pointer moves.
    @State private var rows: [Editor.HistoryRow] = []
    /// The row under the pointer, or chosen with the arrow keys.
    @State private var pointed: Int?
    @State private var resting: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    private var position: Int { editor.undoSteps.count }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy, so the popover knows its height.
                VStack(spacing: 2) { ForEach(rows) { row($0) } }
                    .padding(8)
            }
            .frame(width: 300)
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                move(by: press.key == .upArrow ? -1 : 1)
                if let pointed { proxy.scrollTo(pointed) }
                return .handled
            }
            .onKeyPress(.return) {
                guard let pointed else { return .ignored }
                editor.go(toStep: pointed)
                return .handled
            }
            // The Mac's Delete key sends the second one.
            .onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}")]) { _ in
                guard let row = rows.first(where: { $0.end == pointed }) else { return .ignored }
                editor.remove(row)
                return .handled
            }
            .onChange(of: [editor.undoSteps.count, editor.redoSteps.count], initial: true) { rows = editor.historyRows }
            .task { proxy.scrollTo(position); isFocused = true }
        }
        .onHover { if !$0 { point(at: nil) } }
        .onDisappear { point(at: nil) }
        .accessibilityLabel("History")
    }

    private func row(_ row: Editor.HistoryRow) -> some View {
        let isCurrent = row.end == position, isUndone = row.end > position
        return HStack(spacing: 0) {
            Button { editor.go(toStep: row.end) } label: { label(row, isCurrent: isCurrent, isUndone: isUndone) }
                .buttonStyle(.plain)
                .focusable(false) // the list is one focus stop
                .accessibilityLabel([row.title, row.detail].compactMap(\.self).joined(separator: ", "))
                .accessibilityValue(isUndone ? "Undone" : "")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                .accessibilityActions { if row.canRemove { Button("Remove This Change") { editor.remove(row) } } }
            if pointed == row.end, row.end > 0, !isUndone {
                Button("Remove This Change", systemImage: "minus.circle") { editor.remove(row) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .focusable(false)
                    .frame(width: 28)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                    .opacity(row.canRemove ? 1 : 0.35)
                    .disabled(!row.canRemove)
                    .onHover { if $0 { point(at: row.end, removing: row) } else if pointed == row.end { point(at: row.end) } }
                    .help(row.canRemove ? "Remove this change and keep the later ones" : "Nothing of it is left to remove")
                    .accessibilityHidden(true) // the row has it as an action
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(isCurrent ? AnyShapeStyle(Color.accentColor) : pointed == row.end ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onHover { if $0 { point(at: row.end) } }
        .contextMenu { if row.end > 0, !isUndone { Button("Remove This Change") { editor.remove(row) }.disabled(!row.canRemove) } }
    }

    private func label(_ row: Editor.HistoryRow, isCurrent: Bool, isUndone: Bool) -> some View {

            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.callout)
                if let detail = row.detail {
                    Text(detail).font(.subheadline).monospacedDigit().foregroundStyle(isCurrent ? .primary : .secondary)
                }
            }
            .lineLimit(1)
            .opacity(isUndone ? 0.5 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(.rect)
    }

    /// Shows the moment after a short rest, so sweeping over the list doesn't flash every one.
    private func point(at step: Int?, removing row: Editor.HistoryRow? = nil) {
        pointed = step
        resting?.cancel()
        guard let step else { return editor.previewedStep = nil }
        resting = Task {
            try? await Task.sleep(for: .seconds(0.15))
            if !Task.isCancelled { (editor.previewedStep, editor.previewedRemoval) = (step, row?.canRemove == true ? row : nil) }
        }
    }

    private func move(by amount: Int) {
        guard let i = rows.firstIndex(where: { $0.end == pointed ?? position }), rows.indices.contains(i + amount) else { return }
        point(at: rows[i + amount].end)
    }
}
