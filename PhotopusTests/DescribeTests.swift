import Foundation
import AppKit
import FoundationModels
import Testing
@testable import Photopus

/// Phase 31: Describe an Edit. Words to sliders is tested without the model; the measuring list needs Apple Intelligence.
@MainActor
struct DescribeTests {
    typealias Move = DescribedEdit.Move

    private func move(_ part: DescribedEdit.Part, _ look: DescribedEdit.Look, _ amount: DescribedEdit.Amount = .some) -> Move {
        Move(part: part, look: look, amount: amount)
    }

    // MARK: Words to sliders

    @Test func wholePhotoLooksMoveTheGlobalSliders() {
        let r = DescribedEdit.apply([move(.whole, .brighter), move(.whole, .warmer, .aLot)], to: EditDocumentState()) { _ in true }
        #expect(abs(r.state.globalAdjustments.exposure - 0.3) < 1e-9 && r.state.globalAdjustments.temperature == 24)
        #expect(r.state.localEdits.isEmpty && r.selection == nil)
        #expect(r.note == "Photo: brighter, warmer.")
    }

    @Test func everyLookHasADirection() {
        let pairs: [(DescribedEdit.Look, DescribedEdit.Look)] = [(.brighter, .darker), (.moreContrast, .lessContrast), (.warmer, .cooler), (.moreMagenta, .moreGreen),
                                                                 (.moreColour, .lessColour), (.liftShadows, .deepenShadows), (.brighterHighlights, .recoverHighlights),
                                                                 (.sharper, .softer), (.lessHaze, .moreHaze)]
        #expect(Set(pairs.flatMap { [$0.0, $0.1] }).union([.blackAndWhite]) == Set(DescribedEdit.Look.allCases), "every look is checked")
        for (up, down) in pairs {
            var a = LayerAdjustment(), b = LayerAdjustment()
            DescribedEdit.add(up, times: 1, to: &a, isWhole: false)
            DescribedEdit.add(down, times: 1, to: &b, isWhole: false)
            #expect(a != LayerAdjustment() && a.adding(b) == LayerAdjustment(), "\(up) and \(down) undo each other")
        }
    }

    @Test func amountsScale() {
        func exposure(_ amount: DescribedEdit.Amount) -> Double {
            DescribedEdit.apply([move(.whole, .darker, amount)], to: EditDocumentState()) { _ in true }.state.globalAdjustments.exposure
        }
        #expect(abs(exposure(.aBit) + 0.15) < 1e-9 && abs(exposure(.some) + 0.3) < 1e-9 && abs(exposure(.aLot) + 0.6) < 1e-9)
    }

    @Test func aPartGetsOneEditOfItsOwn() {
        var state = EditDocumentState()
        state.localEdits = [LocalEdit(name: "Sky", mask: .sky)]
        let r = DescribedEdit.apply([move(.sky, .cooler), move(.plants, .moreColour), move(.sky, .recoverHighlights)], to: state) { _ in true }
        #expect(r.state.localEdits.map(\.name) == ["Sky", "Sky 2", "Plants"])
        #expect(r.state.localEdits[1].adjustments.temperature == -12 && r.state.localEdits[1].adjustments.highlights == -20)
        #expect(r.state.localEdits[2].adjustments.vibrance == 15 && r.selection == r.state.localEdits[2].id, "the last new edit is selected")
        #expect(r.state.globalAdjustments == LayerAdjustment())
        #expect(r.note == "Sky: cooler, highlights recovered. Plants: more colour.")
    }

    @Test func aMissingPartIsSaidAndSkipped() {
        let r = DescribedEdit.apply([move(.water, .moreColour), move(.whole, .brighter)], to: EditDocumentState()) { $0 != .water }
        #expect(r.state.localEdits.isEmpty && r.state.globalAdjustments.exposure > 0)
        #expect(r.note == "No water found. Photo: brighter.")
        #expect(DescribedEdit.apply([move(.background, .darker)], to: EditDocumentState()) { _ in false }.note == "No subject found.", "the words the edit list uses")
    }

    @Test func blackAndWhiteIsForTheWholePhoto() {
        var state = EditDocumentState()
        let r = DescribedEdit.apply([move(.whole, .blackAndWhite), move(.sky, .blackAndWhite)], to: state) { _ in true }
        #expect(r.state.monochrome.enabled && r.state.monochrome.preset == .clean)
        #expect(r.state.localEdits.first?.adjustments.vibrance == -30, "on a part it is less colour, a lot")
        state.monochrome.choose(.noir)
        state.monochrome.enabled = true
        #expect(DescribedEdit.apply([move(.whole, .blackAndWhite)], to: state) { _ in true }.state.monochrome.preset == .noir, "a style you chose stays")
    }

    @Test func valuesAddAndClamp() {
        var state = EditDocumentState()
        state.globalAdjustments.contrast = 90
        let r = DescribedEdit.apply([move(.whole, .moreContrast, .aLot)], to: state) { _ in true }
        #expect(r.state.globalAdjustments.contrast == 100)
        #expect(DescribedEdit.apply([move(.whole, .sharper)], to: EditDocumentState()) { _ in true }.state.globalAdjustments.sharpening == 20)
        #expect(DescribedEdit.apply([move(.sky, .sharper)], to: EditDocumentState()) { _ in true }.state.localEdits[0].adjustments.sharpening == 0, "sharpening only on the whole photo")
    }

