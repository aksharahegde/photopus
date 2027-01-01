import CoreImage
import Foundation
import Testing
@testable import Photopus

/// When Auto sets Temperature and Tint, without any photo.
struct WhiteRuleTests {
    /// The third guess is the second again unless given.
    private func white(_ a: (Double, Double), _ b: (Double, Double), _ c: (Double, Double)? = nil, sunset: Bool = false) -> AutoFacts.White? {
        let c = c ?? b
        var f = AutoFacts(whites: [.init(temperature: a.0, tint: a.1), .init(temperature: b.0, tint: b.1), .init(temperature: c.0, tint: c.1)])
        if sunset { (f.sky, f.skyBlue) = (0.3, -0.5) }
        return AutoEdit.white(f)
    }

    @Test func onlyWhereAllThreeGuessesAgree() {
        #expect(white((-16, 0), (-24, 0)) == .init(temperature: -12, tint: 0))
        #expect(white((-16, -12), (-24, -20)) == .init(temperature: -12, tint: -9))
        #expect(white((-16, 0), (8, 0)) == nil)
        #expect(white((-16, 0), (-24, 0), (4, 0)) == nil)
        #expect(white((-16, -12), (-24, -20), (-8, 10)) == .init(temperature: -6, tint: 0))
        #expect(AutoEdit.white(AutoFacts(whites: [.init(temperature: -20, tint: -20)])) == nil)
        #expect(AutoEdit.white(AutoFacts(whites: [.init(temperature: -20, tint: 0), .init(temperature: -20, tint: 0)])) == nil)
    }

    /// A big guess is the scene's own colour, and a small one is not worth the change.
    @Test func notWhenAGuessIsTooBigOrTooSmall() {
        #expect(white((-20, 0), (-31, 0)) == nil)
        #expect(white((-2, 5), (-6, 7)) == nil)
        #expect(white((29, 0), (30, 0)) == .init(temperature: 15, tint: 0))
        #expect(white((0, 30), (0, 30)) == .init(temperature: 0, tint: 10))
    }

    @Test func aSunsetIsNotCooled() {
        #expect(white((-16, 0), (-24, 0), sunset: true) == nil)
        #expect(white((16, -12), (24, -20), sunset: true) == .init(temperature: 12, tint: 0))
    }

    @Test func yourSlidersStay() {
        let f = AutoFacts(whites: [.init(temperature: -16, tint: -12), .init(temperature: -24, tint: -20), .init(temperature: -24, tint: -20)])
        let once = AutoEdit.plan(f, for: .init())
        #expect(once.globalAdjustments.temperature == -12 && AutoEdit.plan(f, for: once) == once)
        let mine = EditDocumentState(globalAdjustments: .init(tint: 3))
        #expect(AutoEdit.plan(f, for: mine).globalAdjustments.temperature == 0 && AutoEdit.plan(f, for: mine).globalAdjustments.tint == 3)
    }

    @Test(arguments: [1e300, -1e300, .infinity, -.infinity, .nan] as [Double]) func anyNumbers(_ v: Double) {
        #expect(white((v, v), (v, v)) == nil)
        let s = AutoEdit.plan(AutoFacts(whites: Array(repeating: .init(temperature: v, tint: v), count: 3)), for: .init())
        #expect(s == s.checked)
    }
}

