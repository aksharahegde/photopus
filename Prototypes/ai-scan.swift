// Runs Scan with AI's real prompt (Photopus/AI/AIScan.swift) on photos, through the app's own AIClient, and records
// each answer, its time, and the photo with the boxes drawn. Measures what docs/phases/phase-29.md asks before building.
// Build: swiftc -O -parse-as-library Prototypes/ai-scan.swift Photopus/AI/AIScan.swift Photopus/AI/AIClient.swift Photopus/AI/AIProvider.swift -o X
// Run:   X <out folder> <model>[,<model>…] <photos…>        (Ollama at localhost:11434)
import AppKit
import Foundation
import ImageIO

@main struct Scan {
    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let args = CommandLine.arguments, out = URL(filePath: args[1])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for model in args[2].split(separator: ",").map(String.init) {
            let client = AIClient(provider: AIProvider(kind: .ollama, url: AIProvider.Kind.ollama.url, model: model), key: nil, timeout: .seconds(600))
            for path in args[3...] {
                let url = URL(filePath: path), name = url.deletingPathExtension().lastPathComponent
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary) else { continue }
                let clock = ContinuousClock(), start = clock.now
                var line = "\(model) \(name)"
                do {
                    let data = try await client.ask(AIScan.prompt, about: image)
                    let seconds = (clock.now - start).components.seconds
                    try data.write(to: out.appending(path: "\(model)-\(name).json"))
                    guard let scan = AIScan.read(data) else { print("\(line) \(seconds)s UNREADABLE"); continue }
                    let kinds = scan.parts.map { "\($0.kind.rawValue):\($0.name)" }.joined(separator: ", ")
                    line += " \(seconds)s sky \(f(scan.sky)) water \(f(scan.water)) kind \(scan.photoKind.map { "\($0.value.rawValue) \(f($0.confidence))" } ?? "-")"
                    line += " skyKind \(scan.skyKind.map { "\($0.value.rawValue) \(f($0.confidence))" } ?? "-")"
                    line += " scenes \(scan.scenes.filter { $0.value >= 0.3 }.map { "\($0.key.rawValue) \(f($0.value))" }.sorted())"
                    print(line + "\n    parts [\(kinds)]")
                    draw(scan, on: image, to: out.appending(path: "\(model)-\(name).jpg"))
                } catch {
                    print("\(line) \((clock.now - start).components.seconds)s FAILED \(error.localizedDescription)")
                }
            }
        }
    }

    static func f(_ x: Double?) -> String { x.map { String(format: "%.2f", $0) } ?? "-" }

    static func draw(_ scan: AIScan, on image: CGImage, to url: URL) {
        let w = 1024, h = Int(Double(image.height) * 1024 / Double(image.width))
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let colours: [AIScan.PartKind: NSColor] = [.sky: .cyan, .water: .blue, .plants: .green, .ground: .brown, .buildings: .orange, .people: .magenta, .other: .yellow]
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for part in scan.parts {
            let r = CGRect(x: part.box.minX * Double(w), y: part.box.minY * Double(h), width: part.box.width * Double(w), height: part.box.height * Double(h))
            context.setStrokeColor(colours[part.kind]!.cgColor)
            context.setLineWidth(part.kind == .sky || part.kind == .water ? 5 : 2)
            context.stroke(r.insetBy(dx: 2, dy: 2))
            NSAttributedString(string: part.name, attributes: [.font: NSFont.boldSystemFont(ofSize: 18), .foregroundColor: colours[part.kind]!])
                .draw(at: CGPoint(x: r.minX + 6, y: r.maxY - 26))
        }
        let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
        try? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: url)
    }
}
