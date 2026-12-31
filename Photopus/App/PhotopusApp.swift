import SwiftUI

@main
struct PhotopusApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { OpenCommand() }
        }
    }
}

/// Minimal shell for Phase 2: open a photo and look at it. Phase 3 replaces it.
struct ContentView: View {
    @State private var photo: Photo?
    @State private var state = EditDocumentState()
    @State private var isOpening = false
    @State private var failure: String?

    var body: some View {
        CanvasView(photo: photo, state: state)
            .frame(minWidth: 900, minHeight: 600)
            .preferredColorScheme(.dark)
            .navigationTitle(photo?.url.lastPathComponent ?? "Photopus")
            .focusedSceneValue(\.isOpening, $isOpening)
            .fileImporter(isPresented: $isOpening, allowedContentTypes: [.image]) { result in
                if case .success(let url) = result { open(url) }
            }
            .onOpenURL(perform: open)
            .alert(failure ?? "", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } })) {}
    }

    private func open(_ url: URL) {
        Task {
            do {
                let opened = try await Task.detached {
                    let photo = try Photo(url: url)
                    var state = EditDocumentState()
                    state.dynamicRange = photo.isHDR ? .hdr : .sdr
                    _ = photo.proxy(for: state)
                    return (photo, state)
                }.value
                (photo, state) = opened
            } catch {
                failure = "“\(url.lastPathComponent)” can’t be opened."
            }
        }
    }
}

private struct OpenCommand: View {
    @FocusedBinding(\.isOpening) private var isOpening

    var body: some View {
        Button("Open…") { isOpening = true }
            .keyboardShortcut("o")
            .disabled(isOpening == nil)
    }
}

extension FocusedValues {
    @Entry var isOpening: Binding<Bool>?
}
