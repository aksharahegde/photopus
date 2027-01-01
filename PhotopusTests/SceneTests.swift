import CoreImage
import Foundation
import Testing
@testable import Photopus

/// Scenes with rules of their own, without any photo.
struct SceneRuleTests {
    private let view = AutoFacts(middle: 0.3, sky: 0.3, nature: 0.5, skyBlue: 0.5, skyLight: 1)
    private func with(_ facts: AutoFacts, _ change: (inout AutoFacts) -> Void) -> AutoFacts { var f = facts; change(&f); return f }
    private func plan(_ f: AutoFacts, _ state: EditDocumentState = .init()) -> EditDocumentState { AutoEdit.plan(f, for: state) }
    private let agreeingCool: [AutoFacts.White] = [.init(temperature: -16, tint: 0), .init(temperature: -24, tint: 0), .init(temperature: -24, tint: 0)]

    @Test func foundFromLabelsAndMeasurements() {
        #expect(AutoEdit.scenes(view).isEmpty)
        #expect(AutoEdit.scenes(with(view) { $0.labels = ["snow": 0.49, "food": 0.3, "document": 0.2] }).isEmpty)
        #expect(AutoEdit.scenes(with(view) { $0.labels = ["snow": 0.5, "concert": 0.8, "tableware": 0.6, "sunset_sunrise": 0.9, "screenshot": 0.7] })
                == [.snow, .night, .food, .sunset, .document])
        #expect(AutoEdit.scenes(AutoFacts(dark: -4.5, middle: -1.9, bright: 1)) == [.night], "deep shadows, dark middle, lights")
        #expect(AutoEdit.scenes(AutoFacts(dark: -3.6, middle: -1, bright: 1.8)).isEmpty, "a dim room is not night")
        #expect(AutoEdit.scenes(AutoFacts(dark: -4.6, middle: -2, bright: 2.2, hasPerson: true)).isEmpty, "a backlit portrait is not night")
        #expect(AutoEdit.scenes(AutoFacts(dark: -4.6, middle: -2, bright: 2.2, sky: 0.3, skyBlue: 0.5, skyLight: 1)).isEmpty, "nor anything under a blue sky")
        #expect(AutoEdit.scenes(AutoFacts(dark: -5.3, middle: -1.3, bright: 0.6, sky: 0.37, skyBlue: 0.65, skyLight: -0.26)) == [.night], "a dim \"blue sky\" is a floodlit wall")
        #expect(AutoEdit.scenes(with(view) { $0.skyLight = -3 }) == [.night] && AutoEdit.scenes(with(view) { $0.skyBlue = -0.5 }) == [.sunset])
    }

    @Test func snowStaysBrightAndWhite() {
        let snow = with(view) { ($0.middle, $0.labels) = (1.8, ["snow": 0.8]) }
        #expect(plan(with(snow) { $0.labels = [:] }).globalAdjustments.exposure < 0, "without the label, Auto darkened it")
        #expect(plan(snow).globalAdjustments.exposure == 0)
        #expect(plan(with(snow) { $0.middle = 0 }).globalAdjustments.exposure == 0.5, "grey snow goes half the way to +1")
        let land = plan(snow).localEdits.first { $0.mask == .land }!.adjustments
        #expect(land.temperature == 0 && land.highlightGrade.saturation == 0)
        let field = plan(with(snow) { ($0.sky, $0.nature) = (0, 0.9) }).globalAdjustments
        #expect(field.highlightGrade.saturation == 0 && field.shadowGrade.saturation > 0)
    }

    @Test func nightStaysDark() {
        // By its label alone: the shadows are not deep enough for the measurement.
        let night = with(view) { ($0.dark, $0.middle, $0.labels) = (-3.5, -3, ["night_sky": 0.7]) }
        #expect(AutoEdit.scenes(with(night) { $0.labels = [:] }).isEmpty)
        let day = plan(with(night) { $0.labels = [:] }).globalAdjustments
        #expect(day.exposure == 0.7 && day.shadows > 0, "the rules without night")
        let s = plan(night)
        #expect(s.globalAdjustments.exposure == 0.2 && s.globalAdjustments.shadows == 0)
        #expect(s.localEdits.allSatisfy { $0.adjustments.clarity == 0 && $0.adjustments.shadows <= 0 })
        let field = plan(with(night) { ($0.sky, $0.nature) = (0, 0.9) }).globalAdjustments
        #expect(field.clarity == 0)
        #expect(plan(night, s) == s, "twice is the same as once")
        // Snow at night is still night.
        #expect(plan(with(night) { $0.labels["snow"] = 0.8 }).globalAdjustments.exposure == 0.2)
        // A lamp-lit room the measurement takes for night still loses its cast, when both guesses agree.
        #expect(plan(AutoFacts(dark: -4.5, middle: -1.6, bright: 1.5, whites: agreeingCool)).globalAdjustments.temperature == -12)
    }

    @Test func foodGetsWarmer() {
        let food = AutoFacts(labels: ["food": 0.7])
        let s = plan(food).globalAdjustments
        #expect(s.temperature == 4 && s.vibrance == 8)
        #expect(plan(food, plan(food)) == plan(food), "twice is the same as once")
        let mine = EditDocumentState(globalAdjustments: .init(tint: 2, vibrance: -10))
        #expect(plan(food, mine).globalAdjustments.temperature == 0 && plan(food, mine).globalAdjustments.vibrance == -10)
    }

    @Test func aSunsetIsNotCooledByItsLabelAlone() {
        let f = AutoFacts(whites: agreeingCool)
        #expect(AutoEdit.white(f)?.temperature == -12)
        #expect(AutoEdit.white(with(f) { $0.labels = ["sunset_sunrise": 0.6] }) == nil)
    }

    @Test func aPageGetsItsLightFixedAndNothingElse() {
        let page = AutoFacts(middle: 2.1, bright: 2.5, hasPerson: true, subjects: 1, subjectShare: 0.3, backgroundLight: 2.5, subjectDepth: 0.5, backgroundDetail: 1,
                             focus: CGPoint(x: 0.5, y: 0.5), labels: ["document": 0.7])
        #expect(AutoEdit.kind(with(page) { $0.labels = [:] }) == .portrait)
        let s = plan(page)
        #expect(AutoEdit.kind(page) == .other && s.localEdits.isEmpty && !s.vignette.enabled && !s.lensBlur.enabled)
        #expect(s.globalAdjustments.exposure == 0 && s.globalAdjustments.highlights == 0, "a white page is never darkened")
    }

    /// What you do to night photos says nothing about day photos.
    @Test func tasteStaysWithinAScene() {
        let night = AutoFacts(dark: -4.1, middle: -1.5, bright: 1), day = AutoFacts(dark: -3.9, middle: -1.5, bright: 1)
        #expect(AutoEdit.scenes(night) == [.night] && AutoEdit.scenes(day).isEmpty)
        var t = Taste()
        (0..<5).forEach { t.keep(Taste.Sample(photo: "\($0)", features: Taste.features(night), offset: LayerAdjustment(shadows: 12))) }
        #expect(t.offset(for: day, photo: "new") == LayerAdjustment() && t.offset(for: night, photo: "new").shadows > 0)
        // A sample from before scenes counts as no scene.
        t.keep(Taste.Sample(photo: "old", features: Array(Taste.features(day).dropLast(4)), offset: LayerAdjustment(shadows: 6)))
        #expect(t.offset(for: day, photo: "new").shadows > 0)
    }

    @Test(arguments: [1e300, -1e300, .infinity, -.infinity, .nan] as [Double]) func anyNumbers(_ v: Double) {
        let f = AutoFacts(dark: v, middle: v, bright: v, sky: v, skyBlue: v, skyLight: v, labels: ["snow": v, "night_sky": v, "food": v, "document": v])
        let s = plan(f)
        #expect(s == s.checked)
    }
}

