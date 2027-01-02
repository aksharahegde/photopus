import AppKit
import CoreImage
import SwiftUI
import Testing
@testable import Photopus

struct WelcomeTests {
    @Test func arrowKeysStayInsideTheGrid() {
        func go(_ from: Int?, _ step: Int) -> Int? { RecentPhotos.index(from: from, by: step, count: 6) }
        #expect(go(nil, 4) == 0 && go(0, 1) == 1 && go(1, 4) == 5)
        #expect(go(0, -1) == 0 && go(5, 1) == 5 && go(3, 4) == 3 && go(2, -4) == 2)
        #expect(RecentPhotos.index(from: nil, by: 1, count: 0) == nil)
    }

    @Test func picturesFollowTheEditsAndTheList() async throws {
        let folder = Fixtures.folder.appending(path: UUID().uuidString), url = Fixtures.jpeg, other = Fixtures.hdr
        let photo = try Photo(url: url)
        func brightness() async throws -> Double {
            let picture = try #require(await RecentPhotos.look(for: url, in: folder).picture)
            #expect(max(picture.width, picture.height) <= 480 && picture.height <= 320 && min(picture.width, picture.height) > 100)
            return Renderer.shared.brightest(CIImage(cgImage: picture).applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(x: 0, y: 0, z: Double(picture.width), w: Double(picture.height))]))
        }
        var state = EditDocumentState()
        await RecentPhotos.keepPicture(of: photo, state, for: url, recent: [url, other], in: folder)
        let before = try await brightness()
        state.globalAdjustments.exposure = -2
        await RecentPhotos.keepPicture(of: photo, state, for: url, recent: [url, other], in: folder)
        #expect(try await brightness() < before * 0.6)

        // It has left the list, for example through Clear Menu.
        await RecentPhotos.keepPicture(of: photo, state, for: url, recent: [other], in: folder)
        let left = await RecentPhotos.look(for: url, in: folder)
        #expect(left.exists && left.picture == nil)
        #expect(await !RecentPhotos.look(for: Fixtures.folder.appending(path: "gone.jpg"), in: folder).exists)
    }

    @MainActor @Observable final class Shown {
        var recent: [URL] = []
        var selection: URL?
        var opened: [URL] = []
    }

    @MainActor @Test func oneClickSelectsAndTwoOpen() async throws {
        let shown = Shown(), size = CGSize(width: 600, height: 500)
        shown.recent = [Fixtures.jpeg, Fixtures.hdr, Fixtures.heif]
        let window = ActiveWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RecentGrid(recent: Bindable(shown).recent, selection: Bindable(shown).selection) { shown.opened.append($0) }.frame(width: size.width, height: size.height))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(300))

        // Two columns: x 150 and 450 are their middles.
        func click(_ x: CGFloat, count: Int = 1) async throws {
            for n in 1...count {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: size.height - 80), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)), atStart: false)
                    try await Task.sleep(for: .milliseconds(30))
                }
            }
            try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.1))
        }
        func press(_ code: UInt16, _ text: String) async throws {
            window.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                           windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
            try await Task.sleep(for: .milliseconds(50))
        }

        // Straight from the keyboard, before any click.
        try await press(124, "\u{F703}")
        #expect(shown.selection == Fixtures.jpeg)
        try await press(125, "\u{F701}")
        #expect(shown.selection == Fixtures.heif && shown.opened.isEmpty)
        try await press(36, "\r")
        #expect(shown.opened == [Fixtures.heif])

        shown.opened = []
        try await click(450)
        #expect(shown.selection == Fixtures.hdr && shown.opened.isEmpty)
        try await click(150)
        #expect(shown.selection == Fixtures.jpeg && shown.opened.isEmpty, "two slow clicks are not a double-click")
        try await click(150, count: 2)
        #expect(shown.opened == [Fixtures.jpeg])
    }
}

@MainActor @Suite(.serialized) struct ToolbarWelcomeTests {
    /// macOS keeps the toolbars of all windows in step. An item whose content came and went with the photo was added twice,
    /// and a second photo window crashed the app.
    @Test func aSecondPhotoWindowOpens() async throws {
        struct Root: View {
            let editor: Editor
            var body: some View { Color.clear.frame(width: 900, height: 300).toolbar(id: "editor") { EditorToolbar(editor: editor, showsInspector: .constant(true)) } }
        }
        func window() -> (Editor, NSWindow) {
            let editor = Editor(), controller = NSHostingController(rootView: Root(editor: editor))
            controller.sceneBridgingOptions = .all
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
            return (editor, window)
        }
        var windows: [NSWindow] = []
        defer { windows.forEach { $0.close() } }
        for _ in 0..<2 {
            // The second window comes when the first already shows its photo.
            let (editor, window) = window()
            windows.append(window)
            try await Task.sleep(for: .milliseconds(300))
            await editor.load(Fixtures.jpeg, editsFolder: Fixtures.folder.appending(path: UUID().uuidString))
            try await Task.sleep(for: .milliseconds(300))
            let ids = try #require(window.toolbar).items.map(\.itemIdentifier.rawValue)
            #expect(ids.count { $0.contains("share") } == 1)
        }
    }
}