    @Test func reasons() {
        #expect(DescribedEdit.reason(.available) == nil)
        #expect(DescribedEdit.reason(.unavailable(.appleIntelligenceNotEnabled))?.contains("System Settings") == true)
        #expect(DescribedEdit.reason(.unavailable(.deviceNotEligible)) == "This Mac can't run Apple Intelligence.")
        #expect(DescribedEdit.reason(.unavailable(.modelNotReady)) == "Apple Intelligence is still downloading.")
    }

    // MARK: Editor

    private func editor() async -> Editor {
        let editor = Editor()
        await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
        return editor
    }

    @Test func oneUndoStep() async {
        let editor = await editor()
        editor.tab = .effects
        editor.applyDescribed([move(.whole, .brighter), move(.sky, .cooler), move(.plants, .moreColour)]) { _ in true }
        #expect(editor.undoSteps.map(\.name) == [Editor.describeName] && editor.state.localEdits.count == 2)
        #expect(editor.tab == .adjust && editor.selectedID == editor.state.localEdits.last?.id && editor.note != nil)
        editor.undo()
        #expect(editor.undoSteps.isEmpty && editor.state.localEdits.isEmpty && editor.state.globalAdjustments == LayerAdjustment())
    }

    @Test func nothingToChange() async {
        let editor = await editor()
        editor.applyDescribed([]) { _ in true }
        #expect(editor.undoSteps.isEmpty && editor.note == Editor.nothingToDo)
        editor.applyDescribed([move(.water, .moreColour)]) { _ in false }
        #expect(editor.undoSteps.isEmpty && editor.note == "No water found.")
    }

    @Test func notOnTheCropTab() async {
        let editor = await editor()
        #expect(editor.canDescribe)
        editor.tab = .crop
        #expect(!editor.canDescribe)
        // Crop opened while the model worked: nothing changes, and the crop in progress stays open.
        editor.applyDescribed([move(.whole, .brighter)]) { _ in true }
        #expect(editor.tab == .crop && editor.undoSteps.isEmpty && editor.note == "Leave Crop to describe an edit.")
    }

    @Test func commandKGivesTheFieldItsFocusBack() async {
        let editor = await editor()
        editor.openDescribe()
        editor.openDescribe()
        #expect(editor.showsDescribe && editor.describeFocus == 2)
    }

    /// Like moving a slider by hand: "brighter" right after Auto says Auto left it too dark.
    @Test func afterAutoItIsTaste() async {
        let editor = await editor()
        editor.applyAuto(AutoFacts(middle: -2))
        editor.applyDescribed([move(.whole, .brighter)]) { _ in true }
        let photo = editor.state.source?.fingerprint
        #expect(editor.taste.taste.samples.contains { $0.photo == photo && $0.offset.exposure > 0.2 })
    }

    // MARK: Measuring, with Apple Intelligence

    /// What each request should give: the part and look of every move. `amount` only where the words say how much.
    private struct Expected: Sendable, CustomTestStringConvertible {
        var request: String
        var moves: [(DescribedEdit.Part, DescribedEdit.Look, DescribedEdit.Amount?)]
        var testDescription: String { request }
    }

