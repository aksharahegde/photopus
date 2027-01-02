import SwiftUI

struct EditorToolbar: CustomizableToolbarContent {
    @Bindable var editor: Editor
    @Binding var showsInspector: Bool

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "tab", placement: .principal) {
            Picker("Tool", selection: $editor.tab) {
                Text("Adjust").tag(Editor.Tab.adjust)
                Text("Effects").tag(Editor.Tab.effects)
                Text("Crop").tag(Editor.Tab.crop)
            }
            .pickerStyle(.segmented)
            .help("Adjust (A), Effects (E) or Crop (C)")
            .disabled(editor.photo == nil)
        }.hidden(editor.photo == nil)
        ToolbarItem(id: "undo", placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { editor.undo() }
                .help((editor.undoSteps.last.map { "Undo \($0.name)" } ?? "Undo") + " (⌘Z)")
                .disabled(!editor.canEdit || editor.undoSteps.isEmpty)
        }.hidden(editor.photo == nil)
        ToolbarItem(id: "redo", placement: .primaryAction) {
            Button("Redo", systemImage: "arrow.uturn.forward") { editor.redo() }
                .help((editor.redoSteps.last.map { "Redo \($0.name)" } ?? "Redo") + " (⇧⌘Z)")
                .disabled(!editor.canEdit || editor.redoSteps.isEmpty)
        }.hidden(editor.photo == nil)
        ToolbarItem(id: "history", placement: .primaryAction) { HistoryButton(editor: editor) }.hidden(editor.photo == nil)
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(id: "auto", placement: .primaryAction) {
            Button { editor.auto() } label: {
                // The symbol keeps its place, so the toolbar does not move.
                Label("Auto", systemImage: "wand.and.stars").opacity(editor.isFindingAuto ? 0 : 1)
                    .overlay { if editor.isFindingAuto { ProgressView().controlSize(.small) } }
            }
            .help("Edit the photo automatically")
            .accessibilityLabel("Auto")
            .accessibilityValue(editor.isFindingAuto ? "Working" : "")
            .disabled(!editor.canAuto)
        }.hidden(editor.photo == nil)
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(id: "original", placement: .primaryAction) {
            Toggle("Before & After", systemImage: "square.split.2x1", isOn: editor.showsSplit)
                .help("Compare before and after (Y). Hold M for the whole original")
                .disabled(editor.photo == nil || editor.tab == .crop)
        }.hidden(editor.photo == nil)
        ToolbarItem(id: "view", placement: .primaryAction) {
            Menu("View Options", systemImage: "eye") { ViewToggles(editor: editor) }
                .help("View Options")
                .disabled(editor.photo == nil)
        }.hidden(editor.photo == nil)
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(id: "export", placement: .primaryAction) {
            Button("Export…", systemImage: "square.and.arrow.up") { editor.showsExport = true }
                .help("Export (⇧⌘E)")
                .disabled(editor.photo == nil || editor.isExporting)
        }.hidden(editor.photo == nil)
        ToolbarItem(id: "share", placement: .primaryAction) {
            if let shared = editor.shared {
                ShareLink(item: shared, preview: SharePreview(shared.name + ".jpg")) {
                    Label("Share", systemImage: "square.and.arrow.up.on.square")
                }
                .help("Share a JPEG of the edited photo, without its location")
                .disabled(!editor.canEdit)
            } else {
                // Never empty: macOS keeps the toolbars of all windows in step, and would add an item that comes and goes twice, which crashes.
                Button("Share", systemImage: "square.and.arrow.up.on.square") {}.disabled(true)
            }
        }.hidden(editor.photo == nil)
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(id: "inspector", placement: .primaryAction) {
            Button("Inspector", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                .help(showsInspector ? "Hide Inspector" : "Show Inspector")
                .disabled(editor.photo == nil)
        }.hidden(editor.photo == nil)
        extras
    }

    /// Only shown if the user adds them with Customize Toolbar.
    @ToolbarContentBuilder private var extras: some CustomizableToolbarContent {
        ToolbarItem(id: "zoom", placement: .primaryAction) {
            Button("Fit or 100%", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { editor.canvas?.toggleFit() }.help("Fit or 100%")
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "revert", placement: .primaryAction) {
            Button("Revert to Original", systemImage: "arrow.counterclockwise") { editor.askToRevert() }
                .help("Revert to Original")
                .disabled(!editor.canEdit || !editor.isEdited)
        }.defaultCustomization(.hidden)
    }
}

/// Shared by the toolbar menu and the View menu.
struct ViewToggles: View {
    @Bindable var editor: Editor

    var body: some View {
        Toggle("Show Mask", isOn: $editor.showsMask).disabled(editor.shownID == nil)
        Toggle("Show Clipping", isOn: $editor.showsClipping)
        Toggle("Show HDR Overlay", isOn: $editor.showsHDROverlay).disabled(!editor.isHDR)
        Toggle("Preview in SDR", isOn: $editor.previewsSDR).disabled(!editor.isHDR)
    }
}

extension Editor {
    /// For the Before & After toggles. It starts in the middle.
    var showsSplit: Binding<Bool> {
        Binding(get: { self.split != nil }, set: { self.split = $0 ? 0.5 : nil })
    }

    func askToRevert() {
        notice = Notice(title: "Revert to the original photo?", text: "You can undo this until you quit Photopus.", choice: .revert)
    }
}
