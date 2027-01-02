import SwiftUI

/// The zoom level at the bottom left of the canvas, and a menu of common levels. See docs/phases/phase-33.md.
struct ZoomIndicator: View {
    let editor: Editor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let percent = Viewport.percent(editor.zoomScale), isFit = editor.viewport.zoom == nil
        Menu {
            // The keys are in the titles: as shortcuts here they would have two owners with the View menu.
            Button("Zoom to Fit (⌘9)") { editor.canvas?.zoomToFit() }
            Button("50%") { editor.canvas?.animateZoom(to: 0.5) }
            Button("Actual Size (⌘0)") { editor.canvas?.animateZoom(to: 1) }
            Button("200%") { editor.canvas?.animateZoom(to: 2) }
        } label: {
            // The padding is inside the label, so the whole capsule opens the menu.
            Text(isFit ? "Fit · \(percent)" : percent).monospacedDigit()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(.capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.callout)
        .glassEffect(.regular.interactive(), in: .capsule)
        .overlay { if contrast == .increased { Capsule().strokeBorder(.primary, lineWidth: 1) } }
        .padding(12)
        .help("Zoom")
        .accessibilityLabel("Zoom")
        .accessibilityValue(isFit ? "Fit, \(percent)" : percent)
    }
}
