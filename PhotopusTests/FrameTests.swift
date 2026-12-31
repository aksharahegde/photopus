import CoreImage
import Foundation
import Testing
@testable import Photopus

/// Straightening and cropping rules, without any photo.
struct AutoFrameRuleTests {
    private let photo = CGSize(width: 4000, height: 3000)

    @Test func level() {
        #expect(AutoFrame.level(FrameFacts()) == nil)
        #expect(abs(AutoFrame.level(FrameFacts(horizon: 2, skyLine: 2.4))! - 2.2) < 1e-9)
        #expect(AutoFrame.level(FrameFacts(horizon: 2, skyLine: 4)) == nil)
        #expect(AutoFrame.level(FrameFacts(horizon: 9, skyLine: 9)) == nil, "probably meant")
        #expect(AutoFrame.level(FrameFacts(horizon: 0.2, verticals: 0.1)) == nil, "too small to see")
        #expect(AutoFrame.level(FrameFacts(horizon: -3, skyLine: 1, verticals: -3.5)) == -3.25, "the two that agree")
        #expect(abs(AutoFrame.level(FrameFacts(horizon: 2, skyLine: 2.3, verticals: 2.6))! - 2.3) < 1e-9, "all three agree")
        #expect(AutoFrame.level(FrameFacts(horizon: 2, skyLine: .nan, verticals: .infinity)) == nil)
    }

    /// Egrets on a beach: Vision saw a 5° horizon in the diagonal shoreline. There is no sky, and no upright edges.
    @Test func theBeachStaysAsItIs() {
        #expect(AutoFrame.level(FrameFacts(horizon: 5)) == nil)
    }

    private func horizon(at height: Double, joints: [CGPoint] = []) -> FrameFacts { FrameFacts(skyLine: 0, skyLineHeight: height, joints: joints) }

    @Test func aHorizonThroughTheMiddleMovesToAThird() throws {
        let best = try #require(AutoFrame.crops(horizon(at: 0.5), photo: photo, turnedBy: 0).first).rect(in: photo)
        let v = (1500 - best.minY) / best.height
        #expect(abs(v - 1.0 / 3) < 0.1 || abs(v - 2.0 / 3) < 0.1)
        // One on a third already is left alone.
        #expect(AutoFrame.crops(horizon(at: 1.0 / 3), photo: photo, turnedBy: 0).isEmpty)
    }

    @Test func noEdgeThroughAJoint() throws {
        let best = try #require(AutoFrame.crops(horizon(at: 0.5), photo: photo, turnedBy: 0).first).rect(in: photo)
        // A knee right where that crop's top edge was.
        let joint = CGPoint(x: 0.5, y: best.maxY / photo.height)
        let crops = AutoFrame.crops(horizon(at: 0.5, joints: [joint]), photo: photo, turnedBy: 0).map { $0.rect(in: photo) }
        #expect(crops.allSatisfy { abs($0.maxY - joint.y * photo.height) > 0.02 * min($0.width, $0.height) && abs($0.minY - joint.y * photo.height) > 0.02 * min($0.width, $0.height) })
    }

    /// Something in the middle of a symmetrical scene, like a door between two windows.
    @Test func aSymmetricalSceneStaysCentred() {
        let (w, h) = (16, 12)
        let blob = (0..<w * h).map { i -> Float in abs(Double(i % w) - 7.5) < 2 && abs(Double(i / w) - 5.5) < 2 ? 1 : 0 }, total = blob.reduce(0, +)
        let f = FrameFacts(attention: blob.map { $0 / total }, subject: blob.map { $0 / total }, gridWidth: w, gridHeight: h, symmetry: 0.95)
        #expect(AutoFrame.crops(f, photo: photo, turnedBy: 0).allSatisfy { abs($0.rect(in: photo).midX - 2000) < 100 })
    }

