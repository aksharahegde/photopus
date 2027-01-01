// Phase 27 prototype: where do Subject, Sky, Water and Land meet?
// Build: swiftc -O -parse-as-library Prototypes/scene-edges.swift -o /tmp/scene-edges
// Run:   scene-edges <out dir> <DETR .mlpackage> <photo>...
// Compares today's refine, Vision's iterative segmenter and a colour scene map. See docs/phases/phase-27.md.
import CoreImage
import CoreML
import Foundation
import Vision

let P3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!, sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CIContext(options: [.workingFormat: CIFormat.RGBAf, .workingColorSpace: P3])
let clock = ContinuousClock()
func ms(_ d: Duration) -> String { String(format: "%.0f ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15) }

extension CIImage {
    func resized(to e: CGRect) -> CIImage { transformed(by: .init(scaleX: e.width / extent.width, y: e.height / extent.height)) }
    func clamp01() -> CIImage { applyingFilter("CIColorClamp") }
    func grey() -> CIImage { applyingFilter("CIColorMatrix", parameters: ["inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).cropped(to: extent) }
    func channel(_ i: Int) -> CIImage { // channel i into red (and g, b), alpha 1
        let v = [CIVector(x: 1, y: 0, z: 0, w: 0), CIVector(x: 0, y: 1, z: 0, w: 0), CIVector(x: 0, y: 0, z: 1, w: 0)][i]
        return applyingFilter("CIColorMatrix", parameters: ["inputRVector": v, "inputGVector": v, "inputBVector": v, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).cropped(to: extent)
    }
    func morph(_ f: String, _ r: Double) -> CIImage { clampedToExtent().applyingFilter(f, parameters: [kCIInputRadiusKey: r]).cropped(to: extent) }
    func blurred(_ s: Double) -> CIImage { clampedToExtent().applyingGaussianBlur(sigma: s).cropped(to: extent) }
    func threshold(_ t: Double) -> CIImage { applyingFilter("CIColorThreshold", parameters: ["inputThreshold": t]) }
    func baked() -> CIImage { // render now, so timings are honest and graphs stay small
        var data = [Float](repeating: 0, count: Int(extent.width * extent.height) * 4)
        ctx.render(self, toBitmap: &data, rowBytes: Int(extent.width) * 16, bounds: extent, format: .RGBAf, colorSpace: nil)
        return CIImage(bitmapData: data.withUnsafeBytes { Data($0) }, bytesPerRow: Int(extent.width) * 16, size: extent.size, format: .RGBAf, colorSpace: nil).transformed(by: .init(translationX: extent.minX, y: extent.minY))
    }
    func values() -> [Float] { // red, top row first
        var data = [Float](repeating: 0, count: Int(extent.width * extent.height))
        ctx.render(self, toBitmap: &data, rowBytes: Int(extent.width) * 4, bounds: extent, format: .Rf, colorSpace: nil)
        return data
    }
    func save(_ path: String) { try! ctx.writeJPEGRepresentation(of: self, to: URL(fileURLWithPath: path), colorSpace: sRGB, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9]) }
}
func mono(_ v: [Float], _ w: Int, _ h: Int) -> CIImage {
    CIImage(bitmapData: v.withUnsafeBytes { Data($0) }, bytesPerRow: w * 4, size: CGSize(width: w, height: h), format: .Rf, colorSpace: nil).grey()
}

// Copy of SubjectMask.refine, today's refine for every detected mask.
func refine(_ small: CIImage, guide: CIImage, lock: Double = 6, soften: Double = 1) -> CIImage {
    let e = guide.extent
    let refined = small.applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": guide, kCIInputRadiusKey: 4, "inputEpsilon": 0.001])
    func edge(_ f: String) -> CIImage { small.clampedToExtent().applyingFilter(f, parameters: [kCIInputRadiusKey: lock]).applyingGaussianBlur(sigma: soften).cropped(to: small.extent).resized(to: e) }
    return refined.clamp01().resized(to: e)
        .applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: edge("CIMorphologyMaximum")])
        .applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: edge("CIMorphologyMinimum")]).cropped(to: e)
}

// Copy of AreaMasks.withoutIslands.
func withoutIslands(_ raw: [Int], _ width: Int) -> [Int] {
    var areas = raw, seen = [Bool](repeating: false, count: raw.count)
    for start in areas.indices where !seen[start] {
        let area = areas[start]; var patch = [start], around = [0, 0, 0], next = 0; seen[start] = true
        while next < patch.count {
            let i = patch[next], x = i % width; next += 1
            for (inside, n) in [(x > 0, i - 1), (x < width - 1, i + 1), (i >= width, i - width), (i < areas.count - width, i + width)] where inside {
                if areas[n] != area { around[areas[n]] += 1 } else if !seen[n] { seen[n] = true; patch.append(n) }
            }
        }
        if patch.count * 200 < areas.count, let most = around.max(), most > 0 { for i in patch { areas[i] = around.firstIndex(of: most)! } }
    }
    return areas
}

// Colour scene map, step 4 of the plan. Channels r, g, b = sky, water, rest of land.
let weightsKernel = CIColorKernel(source: """
kernel vec4 sceneWeights(__sample c, __sample ms, __sample mw, __sample mr, __sample den, __sample sure, __sample lab, float inv2s2) {
    vec3 d = vec3(dot(c.rgb - ms.rgb, c.rgb - ms.rgb), dot(c.rgb - mw.rgb, c.rgb - mw.rgb), dot(c.rgb - mr.rgb, c.rgb - mr.rgb));
    vec3 present = step(0.02, den.rgb);
    vec3 w = present * exp(-d * inv2s2);
    float s = w.r + w.g + w.b;
    float a = max(max(w.r, w.g), w.b), lo = min(min(w.r, w.g), w.b), b = s - a - lo;
    vec3 colour = s > 1e-6 ? w / s : lab.rgb;
    float conf = s > 1e-6 ? clamp(2.0 * (a - b) / (a + b + 1e-6), 0.0, 1.0) : 0.0;
    vec3 unknown = mix(lab.rgb, colour, conf);
    return vec4(max(max(sure.r, sure.g), sure.b) > 0.5 ? sure.rgb : unknown, 1.0);
}
""")!
let normaliseKernel = CIColorKernel(source: """
kernel vec4 normalise(__sample p, __sample s) {
    vec3 v = max(p.rgb, vec3(0.0));
    float t = v.r + v.g + v.b;
    v = t > 1e-6 ? v / t : vec3(0.0, 0.0, 1.0);
    return vec4(v * (1.0 - clamp(s.r, 0.0, 1.0)), 1.0); // subject wins: others share 1 - S
}
""")!
let priorityKernel = CIColorKernel(source: """
kernel vec4 priority(__sample sk, __sample wa, __sample s) {
    float a = clamp(sk.r, 0.0, 1.0), b = clamp(wa.r, 0.0, 1.0), t = a + b;
    if (t > 1.0) { a /= t; b /= t; }
    float k = 1.0 - clamp(s.r, 0.0, 1.0);
    return vec4(a * k, b * k, 0.0, 1.0);
}
""")!
let logKernel = CIColorKernel(source: "kernel vec4 logc(__sample c) { return vec4(log(max(c.rgb, vec3(0.0)) + 0.01), 1.0); }")!
let divKernel = CIColorKernel(source: "kernel vec4 divc(__sample n, __sample d) { return vec4(n.rgb / max(d.r, 1e-4), 1.0); }")!
let mulKernel = CIColorKernel(source: "kernel vec4 mulc(__sample c, __sample m) { return vec4(c.rgb * m.r, 1.0); }")!

/// `labels`: small RGB one-hot (sky, water, rest), any size. `S`: refined subject at guide size. Returns RGB (sky, water, rest) summing to 1 − S.
func sceneMap(labels: CIImage, subject S: CIImage, guide: CIImage, bandSmall: Double) -> CIImage {
    let e = guide.extent, long = max(e.width, e.height)
    let soft = labels.resized(to: e).clamp01()
    let sure0 = labels.morph("CIMorphologyMinimum", bandSmall).resized(to: e).threshold(0.99)
    // Sky and water are never sure where the subject may be. Land may: the subject stands on it.
    let maybeSubject = S.threshold(0.05).morph("CIMorphologyMaximum", 2)
    let notSubject = maybeSubject.applyingFilter("CIColorInvert").applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).cropped(to: e)
    let keep = notSubject.applyingFilter("CIColorMatrix", parameters: ["inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 1, w: 1)]).cropped(to: e) // (ns, ns, 1)
    let sure = sure0.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: keep]).cropped(to: e).baked()
    // Local colour models at a quarter size: they are smooth.
    let q = CGRect(x: 0, y: 0, width: (e.width / 4).rounded(), height: (e.height / 4).rounded())
    let c = logKernel.apply(extent: e, arguments: [guide])!
    let cq = c.resized(to: q), sureQ = sure.resized(to: q)
    let sigma = 2 * 0.025 * long / 4
    let den = sureQ.blurred(sigma).baked()
    let means = (0..<3).map { k in divKernel.apply(extent: q, arguments: [mulKernel.apply(extent: q, arguments: [cq, sureQ.channel(k)])!.blurred(sigma), den.channel(k)])!.baked().resized(to: e) }
    let w = weightsKernel.apply(extent: e, arguments: [c, means[0], means[1], means[2], den.resized(to: e), sure, soft, 1 / (2 * 0.2 * 0.2)])!
    let edged = w.applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": guide, kCIInputRadiusKey: max(2, 0.0015 * long), "inputEpsilon": 0.001]).cropped(to: e)
    return normaliseKernel.apply(extent: e, arguments: [edged, S])!
}