    private static let list: [Expected] = [
        .init(request: "make the sky bluer and the trees greener", moves: [(.sky, .cooler, nil), (.plants, .moreColour, nil)]),
        .init(request: "warmer and a bit brighter", moves: [(.whole, .warmer, nil), (.whole, .brighter, .aBit)]),
        .init(request: "darken the background a lot", moves: [(.background, .darker, .aLot)]),
        .init(request: "more contrast", moves: [(.whole, .moreContrast, nil)]),
        .init(request: "the buildings look too yellow", moves: [(.buildings, .cooler, nil)]),
        .init(request: "bring back the clouds", moves: [(.sky, .recoverHighlights, nil)]),
        .init(request: "make the water pop", moves: [(.water, .moreColour, nil), (.water, .moreContrast, nil)]),
        .init(request: "black and white", moves: [(.whole, .blackAndWhite, nil)]),
        .init(request: "lift the shadows on her face", moves: [(.subject, .liftShadows, nil)]),
        .init(request: "it's too dark", moves: [(.whole, .brighter, nil)]),
        .init(request: "less saturated", moves: [(.whole, .lessColour, nil)]),
        .init(request: "remove the haze", moves: [(.whole, .lessHaze, nil)]),
        .init(request: "the grass looks too green", moves: [(.plants, .lessColour, nil)]),
        .init(request: "make it look like sunset", moves: [(.whole, .warmer, nil)]),
        .init(request: "too bright", moves: [(.whole, .darker, nil)]),
        .init(request: "slightly cooler", moves: [(.whole, .cooler, .aBit)]),
        .init(request: "much more colourful", moves: [(.whole, .moreColour, .aLot)]),
        .init(request: "soften the contrast", moves: [(.whole, .lessContrast, nil)]),
        .init(request: "the highlights are blown out", moves: [(.whole, .recoverHighlights, nil)]),
        .init(request: "deeper shadows", moves: [(.whole, .deepenShadows, nil)]),
        .init(request: "make it crisper", moves: [(.whole, .sharper, nil)]),
        .init(request: "a dreamy soft look", moves: [(.whole, .softer, nil)]),
        .init(request: "add some atmosphere with haze", moves: [(.whole, .moreHaze, nil)]),
        .init(request: "the photo looks too green", moves: [(.whole, .moreMagenta, nil)]),
        .init(request: "the skin looks too magenta", moves: [(.subject, .moreGreen, nil)]),
        .init(request: "brighten the subject", moves: [(.subject, .brighter, nil)]),
        .init(request: "make the person stand out by darkening everything behind them", moves: [(.background, .darker, nil)]),
        .init(request: "a warmer sky", moves: [(.sky, .warmer, nil)]),
        .init(request: "darken the sky a bit", moves: [(.sky, .darker, .aBit)]),
        .init(request: "make the sea more blue", moves: [(.water, .cooler, nil)]),
        .init(request: "the water is too dark", moves: [(.water, .brighter, nil)]),
        .init(request: "greener leaves", moves: [(.plants, .moreColour, nil)]),
        .init(request: "brighten the trees", moves: [(.plants, .brighter, nil)]),
        .init(request: "tone down the walls", moves: [(.buildings, .lessColour, nil)]),
        .init(request: "the house looks too dark", moves: [(.buildings, .brighter, nil)]),
        .init(request: "warm up the sand", moves: [(.ground, .warmer, nil)]),
        .init(request: "the road is too bright", moves: [(.ground, .darker, nil)]),
        .init(request: "moody", moves: [(.whole, .darker, nil), (.whole, .moreContrast, nil)]),
        .init(request: "faded and muted", moves: [(.whole, .lessColour, nil)]),
        .init(request: "more drama in the sky", moves: [(.sky, .moreContrast, nil)]),
    ]

    @Test(.enabled(if: DescribedEdit.unavailable == nil, "needs Apple Intelligence"))
    func measuringList() async throws {
        #expect(Self.list.count == 40)
        var right = 0, wrongWholeDirection: [String] = []
        let opposite: [DescribedEdit.Look: DescribedEdit.Look] = [.brighter: .darker, .darker: .brighter, .warmer: .cooler, .cooler: .warmer, .moreColour: .lessColour, .lessColour: .moreColour]
        let clock = ContinuousClock(), start = clock.now
        for expected in Self.list {
            let moves = try await DescribedEdit.ask(expected.request)
            let found = expected.moves.allSatisfy { part, look, amount in
                moves.contains { $0.part == part && $0.look == look && (amount == nil || abs(Self.level($0.amount) - Self.level(amount!)) <= 1) }
            }
            let isRight = found && moves.count <= expected.moves.count + 1
            if isRight { right += 1 }
            for (part, look, _) in expected.moves where part == .whole {
                if let wrong = opposite[look], moves.contains(where: { $0.part == .whole && $0.look == wrong }) { wrongWholeDirection.append(expected.request) }
            }
            if !isRight { print("describe miss: \(expected.request) → \(moves.map { "\($0.part):\($0.look):\($0.amount)" })") }
        }
        print("describe measured: \(right) of \(Self.list.count) right, \((clock.now - start) / Self.list.count) each, wrong whole directions \(wrongWholeDirection)")
        #expect(right >= 32)
        #expect(wrongWholeDirection.isEmpty)
    }

    private static func level(_ amount: DescribedEdit.Amount) -> Int { DescribedEdit.Amount.allCases.firstIndex(of: amount)! }
}

/// Typing "make the sky bluer" must not switch tabs or tools: Image and View have one-key shortcuts (a, e, c, o, h, z, b).
/// A text field gets a plain key before the menu does. Runs on its own (the name has "Canvas"), as it posts key events.
@MainActor
final class DescribeCanvasTests {
    @MainActor final class Target: NSObject {
        var fired = 0
        @objc func fire(_ sender: Any?) { fired += 1 }
    }

    @Test func typingIsTyping() async throws {
        let target = Target(), menu = NSMenu(title: "Keys"), holder = NSMenuItem(title: "Keys", action: nil, keyEquivalent: "")
        for key in "aecohzb" {
            let item = NSMenuItem(title: String(key), action: #selector(Target.fire(_:)), keyEquivalent: String(key))
            (item.keyEquivalentModifierMask, item.target) = ([], target)
            menu.addItem(item)
        }
        holder.submenu = menu
        NSApp.mainMenu?.addItem(holder)
        defer { NSApp.mainMenu?.removeItem(holder) }
        let field = NSTextField(frame: CGRect(x: 10, y: 10, width: 280, height: 24))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        for key in "each zebra" {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, characters: String(key), charactersIgnoringModifiers: String(key), isARepeat: false, keyCode: 0))
            NSApp.postEvent(event, atStart: false)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(field.stringValue == "each zebra" && target.fired == 0)
    }
}