    @Test func facesStayWhole() {
        var f = horizon(at: 0.5)
        f.faces = [.init(box: CGRect(x: 0.02, y: 0.4, width: 0.1, height: 0.12))]
        for crop in AutoFrame.crops(f, photo: photo, turnedBy: 0) {
            #expect(crop.rect(in: photo).contains(CGRect(x: 80, y: 1200, width: 400, height: 360)))
        }
    }

    @Test func turnedCropsStayInsideThePhoto() {
        for crop in AutoFrame.crops(FrameFacts(skyLine: 4, skyLineHeight: 0.5), photo: photo, turnedBy: 4) {
            #expect(crop.rotationDegrees == 4 && Crop.contains(crop.rect(in: photo), 4, photo, tolerance: 1))
        }
        #expect(AutoFrame.whole(photo, turnedBy: 0) == Crop())
        #expect(AutoFrame.whole(photo, turnedBy: 3).rotationDegrees == 3)
    }

    @Test(arguments: [0, 1e300, -1e300, .infinity, -.infinity, .nan] as [Double]) func anyNumbersGiveValidCrops(_ v: Double) {
        let f = FrameFacts(horizon: v, skyLine: v, verticals: v, skyLineHeight: v, waterLine: v, attention: [Float(v), 1, 0, 0], subject: [1, 0, Float(v)], gridWidth: 2, gridHeight: 2,
                           faces: [.init(box: CGRect(x: v, y: v, width: v, height: v), looks: v)], joints: [CGPoint(x: v, y: v)], symmetry: v)
        for size in [photo, CGSize(width: 1, height: 1), CGSize(width: 0, height: 0)] {
            for degrees in [0, v, 3] {
                #expect(AutoFrame.crops(f, photo: size, turnedBy: degrees).allSatisfy { $0.checked(in: size).isSame(as: $0) })
            }
        }
    }
}

/// The signals, on made-up pictures.
struct FrameSignalTests {
    @Test func gridsStartAtTheBottom() {
        let bright = Fixtures.color(1, 1, 1).cropped(to: CGRect(x: 0, y: 300, width: 400, height: 300))
        let image = bright.composited(over: Fixtures.color(0, 0, 0)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 600))
        let grid = FrameFacts.grid(image, 4, 6, brightness: true)
        #expect(grid.first! < 0.1 && grid.last! > 0.9)
    }

    /// Soft stripes turned anticlockwise by 2°: they are turned back by 2°.
    @Test func uprightEdges() throws {
        for degrees in [2.0, -3.0] {
            let stripes = CIFilter(name: "CIStripesGenerator", parameters: ["inputWidth": 20, "inputColor0": CIColor.white, "inputColor1": CIColor.black, "inputSharpness": 0.2])!
                .outputImage!.transformed(by: .init(rotationAngle: degrees * .pi / 180)).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))
            #expect(abs(try #require(FrameFacts.verticals(stripes)) + degrees) < 0.2)
        }
        #expect(FrameFacts.verticals(Fixtures.color(0.5, 0.5, 0.5).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))) == nil)
    }

    private func sky(_ width: Int, _ height: Int, below line: (Int) -> Double) -> (values: [Float], width: Int, height: Int) {
        ((0..<width * height).map { i in Double(i / width) >= line(i % width) ? 1 : 0 }, width, height)
    }

    @Test func skyLine() throws {
        // Rises to the right by 0.05 a column, so it is turned back clockwise.
        let tilted = FrameFacts.skyLine(sky(128, 96) { 40 + 0.05 * Double($0) })
        #expect(abs(try #require(tilted.angle) + atan(0.05) * 180 / .pi) < 0.05)
        #expect(abs(try #require(tilted.height) - (40 + 3.2) / 96) < 0.02)
        // Mountains are not a horizon, and neither is a sky that misses half the photo.
        #expect(FrameFacts.skyLine(sky(128, 96) { 40 + 20 * sin(Double($0) / 6) }).angle == nil)
        #expect(FrameFacts.skyLine(sky(128, 96) { $0 < 64 ? 40 : 200 }).angle == nil)
        #expect(FrameFacts.skyLine(([], 0, 0)).angle == nil)
    }

    /// One person in the middle of a plain wall on one side and a window on the other is not a symmetrical scene.
    @Test func symmetry() {
        let mirrored: [Float] = [0.1, 0.5, 0.9, 0.9, 0.5, 0.1, 0.2, 0.7, 0.3, 0.3, 0.7, 0.2]
        #expect(abs(FrameFacts.symmetry(mirrored, 6) - 1) < 1e-6)
        let lopsided: [Float] = [0.1, 0.1, 0.9, 0.9, 0.9, 0.9, 0.1, 0.1, 0.9, 0.9, 0.9, 0.9]
        #expect(FrameFacts.symmetry(lopsided, 6) < 0.5)
        #expect(FrameFacts.symmetry([], 6) == 0 && FrameFacts.symmetry([0.5, 0.5], 2) == 0)
    }

    @Test func waterLine() {
        let lake = (values: (0..<64 * 48).map { i -> Float in i / 64 < 30 ? 1 : 0 }, width: 64, height: 48)
        #expect(FrameFacts.waterLine(lake) == 30.0 / 48)
        // Water up to the top of the photo has no far shore.
        #expect(FrameFacts.waterLine((values: [Float](repeating: 1, count: 64 * 48), width: 64, height: 48)) == nil)
    }
}

