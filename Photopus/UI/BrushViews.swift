import SwiftUI

/// The Mask section for a brush edit. These set the next stroke and never change painted ones.
struct BrushOptions: View {
    @Bindable var brush: BrushSettings

    var body: some View {
        Picker("Mode", selection: $brush.erases) {
            Text("Paint").tag(false)
            Text("Erase").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        slider("Size", $brush.size, BrushSettings.sizes, standard: 60)
        slider("Hardness", $brush.hardness, 0...100, standard: 50)
        slider("Brush Opacity", $brush.opacity, 0...100, standard: 100)
    }

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, standard: Double) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(name)
                Spacer()
                NumberField(value: value.wrappedValue, range: range, standard: standard) { value.wrappedValue = $0 }
            }
            .font(.callout)
            Slider(value: .init(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: range) { Text(name) }
                .labelsHidden()
                .controlSize(.small)
                .simultaneousGesture(TapGesture(count: 2).onEnded { value.wrappedValue = standard })
                .accessibilityLabel(name)
        }
        .contextMenu { Button("Reset \(name)") { value.wrappedValue = standard }.disabled(value.wrappedValue == standard) }
    }
}

/// The ring that follows the pointer. The system pointer is invisible meanwhile.
final class BrushRing: NSView {
    var brush = (size: 0.0, hardness: 0.0, erases: false) { didSet { if brush != oldValue { place() } } }
    var center = CGPoint.zero { didSet { if center != oldValue { place() } } }
    /// Smaller than this, the canvas shows a crosshair instead.
    static let smallest = 6.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func place() {
        // Room for the outline, and for a minus beside a small ring.
        let side = (brush.size + 48).rounded(.up)
        let new = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        if new.size == frame.size { setFrameOrigin(new.origin) } else { frame = new }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(), middle = CGPoint(x: bounds.midX, y: bounds.midY)
        func ring(_ size: Double) {
            path.appendOval(in: CGRect(x: middle.x - size / 2, y: middle.y - size / 2, width: size, height: size))
        }
        if brush.size >= Self.smallest {
            ring(brush.size)
            let inner = brush.size * brush.hardness / 100
            if inner >= 4, brush.size - inner >= 4 { ring(inner) }
        }
        // White on black shows on any photo.
        func stroke(_ path: NSBezierPath, _ width: Double) {
            path.lineCapStyle = .round
            NSColor.black.withAlphaComponent(0.6).setStroke()
            path.lineWidth = width + 2
            path.stroke()
            NSColor.white.setStroke()
            path.lineWidth = width
            path.stroke()
        }
        stroke(path, 1.25)
        if brush.erases {
            let p = brush.size >= 24 ? middle : CGPoint(x: middle.x + brush.size / 2 + 8, y: middle.y - brush.size / 2 - 4), minus = NSBezierPath()
            minus.move(to: CGPoint(x: p.x - 4, y: p.y))
            minus.line(to: CGPoint(x: p.x + 4, y: p.y))
            stroke(minus, 2)
        }
    }
}
