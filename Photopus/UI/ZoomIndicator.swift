import SwiftUI

/// The zoom level at the bottom left of the canvas, and a menu of common levels. See docs/phases/phase-33.md.
struct ZoomIndicator: View {
    let editor: Editor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let percent = Viewport.percent(editor.zoomScale), isFit = editor.viewport.zoom == nil
        Menu {
            Button("Zoom to Fit") { editor.canvas?.zoomToFit() }
            Button("50%") { editor.canvas?.animateZoom(to: 0.5) }
            Button("Actual Size") { editor.canvas?.animateZoom(to: 1) }
            Button("200%") { editor.canvas?.animateZoom(to: 2) }
        } label: {
            Text(isFit ? "Fit · \(percent)" : percent).monospacedDigit()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .overlay { if contrast == .increased { Capsule().strokeBorder(.primary, lineWidth: 1) } }
        .padding(12)
        .help("Zoom")
        .accessibilityLabel("Zoom")
        .accessibilityValue(isFit ? "Fit, \(percent)" : percent)
    }
}
