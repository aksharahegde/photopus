import SwiftUI

/// "Exported …" with Show in Finder, at the bottom of the canvas for a few seconds after an export. See docs/phases/phase-36.md.
struct ExportedBar: View {
    let editor: Editor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if let url = editor.exported {
                HStack(spacing: 10) {
                    Label("Exported “\(url.lastPathComponent)”", systemImage: "checkmark.circle.fill")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        editor.exported = nil
                    }
                }
                .font(.callout)
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                .overlay { if contrast == .increased { Capsule().strokeBorder(.primary, lineWidth: 1) } }
                .frame(maxWidth: 480)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: editor.exported)
    }
}