@MainActor
struct AutoFrameButtonTests {
    private func open() async -> Editor {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        return editor
    }

    @Test func autoStraightensInTheSameStep() async throws {
        let editor = await open(), before = editor.state
        editor.applyAuto(AutoFacts(middle: -2, level: 2))
        #expect(editor.state.crop.rotationDegrees == 2 && editor.state.globalAdjustments.exposure > 0 && editor.undoSteps.map(\.name) == ["Auto"])
        editor.undo()
        #expect(editor.state == before && editor.state.crop == Crop())
        // Twice is the same as once.
        editor.redo()
        let once = editor.state
        editor.applyAuto(AutoFacts(middle: -2, level: 2))
        #expect(editor.state == once && editor.undoSteps.count == 1)
    }

    @Test func noTurnWhileCropping() async throws {
        let editor = await open()
        editor.tab = .crop
        editor.applyAuto(AutoFacts(middle: -2, level: 2))
        #expect(editor.state.crop == Crop() && editor.state.globalAdjustments.exposure > 0)
    }

    @Test func yourCropStays() async throws {
        let editor = await open()
        let size = try #require(editor.photo).size
        let mine = Crop().with(CGRect(x: 10, y: 10, width: size.width / 2, height: size.height / 2), in: size)
        editor.change("Crop") { $0.crop = mine }
        editor.applyAuto(AutoFacts(middle: -2, level: 2))
        #expect(editor.state.crop == mine && editor.state.globalAdjustments.exposure > 0)
    }

    @Test func autoCrop() async throws {
        let editor = await open()
        #expect(!editor.canAutoCrop)
        editor.tab = .crop
        #expect(editor.canAutoCrop)
        let size = try #require(editor.photo).size
        let crop = AutoFrame.whole(size, turnedBy: 3)
        editor.applyAutoCrop(crop)
        #expect(editor.state.crop.isSame(as: crop) && editor.undoSteps.map(\.name) == ["Auto Crop"])
        editor.applyAutoCrop(crop)
        #expect(editor.undoSteps.count == 1 && editor.showsNothingToDo)
        editor.cancelCrop()
        #expect(editor.state.crop == Crop())
        // A result that arrives after Cancel is dropped.
        editor.applyAutoCrop(crop)
        #expect(editor.state.crop == Crop() && editor.undoSteps.map(\.name) == ["Auto Crop", "Cancel Crop"])
        // The whole thing, on a plain picture: it finishes, and whatever it makes is a valid crop.
        editor.tab = .crop
        editor.autoCrop()
        for _ in 0..<600 where editor.isFindingAuto { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!editor.isFindingAuto && editor.state.crop.checked(in: size) == editor.state.crop)
    }
}
