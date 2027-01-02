import SwiftUI
import UniformTypeIdentifiers

/// The list at the top of the Adjust tab. Built by hand, because a system list does not work inside a grouped form.
struct EditList: View {
    @Bindable var editor: Editor

    @State private var renaming: UUID?
    @State private var dragged: UUID?
    @State private var dropTarget: UUID?
    @FocusState private var isFocused: Bool

    private static let rowHeight = 28.0

    var body: some View {
        VStack(spacing: 10) {
            rows
            if editor.outline.edits.isEmpty { Suggestions(editor: editor) }
            if let id = editor.selectedID {
                AdjustmentSlider(name: "Opacity", value: \.[edit: id].opacityPercent, range: 0...100, standard: 100, editor: editor)
                if let mask = editor.selectedMask, editor.search(for: mask) == .missing {
                    Label("No \(mask.wanted) found. Try a brush or gradient instead.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private var rows: some View {
        let list = VStack(spacing: 0) {
            row(nil)
            ForEach(editor.outline.edits) { row($0) }
        }
        Group {
            if editor.outline.edits.count > 5 {
                ScrollViewReader { proxy in
                    ScrollView { list }
                        .frame(height: Self.rowHeight * 6)
                        .onChange(of: editor.selectedID) { _, id in proxy.scrollTo(id) }
                }
            } else {
                list
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.upArrow) { step(-1) }
        .onKeyPress(.downArrow) { step(1) }
        .onKeyPress(.return) {
            renaming = editor.selectedID
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Edits")
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        let ids = [nil] + editor.state.localEdits.map { Optional($0.id) }
        let i = (ids.firstIndex(of: editor.selectedID) ?? 0) + offset
        if ids.indices.contains(i) { editor.selectedID = ids[i] }
        return .handled
    }

    @ViewBuilder private func row(_ edit: Outline.Edit?) -> some View {
        let isSelected = editor.selectedID == edit?.id, isOn = edit?.isEnabled ?? true
        let content = HStack(spacing: 8) {
            Image(systemName: edit?.mask.symbol ?? "photo").frame(width: 18).accessibilityHidden(true)
            if let edit, renaming == edit.id {
                NameField(name: edit.name) { new in
                    if let new { editor.renameEdit(edit.id, to: new) }
                    renaming = nil
                    isFocused = true
                }
            } else {
                Text(edit?.name ?? "Global").lineLimit(1)
            }
            Spacer(minLength: 0)
            if let edit { trailing(edit) }
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background { if isSelected { RoundedRectangle(cornerRadius: 6).fill(Color.accentColor) } }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { renaming = edit?.id })
        .simultaneousGesture(TapGesture().onEnded {
            editor.selectedID = edit?.id
            if renaming == nil { isFocused = true }
        })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(isOn ? "" : "Off")

        if let edit {
            content
                .id(edit.id)
                .contextMenu { menu(edit) }
                .accessibilityAction(named: isOn ? "Turn Off" : "Turn On") { editor.toggleEdit(edit.id) }
                .accessibilityAction(named: "Move Up") { editor.moveEdit(edit.id, by: -1) }
                .accessibilityAction(named: "Move Down") { editor.moveEdit(edit.id, by: 1) }
                .accessibilityAction(named: "Delete") { editor.deleteEdit(edit.id) }
                .overlay(alignment: movesDown(to: edit.id) ? .bottom : .top) {
                    if dropTarget == edit.id, dragged != edit.id { Capsule().fill(Color.accentColor).frame(height: 2) }
                }
                .onDrag {
                    dragged = edit.id
                    return NSItemProvider(object: edit.id.uuidString as NSString)
                }
                .onDrop(of: [.text], delegate: RowDrop(target: edit.id, dragged: $dragged, dropTarget: $dropTarget) { id in
                    if let i = editor.state.localEdits.firstIndex(where: { $0.id == edit.id }) { editor.moveEdit(id, to: i) }
                })
        } else {
            content.contextMenu { Button("Reset") { editor.resetEdit(nil) }.disabled(editor.outline.globalChanged.isEmpty) }
        }
    }

    private func movesDown(to target: UUID) -> Bool {
        let ids = editor.outline.edits.map(\.id)
        guard let dragged, let from = ids.firstIndex(of: dragged), let to = ids.firstIndex(of: target) else { return false }
        return from < to
    }

    @ViewBuilder private func trailing(_ edit: Outline.Edit) -> some View {
        let search = editor.search(for: edit.mask)
        if search == .finding {
            ProgressView().controlSize(.small).accessibilityLabel("Finding the \(edit.mask.wanted)")
        } else {
            if search == .missing {
                Image(systemName: "exclamationmark.triangle").accessibilityLabel("No \(edit.mask.wanted) found")
            }
            Button(edit.isEnabled ? "Turn Off" : "Turn On", systemImage: edit.isEnabled ? "eye" : "eye.slash") { editor.toggleEdit(edit.id) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(edit.isEnabled ? "Turn Off" : "Turn On")
        }
    }

    @ViewBuilder private func menu(_ edit: Outline.Edit) -> some View {
        Button("Rename") { renaming = edit.id }
        Button("Duplicate") { editor.duplicateEdit(edit.id) }
        Button(edit.isEnabled ? "Turn Off" : "Turn On") { editor.toggleEdit(edit.id) }
        Button("Reset") { editor.resetEdit(edit.id) }.disabled(edit.changed.isEmpty)
        Divider()
        Button("Delete", role: .destructive) { editor.deleteEdit(edit.id) }
    }
}

/// The Add menu, shared by the list's header and the Image menu.
struct AddEditItems: View {
    let editor: Editor?
    /// Only the menu bar's copy, or one key would have two owners.
    var hasShortcut = false

    var body: some View {
        item(.subject)
        item(.background)
        item(.sky)
        item(.water)
        item(.plants)
        item(.buildings)
        item(.ground)
        if hasShortcut { item(.newBrush).keyboardShortcut("b", modifiers: []) } else { item(.newBrush) }
        item(.newLinear)
        item(.newRadial)
    }

    private func item(_ mask: Mask) -> some View {
        let isMissing = editor?.search(for: mask) == .missing
        // A dimmed menu item can't say why, and menus show no tooltips.
        return Button(isMissing ? "\(mask.title) (None Found)" : mask.title, systemImage: mask.symbol) { editor?.addEdit(mask) }
            .disabled(isMissing)
    }
}

/// Under a list that holds only Global: the local edits most photos can use. See docs/phases/phase-38.md.
private struct Suggestions: View {
    let editor: Editor

    private static let masks: [(Mask, String)] = [(.subject, "Subject"), (.background, "Background"), (.sky, "Sky"),
                                                  (.newBrush, "Brush"), (.newLinear, "Linear"), (.newRadial, "Radial")]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Change just one part of the photo:").font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(Self.masks, id: \.1) { mask, name in
                    let isMissing = editor.search(for: mask) == .missing
                    Button { editor.addEdit(mask) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: mask.symbol).frame(height: 16)
                            Text(name).font(.caption).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isMissing)
                    .help(isMissing ? "No \(mask.wanted) found in this photo" : "Add a \(mask.title) edit")
                    .accessibilityLabel("Add \(mask.title)")
                }
            }
        }
    }
}

/// Return or clicking away keeps the name. Esc gives nil.
private struct NameField: View {
    @State var name: String
    let done: (String?) -> Void
    @FocusState private var isFocused: Bool
    @State private var isDone = false

    var body: some View {
        TextField("Name", text: $name)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit { finish(name) }
            .onExitCommand { finish(nil) }
            .onChange(of: isFocused) { if !isFocused { finish(name) } }
    }

    private func finish(_ result: String?) {
        guard !isDone else { return }
        isDone = true
        done(result)
    }
}

private struct RowDrop: DropDelegate {
    let target: UUID
    @Binding var dragged: UUID?
    @Binding var dropTarget: UUID?
    let move: (UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragged != nil }
    func dropEntered(info: DropInfo) { dropTarget = target }
    func dropExited(info: DropInfo) { if dropTarget == target { dropTarget = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragged = nil; dropTarget = nil }
        guard let dragged else { return false }
        move(dragged)
        return true
    }
}
