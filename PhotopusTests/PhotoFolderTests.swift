import Foundation
import Testing
@testable import Photopus

/// Phase 42: Previous Photo and Next Photo.
@MainActor @Suite(.serialized)
struct PhotoFolderTests {
    private func folder() throws -> URL {
        let folder = Fixtures.folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["IMG_2.jpg", "IMG_10.jpg", ".hidden.jpg", "z.heic", "logo.svg"] { try FileManager.default.copyItem(at: Fixtures.jpeg, to: folder.appending(path: name)) }
        try Data("text".utf8).write(to: folder.appending(path: "a.txt"))
        try FileManager.default.createDirectory(at: folder.appending(path: "c.jpg"), withIntermediateDirectories: true)
        return folder
    }

    @Test func finderOrderOfPhotosOnly() throws {
        let f = try folder()
        func next(_ name: String, _ step: Int) -> String? { PhotoFolder.neighbour(of: f.appending(path: name), by: step)?.lastPathComponent }
        #expect(next("IMG_2.jpg", 1) == "IMG_10.jpg")
        #expect(next("IMG_10.jpg", 1) == "z.heic")
        #expect(next("IMG_10.jpg", -1) == "IMG_2.jpg")
        #expect(next("IMG_2.jpg", -1) == nil)
        #expect(next("z.heic", 1) == nil)
    }

    @Test func theEndSaysSo() async throws {
        let f = try folder(), editor = Editor()
        await editor.load(f.appending(path: "z.heic"), editsFolder: f.appending(path: "edits"))
        await editor.goToNeighbour(1)
        #expect(editor.wantsURL == nil && editor.note == "This is the last photo in the folder")
        await editor.goToNeighbour(-1)
        #expect(editor.wantsURL?.lastPathComponent == "IMG_10.jpg")
    }
}