/// Public-domain photos of each scene, named snow-*, night-*, food-* and doc-*. Point PHOTOPUS_TEST_PHOTOS at their folder.
@Suite(.serialized)
struct SceneRealPhotoTests {
    private static let scenes = Fixtures.real.filter { ["snow-", "night-", "food-", "doc-"].contains(where: $0.lastPathComponent.hasPrefix) }

    @Test(.enabled(if: !scenes.isEmpty, "needs the scene photos"))
    func eachSceneIsTreatedAsItShouldBe() async throws {
        for url in Self.scenes {
            let f = await AutoFacts.look(at: try Photo(url: url)), s = AutoEdit.plan(f, for: .init()), name = url.lastPathComponent
            let a = s.globalAdjustments, scenes = AutoEdit.scenes(f)
            print("value scene \(name): \(scenes) exposure \(a.exposure) temperature \(a.temperature) edits \(s.localEdits.map(\.mask.title))")
            if name.hasPrefix("snow-") {
                #expect(scenes.contains(.snow) && a.exposure >= 0 && a.highlightGrade.saturation == 0, "\(name)")
                #expect(s.localEdits.allSatisfy { $0.adjustments.highlightGrade.saturation == 0 && ($0.mask != .land || $0.adjustments.temperature == 0) }, "\(name)")
            }
            // A blue-hour view as bright as day isn't taken for night, and Auto barely changes it anyway.
            if name.hasPrefix("night-") { #expect(a.exposure <= 0.2 && (!scenes.contains(.night) || a.shadows == 0), "\(name)") }
            if name.hasPrefix("food-") { #expect(scenes.contains(.food) && a.temperature > 0, "\(name)") }
            if name.hasPrefix("doc-") { #expect(scenes.contains(.document) && s.localEdits.isEmpty && !s.vignette.enabled && a.exposure >= 0 && a.highlights >= 0, "\(name)") }
        }
    }
}
