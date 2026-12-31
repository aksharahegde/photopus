import CoreImage
import zlib

/// Writes PNG on all processor cores. macOS uses one, which takes ten times as long for the same file size.
enum PNG {
    /// Rows per strip. Each strip is compressed on its own.
    private static let rows = 64

    /// Nil when the picture cannot be written this way. Then macOS has to do it.
    static func data(_ image: CIImage, _ space: CGColorSpace) -> Data? {
        // macOS writes the header, colour profile and metadata, by way of a picture of one pixel.
        let pixel = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1)).settingProperties(image.properties)
        let width = Int(image.extent.width), height = Int(image.extent.height), stride = width * 4
        guard width > 0, height > 0, let small = Renderer.shared.export.pngRepresentation(of: pixel, format: .RGBX8, colorSpace: space),
              var chunks = chunks(small), let header = chunks.first, header.type == "IHDR", header.body.count == 13,
              header.body.suffix(5) == Data([8, 2, 0, 0, 0]), // 8-bit RGB, not interlaced
              let bytes = NSMutableData(length: stride * height) else { return nil }
        Renderer.shared.export.render(image, toBitmap: bytes.mutableBytes, rowBytes: stride, bounds: image.extent, format: .RGBA8, colorSpace: space)
        guard let strips = compress(bytes.bytes.assumingMemoryBound(to: UInt8.self), width, height) else { return nil }
        chunks[0].body.replaceSubrange(0..<8, with: big(UInt32(width)) + big(UInt32(height)))
        // The metadata repeats the size, in the fields 0xA002 and 0xA003: one 32-bit number each.
        if let i = chunks.firstIndex(where: { $0.type == "eXIf" }) {
            for (tag, value) in [(UInt8(2), width), (3, height)] {
                if let field = chunks[i].body.range(of: Data([0xA0, tag, 0, 4, 0, 0, 0, 1])) { chunks[i].body.replaceSubrange(field.upperBound..<field.upperBound + 4, with: big(UInt32(value))) }
            }
        }

        var file = Data(small.prefix(8))
        func add(_ type: String, _ body: Data) {
            let content = Data(type.utf8) + body
            file += big(UInt32(body.count)) + content + big(content.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count))) })
        }
        for chunk in chunks where chunk.type != "IDAT" {
            if chunk.type == "IEND" { strips.forEach { add("IDAT", $0) } }
            add(chunk.type, chunk.body)
        }
        return file
    }

    private static func big(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

    private static func chunks(_ file: Data) -> [(type: String, body: Data)]? {
        var at = 8, result: [(String, Data)] = []
        while at + 12 <= file.count {
            let length = file[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            guard at + 12 + length <= file.count else { return nil }
            result.append((String(decoding: file[at + 4..<at + 8], as: UTF8.self), Data(file[at + 8..<at + 8 + length])))
            at += 12 + length
        }
        return result.last?.0 == "IEND" ? result : nil
    }

    /// One stream in pieces that can be joined, because every piece ends on a whole byte.
    private static func compress(_ pixels: UnsafePointer<UInt8>, _ width: Int, _ height: Int) -> [Data]? {
        let count = (height + rows - 1) / rows, line = width * 3 + 1
        var results = [(data: Data, sum: UInt)?](repeating: nil, count: count)
        results.withUnsafeMutableBufferPointer { results in
            nonisolated(unsafe) let results = results, pixels = pixels // each strip writes only its own place
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let first = i * rows, last = min(height, first + rows), size = line * (last - first)
                let filtered = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
                defer { filtered.deallocate() }
                for y in first..<last { filter(pixels + y * width * 4, above: y > 0 ? pixels + (y - 1) * width * 4 : nil, width, into: filtered + (y - first) * line) }

                var stream = z_stream()
                // The fastest level. Slower ones save at most 15%.
                guard deflateInit2_(&stream, 1, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return }
                defer { deflateEnd(&stream) }
                var out = Data(count: Int(deflateBound(&stream, UInt(size))) + 16)
                let isLast = i == count - 1
                let status = out.withUnsafeMutableBytes { out in
                    (stream.next_in, stream.avail_in) = (filtered, UInt32(size))
                    (stream.next_out, stream.avail_out) = (out.bindMemory(to: UInt8.self).baseAddress, UInt32(out.count))
                    return deflate(&stream, isLast ? Z_FINISH : Z_SYNC_FLUSH)
                }
                guard status == (isLast ? Z_STREAM_END : Z_OK), stream.avail_in == 0, stream.avail_out > 0 else { return }
                results[i] = (out.prefix(Int(stream.total_out)), adler32(1, filtered, UInt32(size)))
            }
        }
        let strips = results.compactMap { $0 }
        guard strips.count == count else { return nil }
        var sum = strips[0].sum
        for (i, strip) in strips.enumerated().dropFirst() { sum = adler32_combine(sum, strip.sum, line * (min(height, (i + 1) * rows) - i * rows)) }
        var pieces = strips.map(\.data)
        pieces[0] = Data([0x78, 0x01]) + pieces[0]
        pieces[count - 1] += big(UInt32(sum))
        return pieces
    }

    /// PNG's "Paeth" filter: stores how far each value is from the best guess of its neighbours. Drops alpha.
    private static func filter(_ row: UnsafePointer<UInt8>, above: UnsafePointer<UInt8>?, _ width: Int, into out: UnsafeMutablePointer<UInt8>) {
        out[0] = 4
        for x in 0..<width {
            for c in 0..<3 {
                let i = x * 4 + c
                let left = x > 0 ? Int(row[i - 4]) : 0, up = above.map { Int($0[i]) } ?? 0, corner = x > 0 ? above.map { Int($0[i - 4]) } ?? 0 : 0
                let guess = left + up - corner, a = abs(guess - left), b = abs(guess - up), d = abs(guess - corner)
                out[1 + x * 3 + c] = row[i] &- UInt8(a <= b && a <= d ? left : b <= d ? up : corner)
            }
        }
    }
}
