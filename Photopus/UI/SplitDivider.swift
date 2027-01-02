import SwiftUI

/// Before & After's divider over the canvas, with its labels. The canvas draws the two sides. See docs/phases/phase-40.md.
struct SplitDivider: View {
    let editor: Editor
    let split: Double

    var body: some View {
        GeometryReader { space in
            let x = space.size.width * split
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(.white)
                    .frame(width: 1.5)
                    .shadow(color: .black.opacity(0.6), radius: 1.5)
                    .frame(width: 20)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .overlay {
                        Image(systemName: "arrow.left.and.right")
                            .font(.caption.weight(.semibold))
                            .frame(width: 24, height: 24)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .position(x: x, y: space.size.height / 2)
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("split")).onChanged { drag in
                        editor.split = min(max(drag.location.x / max(space.size.width, 1), 0.02), 0.98)
                    })
                    .accessibilityElement()
                    .accessibilityLabel("Before and After Divider")
                    .accessibilityValue(Text(split, format: .percent.precision(.fractionLength(0))))
                    .accessibilityAdjustableAction { direction in
                        editor.split = min(max(split + (direction == .increment ? 0.1 : -0.1), 0.02), 0.98)
                    }
                HStack(spacing: 24) {
                    label("Before")
                    label("After")
                }
                .fixedSize()
                // Kept on screen when the divider is near an edge.
                .position(x: min(max(x, 70), max(space.size.width - 70, 70)), y: 64)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .coordinateSpace(.named("split"))
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .glassEffect(.regular, in: .capsule)
    }
}