/// The guesses, on made-up pictures.
struct WhiteLookTests {
    /// Grey squares of different brightness, so there are grey edges as well as grey pixels.
    private let greys = CIFilter(name: "CICheckerboardGenerator", parameters: ["inputColor0": CIColor(red: 0.15, green: 0.15, blue: 0.15),
                                                                              "inputColor1": CIColor(red: 0.5, green: 0.5, blue: 0.5), "inputWidth": 16])!
        .outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))

    private func neutral(_ image: CIImage, _ light: ([Float], Int, Int, [Bool]) -> (u: Double, v: Double)?) -> (temperature: Double, tint: Double)? {
        WhiteLook.neutral { t, n in
            var pixels = [Float](repeating: 0, count: 256 * 256 * 4)
            Renderer.shared.export.render(WhiteBalance.applied(to: image, temperature: t, tint: n), toBitmap: &pixels, rowBytes: 256 * 16, bounds: image.extent,
                                          format: .RGBAf, colorSpace: Renderer.workingSpace)
            return light(pixels, 256, 256, [Bool](repeating: false, count: 256 * 256))
        }
    }

    @Test(arguments: [(0.0, 0.0), (20, 0), (-20, 0), (0, 12)]) func findTheCast(_ cast: (Double, Double)) throws {
        let image = WhiteBalance.applied(to: greys, temperature: cast.0, tint: cast.1)
        for light in [WhiteLook.edges, WhiteLook.greys] {
            let found = try #require(neutral(image, light))
            #expect(abs(found.temperature + cast.0) < 3 && abs(found.tint + cast.1) < 3, "\(found)")
        }
        // Bright takes off the warm lean of balanced photos, so true grey reads a little warm; a cast moves it by the cast.
        let lean = try #require(neutral(greys, WhiteLook.bright)), found = try #require(neutral(image, WhiteLook.bright))
        #expect(lean.temperature > 0 && lean.temperature < 6 && abs(lean.tint) < 3, "\(lean)")
        #expect(abs(found.temperature - lean.temperature + cast.0) < 3 && abs(found.tint - lean.tint + cast.1) < 3, "\(found)")
    }

    @Test func nothingToGoOn() {
        let black = [Float](repeating: 0, count: 64 * 64 * 4), none = [Bool](repeating: false, count: 64 * 64)
        #expect(WhiteLook.edges(black, width: 64, height: 64, skip: none) == nil && WhiteLook.greys(black, width: 64, height: 64, skip: none) == nil && WhiteLook.bright(black, width: 64, height: 64, skip: none) == nil)
        let grey = [Float](repeating: 0.3, count: 64 * 64 * 4), all = [Bool](repeating: true, count: 64 * 64)
        #expect(WhiteLook.edges(grey, width: 64, height: 64, skip: all) == nil && WhiteLook.greys(grey, width: 64, height: 64, skip: all) == nil && WhiteLook.bright(grey, width: 64, height: 64, skip: all) == nil)
        #expect(WhiteLook.edges([], width: 64, height: 64, skip: none) == nil)
    }
}

/// Real photos with a cast added through Auto's own sliders. Slow: every photo is looked at four times.
@Suite(.serialized)
struct WhiteRealPhotoTests {
    /// Not "removes 40% of every cast": Auto leaves most casts alone when its guesses disagree, which is never worse. See docs/phases/phase-15.md.
    @Test func castsGetBetterAndOtherPhotosStay() async throws {
        var removed: [Double] = []
        defer {
            if !removed.isEmpty {
                let acted = removed.filter { $0 > 0 }
                print("value white removed \(removed.reduce(0, +) / Double(removed.count)) of each cast on average, acting on \(acted.count) of \(removed.count)")
                // It acts on some, and where it acts it removes a fair part.
                #expect(acted.count >= removed.count / 5 && acted.reduce(0, +) / Double(max(acted.count, 1)) >= 0.4)
            }
        }
        for url in Fixtures.real where url.pathExtension.lowercased() == "jpg" {
            let photo = try Photo(url: url)
            let facts = await AutoFacts.look(at: photo), plain = AutoEdit.white(facts) ?? .init()
            #expect(abs(plain.temperature) < 5 && abs(plain.tint) < 5, "\(url.lastPathComponent) \(plain) from \(facts.whites)")
            for (t, n) in [(20.0, 0.0), (-20, 0), (0, 12)] {
                var cast = EditDocumentState()
                (cast.globalAdjustments.temperature, cast.globalAdjustments.tint) = (t, n)
                let file = Fixtures.folder.appending(path: "cast-\(UUID()).jpg")
                try Renderer.shared.export.writeJPEGRepresentation(of: Renderer.shared.finished(photo, cast, size: .preview, headroom: 1).settingProperties([:]), to: file, colorSpace: Renderer.displayP3)
                let castFacts = await AutoFacts.look(at: try Photo(url: file)), found = AutoEdit.white(castFacts) ?? .init()
                // Measured from what Auto does without the cast, so a photo's own colour does not count.
                let fixed = t != 0 ? (plain.temperature - found.temperature) / t : (plain.tint - found.tint) / n
                // And the other slider stays where it was.
                let other = t != 0 ? abs(found.tint - plain.tint) : abs(found.temperature - plain.temperature)
                #expect(fixed >= 0 && fixed <= 1 && other < 3, "\(url.lastPathComponent) cast \(t)/\(n) → \(found) from \(castFacts.whites)")
                removed.append(fixed)
                print("value white \(url.lastPathComponent) cast \(t)/\(n): \(castFacts.whites.map { "\(Int($0.temperature))/\(Int($0.tint))" }) → \(found.temperature)/\(found.tint)")
            }
            print("value white \(url.lastPathComponent): \(facts.whites.map { "\(Int($0.temperature))/\(Int($0.tint))" }) → \(plain.temperature)/\(plain.tint)")
        }
    }
}
