import SwiftUI

/// Red, green and blue levels of the finished photo, with a triangle at each end that lights when pixels are clipped.
/// Measured only while it is on screen. See docs/phases/phase-43.md.
struct HistogramView: View {
    static let key = "showsHistogram"
    @Bindable var editor: Editor

    var body: some View {
        let histogram = editor.histogram
        Canvas { context, size in
            guard let histogram else { return }
            // Scaled to the tallest level inside the ends, so a clipped spike doesn't flatten the rest.
            let inner = [histogram.red, histogram.green, histogram.blue].map { $0.dropFirst().dropLast().max() ?? 0 }
            let top = max(inner.max() ?? 0, 1e-6)
            context.blendMode = .screen
            for (levels, color) in [(histogram.red, Color.red), (histogram.green, .green), (histogram.blue, .blue)] {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, level) in levels.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(Histogram.bins - 1), h = min(CGFloat(level / top), 1) * size.height
                    path.addLine(to: CGPoint(x: x, y: size.height - h))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(color.opacity(0.75)))
            }
        }
        .background(.black.opacity(0.35), in: .rect(cornerRadius: 6))
        .overlay(alignment: .topLeading) { end(isClipped: histogram?.clipsShadows == true, color: .blue, isLeft: true) }
        .overlay(alignment: .topTrailing) { end(isClipped: histogram?.clipsHighlights == true, color: .red, isLeft: false) }
        .frame(height: 64)
        .onAppear { editor.wantsHistogram = true }
        .onDisappear { editor.wantsHistogram = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Histogram")
        .accessibilityValue(summary(histogram))
    }

    private func end(isClipped: Bool, color: Color, isLeft: Bool) -> some View {
        Button { editor.showsClipping.toggle() } label: {
            Image(systemName: isLeft ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill")
                .font(.system(size: 8))
                .foregroundStyle(isClipped ? AnyShapeStyle(color) : AnyShapeStyle(.tertiary))
                .padding(4)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isLeft ? (isClipped ? "Some pixels are pure black. Click to show them" : "No pixels are pure black")
                     : (isClipped ? "Some pixels are pure white. Click to show them" : "No pixels are pure white"))
        .accessibilityLabel(isLeft ? "Shadow Clipping" : "Highlight Clipping")
        .accessibilityValue(isClipped ? "Clipped" : "None")
    }

    private func summary(_ h: Histogram?) -> String {
        guard let h else { return "Measuring" }
        switch (h.clipsShadows, h.clipsHighlights) {
        case (true, true): return "Pure black and pure white pixels"
        case (true, false): return "Pure black pixels"
        case (false, true): return "Pure white pixels"
        case (false, false): return "Nothing clipped"
        }
    }
}
