import AppKit
import Testing
@testable import Photopus

/// Phase 41: Copy Edits and Paste Edits, through a private pasteboard.
@MainActor @Suite(.serialized)
struct CopiedEditsTests {
    private func open() async throws -> Editor {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "scene.jpg")
        try FileManager.default.copyItem(at: Fixtures.jpeg, to: url)
        let editor = Editor()
        await editor.load(url, editsFolder: folder)
        return editor
    }

    @Test func pasteCarriesTheLookButNotTheCrop() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let a = try await open(), b = try await open()
        a.change("Look") {
            $0.globalAdjustments.exposure = 1
            $0.localEdits = [LocalEdit(name: "Sky", mask: .sky, adjustments: LayerAdjustment(saturation: 20), isAuto: true)]
            ($0.monochrome.enabled, $0.vignette.enabled, $0.vignette.intensity) = (true, true, -30)
            $0.crop.normalizedRect = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        }
        b.change("Crop") { $0.crop.rotationDegrees = 3 }
        let before = b.state
        a.copyEdits(to: board)
        b.pasteEdits(from: board)
        #expect(b.state.globalAdjustments == a.state.globalAdjustments && b.state.monochrome == a.state.monochrome && b.state.vignette == a.state.vignette)
        #expect(b.state.localEdits.count == 1 && b.state.localEdits[0].id != a.state.localEdits[0].id && b.state.localEdits[0].isAuto == nil)
        #expect(b.state.localEdits[0].adjustments == a.state.localEdits[0].adjustments)
        #expect(b.state.crop == before.crop && b.undoSteps.last?.name == Editor.pasteName)
        b.undo()
        #expect(b.state == before)
    }

    @Test func pastedValuesAreChecked() throws {
        var wild = EditDocumentState()
        wild.globalAdjustments.exposure = 99
        wild.vignette.intensity = -1e9
        let pasted = CopiedEdits(wild).pasted(onto: EditDocumentState())
        #expect(pasted.globalAdjustments.exposure == 5 && pasted.vignette.intensity == -100)
    }

    @Test func nothingToPasteSaysSo() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let editor = try await open(), before = editor.state
        editor.pasteEdits(from: board)
        #expect(editor.state == before && editor.note == "No edits to paste")
    }
}
