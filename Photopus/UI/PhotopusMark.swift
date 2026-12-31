import SwiftUI

/// The octopus from the app icon. Its iris can open.
struct PhotopusMark: View {
    var width: CGFloat
    var isOpen = false

    /// The part of the icon's 1024-point drawing that `OctopusBody.svg` shows.
    private static let frame = CGRect(x: 60, y: 150, width: 904, height: 760)
    private static let lens = CGPoint(x: 512, y: 432), lensRadius = 175.0
    private static let body = Bundle.main.image(forResource: "OctopusBody") ?? NSImage()

    var body: some View {
        let scale = width / Self.frame.width
        Image(nsImage: Self.body)
            .resizable()
            .frame(width: width, height: Self.frame.height * scale)
            .overlay {
                ZStack {
                    ForEach(0..<6) { i in
                        IrisBlade()
                            // Along the blade's own direction, out of the lens.
                            .offset(x: isOpen ? 48 * scale : 0, y: isOpen ? 39 * scale : 0)
                            .rotationEffect(.degrees(60 * Double(i)))
                    }
                }
                .foregroundStyle(Color(.displayP3, red: 0.10, green: 0.12, blue: 0.28))
                .frame(width: 2 * Self.lensRadius * scale, height: 2 * Self.lensRadius * scale)
                .clipShape(.circle)
                .position(x: (Self.lens.x - Self.frame.minX) * scale, y: (Self.lens.y - Self.frame.minY) * scale)
            }
            .accessibilityHidden(true)
    }
}

/// The first of the icon's six blades. The others are the same one, turned.
struct IrisBlade: Shape {
    /// From `iris.svg`, measured from the middle of the lens.
    static let points: [(x: Double, y: Double)] = [
        (73.2, 7.9), (133.2, 111.7), (126.1, 120.0), (118.5, 127.8), (110.4, 135.1), (101.9, 141.8), (92.9, 148.0), (83.6, 153.5), (73.9, 158.4),
        (63.9, 162.7), (53.6, 166.4), (43.1, 169.3), (32.5, 171.6), (21.7, 173.1), (10.9, 174.0), (0, 174.1), (-10.8, 173.5), (-21.6, 172.3), (38.3, 68.4),
    ]

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 350
        return Path { path in
            path.addLines(Self.points.map { CGPoint(x: rect.midX + $0.x * scale, y: rect.midY + $0.y * scale) })
            path.closeSubpath()
        }
    }
}