struct Result { var name: String; var S, sky, water: CIImage }

@main struct Main {
    static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let args = CommandLine.arguments, out = args[1]
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let compiled = try await MLModel.compileModel(at: URL(fileURLWithPath: args[2]))
        let cfg = MLModelConfiguration(); cfg.computeUnits = .cpuAndGPU
        let model = try MLModel(contentsOf: compiled, configuration: cfg)
        let params = model.modelDescription.metadata[.creatorDefinedKey] as! [String: String]
        let names = (try JSONSerialization.jsonObject(with: params["com.apple.coreml.model.preview.params"]!.data(using: .utf8)!) as! [String: Any])["labels"] as! [String]

        for file in args.dropFirst(3) {
            let name = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
            let photo = CIImage(contentsOf: URL(fileURLWithPath: file), options: [.applyOrientationProperty: true])!
            let s = min(1, 2560 / max(photo.extent.width, photo.extent.height))
            let guide = photo.transformed(by: .init(scaleX: s, y: s), highQualityDownsample: true).baked()
            let e = guide.extent, W = Int(e.width), H = Int(e.height)
            print("\n== \(name)  preview \(W)×\(H)")

            // DETR, as AreaMasks does it.
            let input = model.modelDescription.inputDescriptionsByName.first!, size = input.value.imageConstraint!
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, size.pixelsWide, size.pixelsHigh, size.pixelFormatType, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            let area = CGRect(x: 0, y: 0, width: size.pixelsWide, height: size.pixelsHigh)
            ctx.render(guide.resized(to: area), to: buffer!, bounds: area, colorSpace: sRGB)
            var result: MLMultiArray!
            let tD = try clock.measure { result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [input.key: buffer!])).featureValue(for: model.modelDescription.outputDescriptionsByName.keys.first!)!.multiArrayValue! }
            let lh = result.shape[0].intValue, lw = result.shape[1].intValue
            let kinds = (0..<lw * lh).map { result[[NSNumber(value: $0 / lw), NSNumber(value: $0 % lw)]].int32Value }
            var counts: [String: Int] = [:]; for k in kinds { counts[names[Int(k)], default: 0] += 1 }
            print("DETR \(lw)×\(lh) in \(ms(tD)). Found:", counts.sorted { $0.value > $1.value }.prefix(10).map { "\($0.key) \(String(format: "%.1f%%", Double($0.value) * 100 / Double(kinds.count)))" }.joined(separator: ", "))
            let areas = withoutIslands(kinds.map { ["sky (other)"].contains(names[Int($0)]) ? 0 : ["river", "sea", "water (other)"].contains(names[Int($0)]) ? 1 : 2 }, lw)
            let oneHot = (0..<3).map { a in mono(areas.map { $0 == a ? 1 : 0 }, lw, lh).channel(0) }
            let labels = oneHot[0].channel(0).applyingFilter("CIColorMatrix", parameters: ["inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: oneHot[1].applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0)])])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: oneHot[2].applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0)])])
                .cropped(to: oneHot[0].extent).baked()

            // Vision subject, as SubjectMask does it.
            let cg = ctx.createCGImage(guide, from: e, format: .RGBA8, colorSpace: sRGB)!
            let handler = ImageRequestHandler(cg)
            var S = CIImage.black.cropped(to: e)
            if let o = try? await handler.perform(GenerateForegroundInstanceMaskRequest()), !o.allInstances.isEmpty {
                S = refine(CIImage(cvPixelBuffer: try o.generateMask(for: o.allInstances), options: [.colorSpace: NSNull()]), guide: guide).baked()
                print("Vision subject: \(o.allInstances.count) instance(s)")
            } else { print("Vision subject: none") }

            var results: [Result] = []
            var compare: (CGRect, Result, Result)?
            var edits: [String: CIImage] = [:]
            // A. Today.
            var today: (CIImage, CIImage)!
            let tA = clock.measure { today = (refine(oneHot[0], guide: guide).baked(), refine(oneHot[1], guide: guide).baked()) }
            results.append(Result(name: "A-today", S: S, sky: today.0, water: today.1)); print("A today: \(ms(tA))")

            // B. Vision's iterative segmenter, seeded from DETR's parts.
            var visionSmall: [CIImage?] = [nil, nil]
            for a in 0..<2 {
                let inside = areas.indices.filter { areas[$0] == a }
                guard !inside.isEmpty else { continue }
                let xs = inside.map { $0 % lw }, ys = inside.map { $0 / lw }
                let box = NormalizedRect(x: Double(xs.min()!) / Double(lw), y: 1 - Double(ys.max()! + 1) / Double(lh), width: Double(xs.max()! - xs.min()! + 1) / Double(lw), height: Double(ys.max()! - ys.min()! + 1) / Double(lh))
                let core = oneHot[a].morph("CIMorphologyMinimum", 8).values(), others = oneHot.indices.filter { $0 != a }.map { oneHot[$0].morph("CIMorphologyMinimum", 8).values() }
                let subjectCore = S.resized(to: CGRect(x: 0, y: 0, width: lw, height: lh)).values()
                func points(_ v: [Float], _ n: Int) -> [NormalizedPoint] {
                    let idx = v.indices.filter { v[$0] > 0.5 }; guard !idx.isEmpty else { return [] }
                    return (0..<n).map { idx[($0 * 7919 + 13) % idx.count] }.map { NormalizedPoint(x: (Double($0 % lw) + 0.5) / Double(lw), y: 1 - (Double($0 / lw) + 0.5) / Double(lh)) }
                }
                let request = GenerateIterativeSegmentationRequest(seedBox: box)
                request.qualityLevel = .accurate
                if case .ready = await request.assetStatus {} else {
                    print("Vision iterative: downloading model…"); let tDl = try await clock.measure { try await request.downloadAssets() }; print("  downloaded in \(ms(tDl))")
                }
                do {
                    var obs: PixelBufferObservation?
                    let t1 = try await clock.measure { obs = try await handler.perform(request) }
                    // Vision caps the points: add in turn, included and excluded alternating, until it says no.
                    let inc = points(core, 4), exc = points(subjectCore.map { $0 > 0.9 ? 1 : 0 }, 3) + others.flatMap { points($0, 2) }
                    var added = 0
                    add: for i in 0..<max(inc.count, exc.count) {
                        do {
                            if i < inc.count { try request.addIncludedPoint(inc[i]); added += 1 }
                            if i < exc.count { try request.addExcludedPoint(exc[i]); added += 1 }
                        } catch { break add }
                    }
                    print("  points accepted: \(added)")
                    var obs2: PixelBufferObservation?
                    let t2 = try await clock.measure { obs2 = try await handler.perform(request) }
                    for (label, o, t) in [("box", obs, t1), ("box+points", obs2, t2)] {
                        guard let o else { print("Vision iterative \(["sky", "water"][a]) \(label): nil in \(ms(t))"); continue }
                        let img = CIImage(cgImage: try o.cgImage, options: [.colorSpace: NSNull()])
                        let v = img.values(), softShare = Double(v.count { $0 > 0.05 && $0 < 0.95 }) / Double(v.count)
                        print("Vision iterative \(["sky", "water"][a]) \(label): \(Int(o.size.width))×\(Int(o.size.height)) format \(o.pixelFormat) conf \(o.confidence), \(ms(t)), covers \(String(format: "%.1f%%", Double(v.count { $0 > 0.5 }) * 100 / Double(v.count))), soft pixels \(String(format: "%.2f%%", softShare * 100))")
                        if label == "box+points" || obs2 == nil { visionSmall[a] = img.grey().baked() }
                    }
                } catch { print("Vision iterative \(["sky", "water"][a]) failed: \(error)") }
            }
            if visionSmall[0] != nil || visionSmall[1] != nil {
                let sky = visionSmall[0].map { $0.resized(to: e).applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": guide, kCIInputRadiusKey: 4, "inputEpsilon": 0.001]).clamp01().cropped(to: e).baked() } ?? CIImage.black.cropped(to: e)
                let water = visionSmall[1].map { $0.resized(to: e).applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": guide, kCIInputRadiusKey: 4, "inputEpsilon": 0.001]).clamp01().cropped(to: e).baked() } ?? today.1
                results.append(Result(name: "B-vision", S: S, sky: sky, water: water))
                // E. Vision's masks, subject wins, sky + water ≤ 1. No colour step.
                let pe = priorityKernel.apply(extent: e, arguments: [sky, water, S])!.baked()
                results.append(Result(name: "E-vision+priority", S: S, sky: pe.channel(0), water: pe.channel(1)))
            }

            // C. Colour scene map on DETR's labels.
            var map: CIImage!
            let tC = clock.measure { map = sceneMap(labels: labels, subject: S, guide: guide, bandSmall: 0.025 * 448).baked() }
            results.append(Result(name: "C-colour", S: S, sky: map.channel(0), water: map.channel(1))); print("C colour scene map: \(ms(tC))")

            // D. Colour scene map on Vision's iterative masks in place of DETR's sky and water.
            if let vs = visionSmall[0] {
                let vsky = vs.resized(to: labels.extent).threshold(0.5), vwater = (visionSmall[1]?.resized(to: labels.extent).threshold(0.5) ?? oneHot[1])
                let skyV = vsky.values(), waterV = vwater.values()
                let rest = zip(skyV, waterV).map { Float($0 > 0.5 || $1 > 0.5 ? 0 : 1) }
                let lbl = CIImage(bitmapData: (0..<skyV.count).flatMap { [skyV[$0] > 0.5 ? 1 : 0, skyV[$0] > 0.5 ? 0 : (waterV[$0] > 0.5 ? 1 : 0), rest[$0], 1] as [Float] }.withUnsafeBytes { Data($0) },
                                  bytesPerRow: lw * 16, size: CGSize(width: lw, height: lh), format: .RGBAf, colorSpace: nil)
                var mapD: CIImage!
                let tDm = clock.measure { mapD = sceneMap(labels: lbl, subject: S, guide: guide, bandSmall: 0.01 * 448).baked() }
                results.append(Result(name: "D-vision+colour", S: S, sky: mapD.channel(0), water: mapD.channel(1))); print("D vision + colour: \(ms(tDm))")
            }

            // Where today and E disagree most: a crop of both, today on top.
            if let a = results.first(where: { $0.name == "A-today" }), let b = results.first(where: { $0.name == "E-vision+priority" }) {
                let diff = a.sky.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: b.sky])
                    .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: a.water.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: b.water])]).cropped(to: e)
                let dv = diff.values()
                print(String(format: "today vs E: %.2f%% of pixels differ by more than 0.5", Double(dv.count { $0 > 0.5 }) * 100 / Double(dv.count)))
                let q = CGRect(x: 0, y: 0, width: W / 8, height: H / 8), bv = diff.resized(to: q).blurred(6).values()
                let best = bv.indices.max { bv[$0] < bv[$1] }!
                let cx = (Double(best % Int(q.width)) + 0.5) * 8, cy = e.height - (Double(best / Int(q.width)) + 0.5) * 8
                let crop = CGRect(x: min(max(cx - 450, 0), e.width - 900), y: min(max(cy - 150, 0), e.height - 300), width: 900, height: 300)
                compare = (crop, a, b)
            }
            // Measure and draw each.
            let D = 0.01 * Double(max(W, H))
            let sV = S.values()
            let nearS = S.threshold(0.5).morph("CIMorphologyMaximum", D).values()
            print(String(format: "%-18@ %10@ %10@ %10@", "method", "orphan", "double", "sum err"))
            for r in results {
                let sky = r.sky.values(), water = r.water.values(), nearSky = r.sky.threshold(0.5).morph("CIMorphologyMaximum", D).values()
                var orphan = 0, double = 0, sumErr: Float = 0
                for i in sV.indices {
                    if sV[i] < 0.5 && sky[i] < 0.5 && water[i] < 0.5 && nearS[i] > 0.5 && nearSky[i] > 0.5 { orphan += 1 }
                    if sV[i] > 0.5 && (sky[i] > 0.5 || water[i] > 0.5) { double += 1 }
                    sumErr = max(sumErr, max(0, sV[i] + sky[i] + water[i] - 1))
                }
                print(String(format: "%-18@ %9.3f%% %9.3f%% %10.3f", r.name, Double(orphan) * 100 / Double(sV.count), Double(double) * 100 / Double(sV.count), sumErr))
                // False colour: subject red, sky blue, water cyan, rest of land green, overlap shows as brighter than 1.
                let restV = sV.indices.map { max(0, 1 - sV[$0] - sky[$0] - water[$0]) }
                let rgba = sV.indices.flatMap { i -> [Float] in [sV[i] * 0.95, restV[i] * 0.75 + water[i] * 0.8, sky[i] + water[i] * 0.8, 1] }
                let fc = CIImage(bitmapData: rgba.withUnsafeBytes { Data($0) }, bytesPerRow: W * 16, size: e.size, format: .RGBAf, colorSpace: sRGB)
                fc.save("\(out)/\(name)-\(r.name)-map.jpg")
                // Auto-like edit: pink sky (the report), brighter subject, warm land. Stacked like blendEdit.
                let pink = guide.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.6, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1.1, w: 0)])
                let bright = guide.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.7])
                let land = CIImage(bitmapData: restV.withUnsafeBytes { Data($0) }, bytesPerRow: W * 4, size: e.size, format: .Rf, colorSpace: nil).grey()
                let warm = guide.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.15, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.8, w: 0)])
                var img = pink.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: guide, kCIInputMaskImageKey: r.sky.grey()])
                img = bright.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: S.grey()])
                img = warm.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: land]).cropped(to: e)
                img.save("\(out)/\(name)-\(r.name)-edit.jpg"); edits[r.name] = img
                let crop = CGRect(x: 0.12 * e.width, y: (1 - 0.40) * e.height, width: 0.42 * e.width, height: 0.2 * e.height).integral
                img.cropped(to: crop).save("\(out)/\(name)-\(r.name)-edit-crop.jpg")
                fc.cropped(to: crop).save("\(out)/\(name)-\(r.name)-map-crop.jpg")
            }
            if let (crop, a, b) = compare, let ia = edits[a.name], let ib = edits[b.name] {
                let top = ia.cropped(to: crop).transformed(by: .init(translationX: -crop.minX, y: 310 - crop.minY))
                let bottom = ib.cropped(to: crop).transformed(by: .init(translationX: -crop.minX, y: -crop.minY))
                top.composited(over: bottom).composited(over: CIImage.white.cropped(to: CGRect(x: 0, y: 0, width: 900, height: 610))).cropped(to: CGRect(x: 0, y: 0, width: 900, height: 610)).save("\(out)/\(name)-compare.jpg")
            }
        }
    }
}
