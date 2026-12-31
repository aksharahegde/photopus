import SwiftUI

@main
struct PhotopusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup(for: URL.self) { $url in
            EditorWindow(url: url)
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { FileCommands() }
            CommandGroup(replacing: .undoRedo) { UndoCommands() }
            CommandGroup(replacing: .importExport) { ExportCommand() }
            CommandGroup(before: .toolbar) { ViewCommands() }
            CommandMenu("Image") { ImageCommands() }
            ToolbarCommands()
            InspectorCommands()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) { Sidecar.waitForSaves() }
}

private struct FileCommands: View {
    @FocusedValue(\.editor) private var editor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open…") { PhotoOpener.choose(from: editor, openWindow) }.keyboardShortcut("o")
        // Reading the photo refreshes this list after each one opens.
        let _ = editor?.photo
        let recent = NSDocumentController.shared.recentDocumentURLs
        Menu("Open Recent") {
            ForEach(recent, id: \.self) { url in
                Button(url.lastPathComponent) { PhotoOpener.open([url], from: editor, openWindow) }
            }
            Divider()
            Button("Clear Menu") { NSDocumentController.shared.clearRecentDocuments(nil) }.disabled(recent.isEmpty)
        }
    }
}

private struct UndoCommands: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Button("Undo" + (editor?.undoSteps.last.map { " " + $0.name } ?? "")) {
            if !forwardToText("undo:") { editor?.undo() }
        }
        .keyboardShortcut("z")
        .disabled(editor?.undoSteps.isEmpty != false)
        Button("Redo" + (editor?.redoSteps.last.map { " " + $0.name } ?? "")) {
            if !forwardToText("redo:") { editor?.redo() }
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .disabled(editor?.redoSteps.isEmpty != false)
    }

    /// While a number is being typed, undo belongs to the text.
    private func forwardToText(_ action: String) -> Bool {
        NSApp.keyWindow?.firstResponder is NSText && NSApp.sendAction(Selector((action)), to: nil, from: nil)
    }
}

private struct ExportCommand: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Button("Export…") { if let editor { PhotoOpener.export(editor) } }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(editor?.photo == nil || editor?.isExporting == true)
    }
}

private struct ImageCommands: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Button("Revert to Original") { editor?.askToRevert() }
            .disabled(editor?.canEdit != true || editor?.isEdited != true)
    }
}

private struct ViewCommands: View {
    @FocusedValue(\.editor) private var editor

    var body: some View {
        Group {
            Toggle("Show Original", isOn: bind(\.showsOriginal))
            Toggle("Show HDR Overlay", isOn: bind(\.showsHDROverlay)).keyboardShortcut("h", modifiers: []).disabled(editor?.isHDR != true)
            Toggle("Preview in SDR", isOn: bind(\.previewsSDR)).disabled(editor?.isHDR != true)
            Divider()
            Button("Zoom In") { editor?.canvas?.zoom(by: 1.5) }.keyboardShortcut("+")
            Button("Zoom Out") { editor?.canvas?.zoom(by: 1 / 1.5) }.keyboardShortcut("-")
            Button("Actual Size") { editor?.canvas?.animateZoom(to: 1) }.keyboardShortcut("0")
            Button("Zoom to Fit") { editor?.canvas?.zoomToFit() }.keyboardShortcut("9")
            Button("Fit or 100%") { editor?.canvas?.toggleFit() }.keyboardShortcut("z", modifiers: [])
            Divider()
        }
        .disabled(editor?.photo == nil)
    }

    private func bind(_ path: ReferenceWritableKeyPath<Editor, Bool>) -> Binding<Bool> {
        Binding(get: { editor?[keyPath: path] ?? false }, set: { editor?[keyPath: path] = $0 })
    }
}
